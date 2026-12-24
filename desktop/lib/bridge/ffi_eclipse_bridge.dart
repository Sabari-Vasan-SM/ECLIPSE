import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/android_app.dart';
import '../models/device.dart';
import '../models/input_event.dart';
import '../models/notification_item.dart';
import '../models/remote_file.dart';
import '../models/stream_settings.dart';
import 'eclipse_bridge.dart';

final class NativeEclipseEngine extends Opaque {}

final class NativeEclipseVideoFrame extends Struct {
  @Uint8()
  external int codec;

  @Uint8()
  external int flags;

  @Uint16()
  external int width;

  @Uint16()
  external int height;

  @Uint64()
  external int ptsUs;

  @Uint32()
  external int dataLen;

  external Pointer<Uint8> dataPtr;
}

typedef _EngineNewC = Pointer<NativeEclipseEngine> Function(
    Pointer<Utf8> storageDir, Pointer<Utf8> deviceName);
typedef _EngineNewDart = Pointer<NativeEclipseEngine> Function(
    Pointer<Utf8> storageDir, Pointer<Utf8> deviceName);

typedef _EngineFreeC = Void Function(Pointer<NativeEclipseEngine> engine);
typedef _EngineFreeDart = void Function(Pointer<NativeEclipseEngine> engine);

typedef _GetStringC = Pointer<Utf8> Function(
    Pointer<NativeEclipseEngine> engine);
typedef _GetStringDart = Pointer<Utf8> Function(
    Pointer<NativeEclipseEngine> engine);

typedef _RevokeDeviceC = Bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> deviceId);
typedef _RevokeDeviceDart = bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> deviceId);

typedef _StartDiscoveryC = Bool Function(Pointer<NativeEclipseEngine> engine);
typedef _StartDiscoveryDart = bool Function(
    Pointer<NativeEclipseEngine> engine);

typedef _StopDiscoveryC = Void Function(Pointer<NativeEclipseEngine> engine);
typedef _StopDiscoveryDart = void Function(
    Pointer<NativeEclipseEngine> engine);

typedef _ConnectC = Bool Function(
  Pointer<NativeEclipseEngine> engine,
  Pointer<Utf8> host,
  Uint16 port,
  Pointer<Utf8> expectedDeviceId,
);
typedef _ConnectDart = bool Function(
  Pointer<NativeEclipseEngine> engine,
  Pointer<Utf8> host,
  int port,
  Pointer<Utf8> expectedDeviceId,
);

typedef _DisconnectC = Void Function(Pointer<NativeEclipseEngine> engine);
typedef _DisconnectDart = void Function(Pointer<NativeEclipseEngine> engine);

typedef _ConfirmPairingC = Bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> deviceId, Bool accepted);
typedef _ConfirmPairingDart = bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> deviceId, bool accepted);

typedef _SendControlC = Bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> controlJson);
typedef _SendControlDart = bool Function(
    Pointer<NativeEclipseEngine> engine, Pointer<Utf8> controlJson);

typedef _SendFileC = Bool Function(
  Pointer<NativeEclipseEngine> engine,
  Pointer<Utf8> transferId,
  Pointer<Utf8> localPath,
  Pointer<Utf8> remotePath,
);
typedef _SendFileDart = bool Function(
  Pointer<NativeEclipseEngine> engine,
  Pointer<Utf8> transferId,
  Pointer<Utf8> localPath,
  Pointer<Utf8> remotePath,
);

typedef _PollVideoFrameC = Pointer<NativeEclipseVideoFrame> Function(
    Pointer<NativeEclipseEngine> engine);
typedef _PollVideoFrameDart = Pointer<NativeEclipseVideoFrame> Function(
    Pointer<NativeEclipseEngine> engine);

typedef _FreeStringC = Void Function(Pointer<Utf8> ptr);
typedef _FreeStringDart = void Function(Pointer<Utf8> ptr);

typedef _FreeVideoFrameC = Void Function(Pointer<NativeEclipseVideoFrame> ptr);
typedef _FreeVideoFrameDart = void Function(
    Pointer<NativeEclipseVideoFrame> ptr);

/// `dart:ffi` bridge to `core/` Rust engine following `docs/PROTOCOL.md` Section 4.
class FfiEclipseBridge implements EclipseBridge {
  FfiEclipseBridge._(
    this._lib,
    this._storageDir,
    this._deviceName,
  ) {
    _engineNew =
        _lib.lookupFunction<_EngineNewC, _EngineNewDart>('eclipse_engine_new');
    _engineFree = _lib
        .lookupFunction<_EngineFreeC, _EngineFreeDart>('eclipse_engine_free');
    _getLocalIdentity = _lib.lookupFunction<_GetStringC, _GetStringDart>(
        'eclipse_get_local_identity');
    _listPairedDevices = _lib.lookupFunction<_GetStringC, _GetStringDart>(
        'eclipse_list_paired_devices');
    _revokeDevice = _lib.lookupFunction<_RevokeDeviceC, _RevokeDeviceDart>(
        'eclipse_revoke_device');
    _startDiscovery =
        _lib.lookupFunction<_StartDiscoveryC, _StartDiscoveryDart>(
            'eclipse_start_discovery');
    _stopDiscovery = _lib.lookupFunction<_StopDiscoveryC, _StopDiscoveryDart>(
        'eclipse_stop_discovery');
    _connect =
        _lib.lookupFunction<_ConnectC, _ConnectDart>('eclipse_connect');
    _disconnect = _lib
        .lookupFunction<_DisconnectC, _DisconnectDart>('eclipse_disconnect');
    _confirmPairing =
        _lib.lookupFunction<_ConfirmPairingC, _ConfirmPairingDart>(
            'eclipse_confirm_pairing');
    _sendControl = _lib.lookupFunction<_SendControlC, _SendControlDart>(
        'eclipse_send_control');
    _sendFile =
        _lib.lookupFunction<_SendFileC, _SendFileDart>('eclipse_send_file');
    _pollEvent =
        _lib.lookupFunction<_GetStringC, _GetStringDart>('eclipse_poll_event');
    _pollVideoFrame =
        _lib.lookupFunction<_PollVideoFrameC, _PollVideoFrameDart>(
            'eclipse_poll_video_frame');
    _freeString = _lib
        .lookupFunction<_FreeStringC, _FreeStringDart>('eclipse_free_string');
    _freeVideoFrame =
        _lib.lookupFunction<_FreeVideoFrameC, _FreeVideoFrameDart>(
            'eclipse_free_video_frame');
  }

  /// Attempts to load the native Rust core library for the current platform.
  /// Returns `null` if the shared library is not present.
  static FfiEclipseBridge? tryLoad({
    required String storageDir,
    required String deviceName,
  }) {
    final String libName;
    if (Platform.isMacOS) {
      libName = 'libeclipse_core.dylib';
    } else if (Platform.isWindows) {
      libName = 'eclipse_core.dll';
    } else {
      libName = 'libeclipse_core.so';
    }

    final candidates = <String>[
      if (Platform.isMacOS)
        '${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/$libName',
      if (Platform.isWindows)
        '${File(Platform.resolvedExecutable).parent.path}\\$libName',
      libName,
    ];

    for (final path in candidates) {
      try {
        final lib = DynamicLibrary.open(path);
        return FfiEclipseBridge._(
          lib,
          storageDir,
          deviceName,
        );
      } catch (_) {
        // Try next candidate path.
      }
    }
    return null;
  }

  final DynamicLibrary _lib;
  final String _storageDir;
  final String _deviceName;

  late final _EngineNewDart _engineNew;
  late final _EngineFreeDart _engineFree;
  late final _GetStringDart _getLocalIdentity;
  late final _GetStringDart _listPairedDevices;
  late final _RevokeDeviceDart _revokeDevice;
  late final _StartDiscoveryDart _startDiscovery;
  late final _StopDiscoveryDart _stopDiscovery;
  late final _ConnectDart _connect;
  late final _DisconnectDart _disconnect;
  late final _ConfirmPairingDart _confirmPairing;
  late final _SendControlDart _sendControl;
  late final _SendFileDart _sendFile;
  late final _GetStringDart _pollEvent;
  late final _PollVideoFrameDart _pollVideoFrame;
  late final _FreeStringDart _freeString;
  late final _FreeVideoFrameDart _freeVideoFrame;

  Pointer<NativeEclipseEngine>? _engine;
  Timer? _pollTimer;

  final _discoveredController =
      StreamController<List<DiscoveredDevice>>.broadcast();
  final _statusController =
      StreamController<EclipseConnectionStatus>.broadcast();
  final _framesController = StreamController<VideoFrameData>.broadcast();
  final _statsController = StreamController<StreamStats>.broadcast();
  final _transfersController = StreamController<FileTransferTask>.broadcast();
  final _clipboardController = StreamController<ClipboardEntry>.broadcast();
  final _notificationsController =
      StreamController<List<AndroidNotification>>.broadcast();

  final Map<String, DiscoveredDevice> _discoveredById = {};
  final List<AndroidNotification> _notifications = [];
  Completer<PairingChallenge>? _pendingPairingCompleter;
  Completer<List<AndroidAppInfo>>? _pendingAppsCompleter;
  Completer<List<RemoteFileEntry>>? _pendingFilesCompleter;

  @override
  bool get isNativeAvailable => true;

  @override
  Stream<List<DiscoveredDevice>> get discoveredDevicesStream =>
      _discoveredController.stream;

  @override
  Stream<EclipseConnectionStatus> get connectionStatusStream =>
      _statusController.stream;

  @override
  Stream<VideoFrameData> get videoFramesStream => _framesController.stream;

  @override
  Stream<StreamStats> get streamStatsStream => _statsController.stream;

  @override
  Stream<FileTransferTask> get fileTransfersStream =>
      _transfersController.stream;

  @override
  Stream<ClipboardEntry> get clipboardStream => _clipboardController.stream;

  @override
  Stream<List<AndroidNotification>> get notificationsStream =>
      _notificationsController.stream;

  @override
  Future<void> initialize() async {
    final storagePtr = _storageDir.toNativeUtf8();
    final namePtr = _deviceName.toNativeUtf8();
    try {
      _engine = _engineNew(storagePtr, namePtr);
    } finally {
      calloc.free(storagePtr);
      calloc.free(namePtr);
    }
    // Verify local identity is readable on startup.
    final eng = _engine;
    if (eng != null && eng != nullptr) {
      final idPtr = _getLocalIdentity(eng);
      if (idPtr != nullptr) {
        _freeString(idPtr);
      }
    }
    _pollTimer = Timer.periodic(
      const Duration(milliseconds: 16),
      (_) => _drainNativeQueues(),
    );
    _statusController.add(EclipseConnectionStatus.disconnected);
  }

  @override
  Future<void> dispose() async {
    _pollTimer?.cancel();
    final eng = _engine;
    if (eng != null && eng != nullptr) {
      _engineFree(eng);
      _engine = null;
    }
    await _discoveredController.close();
    await _statusController.close();
    await _framesController.close();
    await _statsController.close();
    await _transfersController.close();
    await _clipboardController.close();
    await _notificationsController.close();
  }

  int _frameCountWindow = 0;
  int _byteCountWindow = 0;
  DateTime _lastStatsAt = DateTime.now();

  void _drainNativeQueues() {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;

    // Drain up to 32 control/lifecycle events per tick.
    for (var i = 0; i < 32; i++) {
      final ptr = _pollEvent(eng);
      if (ptr == nullptr) break;
      try {
        final raw = ptr.toDartString();
        _handleNativeEvent(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {
        // Ignore malformed event JSON from native queue.
      } finally {
        _freeString(ptr);
      }
    }

    // Drain latest video frames.
    int lastWidth = 0;
    int lastHeight = 0;
    for (var i = 0; i < 16; i++) {
      final framePtr = _pollVideoFrame(eng);
      if (framePtr == nullptr) break;
      try {
        final frame = framePtr.ref;
        final len = frame.dataLen;
        final copy = len > 0 && frame.dataPtr != nullptr
            ? Uint8List.fromList(frame.dataPtr.asTypedList(len))
            : Uint8List(0);
        lastWidth = frame.width;
        lastHeight = frame.height;
        _frameCountWindow++;
        _byteCountWindow += len;
        _framesController.add(
          VideoFrameData(
            width: frame.width,
            height: frame.height,
            rgbaBytes: copy,
            timestampUs: frame.ptsUs,
          ),
        );
      } finally {
        _freeVideoFrame(framePtr);
      }
    }

    final now = DateTime.now();
    final elapsedMs = now.difference(_lastStatsAt).inMilliseconds;
    if (elapsedMs >= 500 && _frameCountWindow > 0) {
      final fps = (_frameCountWindow * 1000 / elapsedMs).round();
      final kbps = ((_byteCountWindow * 8) / elapsedMs).round();
      _statsController.add(
        StreamStats(
          currentFps: fps,
          bitrateKbps: kbps,
          rttMs: 0,
          width: lastWidth > 0 ? lastWidth : 1080,
          height: lastHeight > 0 ? lastHeight : 2400,
        ),
      );
      _frameCountWindow = 0;
      _byteCountWindow = 0;
      _lastStatsAt = now;
    }
  }

  void _handleNativeEvent(Map<String, dynamic> envelope) {
    final event = envelope['event'] as String?;
    final data = (envelope['data'] as Map<String, dynamic>?) ?? const {};
    switch (event) {
      case 'device_discovered':
        final id = data['device_id'] as String? ?? '';
        if (id.isEmpty) return;
        _discoveredById[id] = DiscoveredDevice(
          deviceId: id,
          name: data['name'] as String? ?? 'Android Device',
          model: data['role'] as String? ?? 'android',
          ipAddress: data['host'] as String? ?? '',
          port: (data['port'] as num?)?.toInt() ?? 42420,
          fingerprint: data['fp'] as String? ?? '',
        );
        _discoveredController.add(_discoveredById.values.toList());
      case 'pairing_required':
        final challenge = PairingChallenge(
          deviceId: data['device_id'] as String? ?? '',
          deviceName: data['device_name'] as String? ?? '',
          verificationCode: data['sas_code'] as String? ?? '',
          fingerprint: data['fingerprint'] as String? ?? '',
        );
        _statusController.add(EclipseConnectionStatus.pairingPending);
        _pendingPairingCompleter?.complete(challenge);
        _pendingPairingCompleter = null;
      case 'connected':
        _statusController.add(EclipseConnectionStatus.connected);
      case 'disconnected':
        _statusController.add(EclipseConnectionStatus.disconnected);
      case 'file_progress':
        final id = data['transfer_id'] as String? ?? '';
        final transferred = (data['bytes_transferred'] as num?)?.toInt() ?? 0;
        final total = (data['total_bytes'] as num?)?.toInt() ?? 0;
        final completed = data['completed'] as bool? ?? false;
        final error = data['error'] as String?;
        _transfersController.add(
          FileTransferTask(
            id: id,
            fileName: id,
            remotePath: '',
            localPath: '',
            isUpload: true,
            totalBytes: total,
            transferredBytes: transferred,
            status: error != null
                ? TransferStatus.failed
                : (completed
                    ? TransferStatus.completed
                    : TransferStatus.inProgress),
            errorMessage: error,
          ),
        );
      case 'control':
        _handleControlMessage(data);
      case 'error':
        _statusController.add(EclipseConnectionStatus.error);
    }
  }

  void _handleControlMessage(Map<String, dynamic> msg) {
    final type = msg['type'] as String?;
    switch (type) {
      case 'AppListResponse':
        final rawApps = (msg['apps'] as List<dynamic>?) ?? const [];
        final apps = rawApps.map((item) {
          final map = item as Map<String, dynamic>;
          final b64 = map['icon_png_base64'] as String?;
          return AndroidAppInfo(
            packageName: map['package_name'] as String? ?? '',
            label: map['label'] as String? ?? '',
            category: map['version'] as String? ?? 'App',
            iconPng: b64 != null && b64.isNotEmpty ? base64Decode(b64) : null,
          );
        }).toList();
        _pendingAppsCompleter?.complete(apps);
        _pendingAppsCompleter = null;
      case 'FileListResponse':
        final rawEntries = (msg['entries'] as List<dynamic>?) ?? const [];
        final entries = rawEntries.map((item) {
          final map = item as Map<String, dynamic>;
          return RemoteFileEntry(
            name: map['name'] as String? ?? '',
            path: map['path'] as String? ?? '',
            isDirectory: map['is_dir'] as bool? ?? false,
            sizeBytes: (map['size_bytes'] as num?)?.toInt() ?? 0,
            modifiedAt: DateTime.fromMillisecondsSinceEpoch(
              (map['modified_ms'] as num?)?.toInt() ?? 0,
            ),
          );
        }).toList();
        _pendingFilesCompleter?.complete(entries);
        _pendingFilesCompleter = null;
      case 'ClipboardUpdate':
        _clipboardController.add(
          ClipboardEntry(
            text: msg['text'] as String? ?? '',
            fromDevice: (msg['origin'] as String?) == 'android',
            timestamp: DateTime.fromMillisecondsSinceEpoch(
              (msg['ts_ms'] as num?)?.toInt() ??
                  DateTime.now().millisecondsSinceEpoch,
            ),
          ),
        );
      case 'NotificationEvent':
        final action = msg['action'] as String? ?? 'posted';
        final key = msg['key'] as String? ?? '';
        if (action == 'removed') {
          _notifications.removeWhere((n) => n.id == key);
        } else {
          final rawActions = (msg['actions'] as List<dynamic>?) ?? const [];
          final actions = rawActions.map((a) {
            final map = a as Map<String, dynamic>;
            final id = map['id'] as String? ?? '';
            return NotificationAction(
              actionId: id,
              label: map['title'] as String? ?? id,
              requiresReply: id == 'reply',
            );
          }).toList();
          _notifications.removeWhere((n) => n.id == key);
          _notifications.insert(
            0,
            AndroidNotification(
              id: key,
              appName: msg['app_name'] as String? ?? '',
              packageName: msg['package_name'] as String? ?? '',
              title: msg['title'] as String? ?? '',
              body: msg['text'] as String? ?? '',
              timestamp: DateTime.fromMillisecondsSinceEpoch(
                (msg['ts_ms'] as num?)?.toInt() ??
                    DateTime.now().millisecondsSinceEpoch,
              ),
              actions: actions,
            ),
          );
        }
        _notificationsController.add(List.unmodifiable(_notifications));
    }
  }

  bool _sendControlJson(Map<String, dynamic> payload) {
    final eng = _engine;
    if (eng == null || eng == nullptr) return false;
    final ptr = jsonEncode(payload).toNativeUtf8();
    try {
      return _sendControl(eng, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<void> startDiscovery() async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    _startDiscovery(eng);
    _statusController.add(EclipseConnectionStatus.discovering);
  }

  @override
  Future<void> stopDiscovery() async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    _stopDiscovery(eng);
  }

  @override
  Future<List<PairedDevice>> getPairedDevices() async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return const [];
    final ptr = _listPairedDevices(eng);
    if (ptr == nullptr) return const [];
    try {
      final raw = jsonDecode(ptr.toDartString()) as List<dynamic>;
      return raw.map((item) {
        final map = item as Map<String, dynamic>;
        return PairedDevice(
          deviceId: map['device_id'] as String? ?? '',
          name: map['device_name'] as String? ?? 'Android Device',
          model: map['model'] as String? ?? 'Android',
          fingerprint: map['fingerprint'] as String? ?? '',
          pairedAt: DateTime.fromMillisecondsSinceEpoch(
            (map['paired_at_ms'] as num?)?.toInt() ?? 0,
          ),
        );
      }).toList();
    } catch (_) {
      return const [];
    } finally {
      _freeString(ptr);
    }
  }

  @override
  Future<PairingChallenge> requestPairing(String deviceId) async {
    final completer = Completer<PairingChallenge>();
    _pendingPairingCompleter = completer;
    await connect(deviceId);
    return completer.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => PairingChallenge(
        deviceId: deviceId,
        deviceName: _discoveredById[deviceId]?.name ?? deviceId,
        verificationCode: '000000',
        fingerprint: _discoveredById[deviceId]?.fingerprint ?? '',
      ),
    );
  }

  @override
  Future<bool> confirmPairing(String deviceId, bool accepted) async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return false;
    final ptr = deviceId.toNativeUtf8();
    try {
      return _confirmPairing(eng, ptr, accepted);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<void> revokePairedDevice(String deviceId) async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    final ptr = deviceId.toNativeUtf8();
    try {
      _revokeDevice(eng, ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  @override
  Future<void> connect(String deviceId) async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    final dev = _discoveredById[deviceId];
    final host = dev?.ipAddress ?? '127.0.0.1';
    final port = dev?.port ?? 42420;
    final hostPtr = host.toNativeUtf8();
    final idPtr = deviceId.toNativeUtf8();
    try {
      _statusController.add(EclipseConnectionStatus.connecting);
      _connect(eng, hostPtr, port, idPtr);
    } finally {
      calloc.free(hostPtr);
      calloc.free(idPtr);
    }
  }

  @override
  Future<void> disconnect() async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    _disconnect(eng);
    _statusController.add(EclipseConnectionStatus.disconnected);
  }

  @override
  void sendMouseInput(MouseInputEvent event) {
    _sendControlJson({
      'type': 'MouseEvent',
      'action': event.kind.name,
      'x': event.normalizedX,
      'y': event.normalizedY,
      'button': event.button.name,
      'dx': event.scrollDeltaX,
      'dy': event.scrollDeltaY,
    });
  }

  @override
  void sendKeyInput(KeyInputEvent event) {
    var mods = 0;
    if (event.shift) mods |= 1;
    if (event.ctrl) mods |= 2;
    if (event.alt) mods |= 4;
    if (event.meta) mods |= 8;

    _sendControlJson({
      'type': 'KeyEvent',
      'action': event.isDown ? 'down' : 'up',
      'key_code': event.keyCode,
      'modifiers': mods,
      if (event.character != null) 'text': event.character,
    });
  }

  @override
  void sendNavAction(AndroidNavAction action) {
    final mapped = switch (action) {
      AndroidNavAction.back => 'back',
      AndroidNavAction.home => 'home',
      AndroidNavAction.recents => 'recents',
      AndroidNavAction.power => 'power_dialog',
      AndroidNavAction.volumeUp => 'volume_up',
      AndroidNavAction.volumeDown => 'volume_down',
    };
    _sendControlJson({
      'type': 'NavAction',
      'action': mapped,
    });
  }

  @override
  Future<List<AndroidAppInfo>> fetchInstalledApps() async {
    final completer = Completer<List<AndroidAppInfo>>();
    _pendingAppsCompleter = completer;
    _sendControlJson({
      'type': 'AppListRequest',
      'include_icons': true,
    });
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => const [],
    );
  }

  @override
  Future<void> launchApp(String packageName) async {
    _sendControlJson({
      'type': 'LaunchAppRequest',
      'package_name': packageName,
    });
  }

  @override
  Future<List<RemoteFileEntry>> listDirectory(String remotePath) async {
    final completer = Completer<List<RemoteFileEntry>>();
    _pendingFilesCompleter = completer;
    _sendControlJson({
      'type': 'FileListRequest',
      'path': remotePath,
    });
    return completer.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => const [],
    );
  }

  @override
  Future<void> uploadFile(String localPath, String remoteDir) async {
    final eng = _engine;
    if (eng == null || eng == nullptr) return;
    final name = localPath.split('/').last.split('\\').last;
    final transferId = 'tx-${DateTime.now().microsecondsSinceEpoch}';
    final remotePath = '$remoteDir/$name';

    final txPtr = transferId.toNativeUtf8();
    final localPtr = localPath.toNativeUtf8();
    final remotePtr = remotePath.toNativeUtf8();
    try {
      _sendFile(eng, txPtr, localPtr, remotePtr);
    } finally {
      calloc.free(txPtr);
      calloc.free(localPtr);
      calloc.free(remotePtr);
    }
  }

  @override
  Future<void> downloadFile(String remotePath, String localDir) async {
    final transferId = 'tx-${DateTime.now().microsecondsSinceEpoch}';
    _sendControlJson({
      'type': 'FileTransferRequest',
      'transfer_id': transferId,
      'direction': 'download',
      'remote_path': remotePath,
      'size_bytes': 0,
      'sha256': null,
    });
  }

  @override
  Future<void> sendClipboardText(String text) async {
    _sendControlJson({
      'type': 'ClipboardUpdate',
      'mime_type': 'text/plain',
      'text': text,
      'ts_ms': DateTime.now().millisecondsSinceEpoch,
      'origin': 'desktop',
    });
  }

  @override
  Future<void> invokeNotificationAction(
    String notificationId,
    String actionId, {
    String? replyText,
  }) async {
    _sendControlJson({
      'type': 'NotificationAction',
      'key': notificationId,
      'action_id': actionId,
      'reply_text': ?replyText,
    });
  }

  @override
  Future<void> dismissNotification(String notificationId) async {
    _sendControlJson({
      'type': 'NotificationAction',
      'key': notificationId,
      'action_id': 'dismiss',
    });
  }

  @override
  Future<void> updateStreamSettings(StreamSettings settings) async {
    _sendControlJson({
      'type': 'VideoConfig',
      'codec': 'h264',
      'width': settings.resolution.width == 0 ? 1920 : settings.resolution.width,
      'height':
          settings.resolution.height == 0 ? 1080 : settings.resolution.height,
      'fps': settings.targetFps,
      'bitrate_bps': settings.bitrateMbps * 1000000,
    });
  }
}
