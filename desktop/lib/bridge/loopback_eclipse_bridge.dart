import 'dart:async';
import 'dart:typed_data';

import '../models/android_app.dart';
import '../models/device.dart';
import '../models/input_event.dart';
import '../models/notification_item.dart';
import '../models/remote_file.dart';
import '../models/stream_settings.dart';
import 'eclipse_bridge.dart';

/// Deterministic in-memory loopback bridge used for widget tests and
/// standalone UI execution when `libeclipse_core` is not loaded.
class LoopbackEclipseBridge implements EclipseBridge {
  LoopbackEclipseBridge({
    this.simulateFrameTick = false,
  });

  final bool simulateFrameTick;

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

  final List<DiscoveredDevice> _discovered = [
    const DiscoveredDevice(
      deviceId: 'pixel-9-pro-01',
      name: 'Pixel 9 Pro',
      model: 'Google Pixel 9 Pro',
      ipAddress: '192.168.1.42',
      port: 47900,
      fingerprint: 'SHA256:9F:3A:C2:11:88:4B:E0:7D',
      isPaired: false,
    ),
    const DiscoveredDevice(
      deviceId: 'galaxy-s24-02',
      name: 'Galaxy S24',
      model: 'Samsung SM-S921B',
      ipAddress: '192.168.1.67',
      port: 47900,
      fingerprint: 'SHA256:4D:82:10:FA:3E:91:0B:6C',
      isPaired: true,
    ),
  ];

  final List<PairedDevice> _paired = [
    PairedDevice(
      deviceId: 'galaxy-s24-02',
      name: 'Galaxy S24',
      model: 'Samsung SM-S921B',
      fingerprint: 'SHA256:4D:82:10:FA:3E:91:0B:6C',
      pairedAt: DateTime(2026, 12, 20, 10, 30),
      lastIpAddress: '192.168.1.67',
      lastPort: 47900,
    ),
  ];

  final List<AndroidNotification> _notifications = [
    AndroidNotification(
      id: 'notif-1',
      appName: 'Messages',
      packageName: 'com.google.android.apps.messaging',
      title: 'Alex Rivera',
      body: 'Are we still on for the architecture review at 3 PM?',
      timestamp: DateTime(2026, 12, 24, 14, 15),
      actions: const [
        NotificationAction(actionId: 'reply', label: 'Reply', requiresReply: true),
        NotificationAction(actionId: 'mark_read', label: 'Mark Read'),
      ],
    ),
    AndroidNotification(
      id: 'notif-2',
      appName: 'Calendar',
      packageName: 'com.google.android.calendar',
      title: 'ECLIPSE Sync',
      body: 'Starts in 15 minutes',
      timestamp: DateTime(2026, 12, 24, 14, 25),
      actions: const [
        NotificationAction(actionId: 'snooze', label: 'Snooze'),
      ],
    ),
  ];

  final List<MouseInputEvent> sentMouseEvents = [];
  final List<KeyInputEvent> sentKeyEvents = [];
  final List<AndroidNavAction> sentNavActions = [];
  final List<String> launchedPackages = [];
  final List<String> sentClipboardTexts = [];
  StreamSettings lastSettings = const StreamSettings();

  Timer? _frameTimer;
  String? _connectedDeviceId;

  @override
  bool get isNativeAvailable => false;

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
    _statusController.add(EclipseConnectionStatus.disconnected);
    _notificationsController.add(List.unmodifiable(_notifications));
  }

  @override
  Future<void> dispose() async {
    _frameTimer?.cancel();
    await _discoveredController.close();
    await _statusController.close();
    await _framesController.close();
    await _statsController.close();
    await _transfersController.close();
    await _clipboardController.close();
    await _notificationsController.close();
  }

  @override
  Future<void> startDiscovery() async {
    _statusController.add(
      _connectedDeviceId != null
          ? EclipseConnectionStatus.connected
          : EclipseConnectionStatus.discovering,
    );
    _discoveredController.add(List.unmodifiable(_discovered));
  }

  @override
  Future<void> stopDiscovery() async {
    if (_connectedDeviceId == null) {
      _statusController.add(EclipseConnectionStatus.disconnected);
    }
  }

  @override
  Future<List<PairedDevice>> getPairedDevices() async {
    return List.unmodifiable(_paired);
  }

  @override
  Future<PairingChallenge> requestPairing(String deviceId) async {
    final device = _discovered.firstWhere(
      (d) => d.deviceId == deviceId,
      orElse: () => DiscoveredDevice(
        deviceId: deviceId,
        name: 'Android Device',
        model: 'Unknown',
        ipAddress: '192.168.1.50',
        port: 47900,
        fingerprint: 'SHA256:AA:BB:CC:DD:EE:FF',
      ),
    );
    _statusController.add(EclipseConnectionStatus.pairingPending);
    return PairingChallenge(
      deviceId: device.deviceId,
      deviceName: device.name,
      verificationCode: '482-915',
      fingerprint: device.fingerprint,
    );
  }

  @override
  Future<bool> confirmPairing(String deviceId, bool accepted) async {
    if (!accepted) {
      _statusController.add(EclipseConnectionStatus.disconnected);
      return false;
    }
    final idx = _discovered.indexWhere((d) => d.deviceId == deviceId);
    if (idx != -1) {
      final dev = _discovered[idx].copyWith(isPaired: true);
      _discovered[idx] = dev;
      if (!_paired.any((p) => p.deviceId == deviceId)) {
        _paired.add(
          PairedDevice(
            deviceId: dev.deviceId,
            name: dev.name,
            model: dev.model,
            fingerprint: dev.fingerprint,
            pairedAt: DateTime.now(),
            lastIpAddress: dev.ipAddress,
            lastPort: dev.port,
          ),
        );
      }
      _discoveredController.add(List.unmodifiable(_discovered));
    }
    _statusController.add(EclipseConnectionStatus.disconnected);
    return true;
  }

  @override
  Future<void> revokePairedDevice(String deviceId) async {
    _paired.removeWhere((p) => p.deviceId == deviceId);
    final idx = _discovered.indexWhere((d) => d.deviceId == deviceId);
    if (idx != -1) {
      _discovered[idx] = _discovered[idx].copyWith(isPaired: false);
      _discoveredController.add(List.unmodifiable(_discovered));
    }
    if (_connectedDeviceId == deviceId) {
      await disconnect();
    }
  }

  @override
  Future<void> connect(String deviceId) async {
    _statusController.add(EclipseConnectionStatus.connecting);
    _connectedDeviceId = deviceId;
    _statusController.add(EclipseConnectionStatus.connected);
    _statsController.add(
      StreamStats(
        currentFps: lastSettings.targetFps,
        bitrateKbps: lastSettings.bitrateMbps * 1000,
        rttMs: 4,
        width: 1080,
        height: 2400,
      ),
    );
    _notificationsController.add(List.unmodifiable(_notifications));

    if (simulateFrameTick) {
      _frameTimer?.cancel();
      _frameTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
        if (!_framesController.isClosed) {
          _framesController.add(
            VideoFrameData(
              width: 32,
              height: 32,
              rgbaBytes: Uint8List(32 * 32 * 4),
              timestampUs: DateTime.now().microsecondsSinceEpoch,
            ),
          );
        }
      });
    }
  }

  @override
  Future<void> disconnect() async {
    _frameTimer?.cancel();
    _connectedDeviceId = null;
    _statusController.add(EclipseConnectionStatus.disconnected);
  }

  @override
  void sendMouseInput(MouseInputEvent event) {
    sentMouseEvents.add(event);
  }

  @override
  void sendKeyInput(KeyInputEvent event) {
    sentKeyEvents.add(event);
  }

  @override
  void sendNavAction(AndroidNavAction action) {
    sentNavActions.add(action);
  }

  @override
  Future<List<AndroidAppInfo>> fetchInstalledApps() async {
    return const [
      AndroidAppInfo(
        packageName: 'com.android.chrome',
        label: 'Chrome',
        category: 'Browser',
      ),
      AndroidAppInfo(
        packageName: 'com.google.android.apps.docs',
        label: 'Docs',
        category: 'Productivity',
      ),
      AndroidAppInfo(
        packageName: 'com.google.android.apps.messaging',
        label: 'Messages',
        category: 'Communication',
      ),
      AndroidAppInfo(
        packageName: 'com.android.settings',
        label: 'Settings',
        category: 'System',
      ),
      AndroidAppInfo(
        packageName: 'com.termux',
        label: 'Termux',
        category: 'Developer',
      ),
      AndroidAppInfo(
        packageName: 'com.google.android.apps.photos',
        label: 'Photos',
        category: 'Media',
      ),
    ];
  }

  @override
  Future<void> launchApp(String packageName) async {
    launchedPackages.add(packageName);
  }

  @override
  Future<List<RemoteFileEntry>> listDirectory(String remotePath) async {
    if (remotePath == '/sdcard' || remotePath == '/') {
      return [
        RemoteFileEntry(
          name: 'Documents',
          path: '/sdcard/Documents',
          isDirectory: true,
          sizeBytes: 0,
          modifiedAt: DateTime(2026, 12, 22, 9, 0),
        ),
        RemoteFileEntry(
          name: 'Downloads',
          path: '/sdcard/Downloads',
          isDirectory: true,
          sizeBytes: 0,
          modifiedAt: DateTime(2026, 12, 23, 18, 15),
        ),
        RemoteFileEntry(
          name: 'DCIM',
          path: '/sdcard/DCIM',
          isDirectory: true,
          sizeBytes: 0,
          modifiedAt: DateTime(2026, 12, 24, 8, 40),
        ),
        RemoteFileEntry(
          name: 'notes.txt',
          path: '/sdcard/notes.txt',
          isDirectory: false,
          sizeBytes: 2048,
          modifiedAt: DateTime(2026, 12, 24, 11, 20),
        ),
      ];
    }
    return [
      RemoteFileEntry(
        name: 'architecture-draft.pdf',
        path: '$remotePath/architecture-draft.pdf',
        isDirectory: false,
        sizeBytes: 1450200,
        modifiedAt: DateTime(2026, 12, 24, 12, 0),
      ),
    ];
  }

  @override
  Future<void> uploadFile(String localPath, String remoteDir) async {
    final name = localPath.split('/').last.split('\\').last;
    final id = 'up-${DateTime.now().microsecondsSinceEpoch}';
    _transfersController.add(
      FileTransferTask(
        id: id,
        fileName: name,
        remotePath: '$remoteDir/$name',
        localPath: localPath,
        isUpload: true,
        totalBytes: 1024 * 512,
        transferredBytes: 1024 * 512,
        status: TransferStatus.completed,
      ),
    );
  }

  @override
  Future<void> downloadFile(String remotePath, String localDir) async {
    final name = remotePath.split('/').last;
    final id = 'dl-${DateTime.now().microsecondsSinceEpoch}';
    _transfersController.add(
      FileTransferTask(
        id: id,
        fileName: name,
        remotePath: remotePath,
        localPath: '$localDir/$name',
        isUpload: false,
        totalBytes: 1024 * 256,
        transferredBytes: 1024 * 256,
        status: TransferStatus.completed,
      ),
    );
  }

  @override
  Future<void> sendClipboardText(String text) async {
    sentClipboardTexts.add(text);
    _clipboardController.add(
      ClipboardEntry(
        text: text,
        fromDevice: false,
        timestamp: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> invokeNotificationAction(
    String notificationId,
    String actionId, {
    String? replyText,
  }) async {
    if (actionId == 'mark_read' || actionId == 'snooze') {
      await dismissNotification(notificationId);
    }
  }

  @override
  Future<void> dismissNotification(String notificationId) async {
    _notifications.removeWhere((n) => n.id == notificationId);
    _notificationsController.add(List.unmodifiable(_notifications));
  }

  @override
  Future<void> updateStreamSettings(StreamSettings settings) async {
    lastSettings = settings;
    if (_connectedDeviceId != null) {
      _statsController.add(
        StreamStats(
          currentFps: settings.targetFps,
          bitrateKbps: settings.bitrateMbps * 1000,
          rttMs: 4,
          width: settings.resolution.width == 0 ? 1080 : settings.resolution.width,
          height:
              settings.resolution.height == 0 ? 2400 : settings.resolution.height,
        ),
      );
    }
  }
}
