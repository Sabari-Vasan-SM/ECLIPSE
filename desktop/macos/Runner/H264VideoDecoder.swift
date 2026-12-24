import Cocoa
import CoreMedia
import CoreVideo
import FlutterMacOS
import VideoToolbox

/// Hardware-accelerated H.264 Annex-B decoder backed by Apple VideoToolbox and FlutterTexture.
final class H264VideoDecoder: NSObject, FlutterTexture {
  private weak var registry: FlutterTextureRegistry?
  private var textureId: Int64 = -1

  private let lock = NSLock()
  private var latestPixelBuffer: CVPixelBuffer?
  private var decompressionSession: VTDecompressionSession?
  private var formatDescription: CMVideoFormatDescription?

  private var sps: Data?
  private var pps: Data?

  init(registry: FlutterTextureRegistry) {
    self.registry = registry
    super.init()
  }

  func register(channel: FlutterMethodChannel) {
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterError(code: "DISPOSED", message: "Decoder disposed", details: nil))
        return
      }
      switch call.method {
      case "initTexture":
        if self.textureId < 0, let reg = self.registry {
          self.textureId = reg.register(self)
        }
        result(self.textureId)
      case "decodeNal":
        guard let args = call.arguments as? [String: Any],
              let typed = args["bytes"] as? FlutterStandardTypedData else {
          result(false)
          return
        }
        self.decodeAnnexB(typed.data)
        result(true)
      case "disposeTexture":
        self.cleanup()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    guard let buffer = latestPixelBuffer else { return nil }
    return Unmanaged.passRetained(buffer)
  }

  func cleanup() {
    if textureId >= 0 {
      registry?.unregisterTexture(textureId)
      textureId = -1
    }
    if let session = decompressionSession {
      VTDecompressionSessionInvalidate(session)
      decompressionSession = nil
    }
    formatDescription = nil
    sps = nil
    pps = nil
    lock.lock()
    latestPixelBuffer = nil
    lock.unlock()
  }

  private func decodeAnnexB(_ data: Data) {
    let nals = splitAnnexBNalUnits(data)
    guard !nals.isEmpty else { return }

    var paramsUpdated = false
    var vclNals: [Data] = []

    for nal in nals {
      guard let first = nal.first else { continue }
      let nalType = first & 0x1F
      switch nalType {
      case 7: // SPS
        if sps != nal {
          sps = nal
          paramsUpdated = true
        }
      case 8: // PPS
        if pps != nal {
          pps = nal
          paramsUpdated = true
        }
      case 1, 5: // Non-IDR slice or IDR slice
        vclNals.append(nal)
      default:
        break
      }
    }

    if paramsUpdated, let spsData = sps, let ppsData = pps {
      recreateDecompressionSession(sps: spsData, pps: ppsData)
    }

    guard let session = decompressionSession, let fmt = formatDescription else { return }
    for nal in vclNals {
      decodeVclNal(nal, session: session, formatDesc: fmt)
    }
  }

  private func splitAnnexBNalUnits(_ data: Data) -> [Data] {
    var result: [Data] = []
    let bytes = [UInt8](data)
    let count = bytes.count
    var i = 0
    var currentStart = -1

    while i < count {
      var startCodeLen = 0
      if i + 3 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
        startCodeLen = 4
      } else if i + 2 < count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1 {
        startCodeLen = 3
      }

      if startCodeLen > 0 {
        if currentStart >= 0 && i > currentStart {
          result.append(Data(bytes[currentStart..<i]))
        }
        i += startCodeLen
        currentStart = i
      } else {
        i += 1
      }
    }

    if currentStart >= 0 && currentStart < count {
      result.append(Data(bytes[currentStart..<count]))
    }
    return result
  }

  private func recreateDecompressionSession(sps: Data, pps: Data) {
    if let old = decompressionSession {
      VTDecompressionSessionInvalidate(old)
      decompressionSession = nil
    }
    formatDescription = nil

    var newFmt: CMVideoFormatDescription?
    let status = sps.withUnsafeBytes { spsRaw in
      pps.withUnsafeBytes { ppsRaw in
        guard let spsPtr = spsRaw.bindMemory(to: UInt8.self).baseAddress,
              let ppsPtr = ppsRaw.bindMemory(to: UInt8.self).baseAddress else {
          return OSStatus(-1)
        }
        var pointers: [UnsafePointer<UInt8>] = [spsPtr, ppsPtr]
        var sizes: [Int] = [sps.count, pps.count]
        return CMVideoFormatDescriptionCreateFromH264ParameterSets(
          allocator: kCFAllocatorDefault,
          parameterSetCount: 2,
          parameterSetPointers: &pointers,
          parameterSetSizes: &sizes,
          nalUnitHeaderLength: 4,
          formatDescriptionOut: &newFmt
        )
      }
    }

    guard status == noErr, let fmt = newFmt else { return }
    formatDescription = fmt

    let attrs: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]

    var callbackRecord = VTDecompressionOutputCallbackRecord(
      decompressionOutputCallback: { refCon, _, status, _, imageBuffer, _, _ in
        guard status == noErr, let imageBuffer, let refCon else { return }
        let decoder = Unmanaged<H264VideoDecoder>.fromOpaque(refCon).takeUnretainedValue()
        decoder.onDecodedFrame(imageBuffer)
      },
      decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
    )

    var newSession: VTDecompressionSession?
    let sessionStatus = VTDecompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      formatDescription: fmt,
      decoderSpecification: nil,
      imageBufferAttributes: attrs as CFDictionary,
      outputCallback: &callbackRecord,
      decompressionSessionOut: &newSession
    )

    if sessionStatus == noErr {
      decompressionSession = newSession
    }
  }

  private func decodeVclNal(
    _ nal: Data,
    session: VTDecompressionSession,
    formatDesc: CMVideoFormatDescription
  ) {
    var lengthBE = UInt32(nal.count).bigEndian
    var avcc = Data(bytes: &lengthBE, count: 4)
    avcc.append(nal)

    var blockBuffer: CMBlockBuffer?
    let totalLen = avcc.count
    let blockStatus = avcc.withUnsafeMutableBytes { rawBuf -> OSStatus in
      guard let ptr = rawBuf.baseAddress else { return OSStatus(-1) }
      let status = CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault,
        memoryBlock: nil,
        blockLength: totalLen,
        blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil,
        offsetToData: 0,
        dataLength: totalLen,
        flags: 0,
        blockBufferOut: &blockBuffer
      )
      guard status == kCMBlockBufferNoErr, let block = blockBuffer else { return status }
      return CMBlockBufferReplaceDataBytes(
        with: ptr,
        blockBuffer: block,
        offsetIntoDestination: 0,
        dataLength: totalLen
      )
    }

    guard blockStatus == kCMBlockBufferNoErr, let block = blockBuffer else { return }

    var sampleBuffer: CMSampleBuffer?
    var sampleSize = totalLen
    let sampleStatus = CMSampleBufferCreateReady(
      allocator: kCFAllocatorDefault,
      dataBuffer: block,
      formatDescription: formatDesc,
      sampleCount: 1,
      sampleTimingEntryCount: 0,
      sampleTimingArray: nil,
      sampleSizeEntryCount: 1,
      sampleSizeArray: &sampleSize,
      sampleBufferOut: &sampleBuffer
    )

    guard sampleStatus == noErr, let sample = sampleBuffer else { return }

    var infoFlags = VTDecodeInfoFlags()
    VTDecompressionSessionDecodeFrame(
      session,
      sampleBuffer: sample,
      flags: [._EnableAsynchronousDecompression],
      frameRefcon: nil,
      infoFlagsOut: &infoFlags
    )
  }

  private func onDecodedFrame(_ pixelBuffer: CVPixelBuffer) {
    lock.lock()
    latestPixelBuffer = pixelBuffer
    lock.unlock()

    let tid = textureId
    guard tid >= 0 else { return }
    DispatchQueue.main.async { [weak self] in
      self?.registry?.textureFrameAvailable(tid)
    }
  }
}
