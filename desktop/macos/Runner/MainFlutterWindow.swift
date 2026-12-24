import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var videoDecoder: H264VideoDecoder?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let registrar = flutterViewController.registrar(forPlugin: "H264VideoDecoder")
    let channel = FlutterMethodChannel(
      name: "com.eclipse.desktop/video",
      binaryMessenger: registrar.messenger
    )
    let decoder = H264VideoDecoder(registry: registrar.textures)
    decoder.register(channel: channel)
    self.videoDecoder = decoder

    super.awakeFromNib()
  }
}
