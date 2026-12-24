import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../bridge/eclipse_bridge.dart';
import '../models/android_app.dart';
import '../models/device.dart';
import '../models/input_event.dart';
import '../models/notification_item.dart';
import '../models/remote_file.dart';
import '../models/stream_settings.dart';

enum EclipseNavTab {
  devices,
  mirror,
  apps,
  files,
  clipboardAndNotifications,
  settings,
}

class EclipseController extends ChangeNotifier {
  EclipseController({
    required this.bridge,
  });

  final EclipseBridge bridge;

  static const MethodChannel _videoChannel =
      MethodChannel('com.eclipse.desktop/video');

  final List<StreamSubscription<dynamic>> _subs = [];
  int? _videoTextureId;
  bool _hasDecodedFrame = false;

  EclipseNavTab _activeTab = EclipseNavTab.devices;
  EclipseConnectionStatus _status = EclipseConnectionStatus.disconnected;
  List<DiscoveredDevice> _discoveredDevices = const [];
  List<PairedDevice> _pairedDevices = const [];
  PairingChallenge? _pendingChallenge;
  String? _connectedDeviceId;
  String? _errorMessage;

  bool _isDiscovering = false;
  StreamSettings _settings = const StreamSettings();
  StreamStats _stats = const StreamStats();
  VideoFrameData? _latestFrame;

  List<AndroidAppInfo> _installedApps = const [];
  String _currentRemotePath = '/sdcard';
  List<RemoteFileEntry> _remoteFiles = const [];
  final List<FileTransferTask> _transfers = [];
  final List<ClipboardEntry> _clipboardHistory = [];
  List<AndroidNotification> _notifications = const [];

  bool get isNativeAvailable => bridge.isNativeAvailable;
  EclipseNavTab get activeTab => _activeTab;
  EclipseConnectionStatus get status => _status;
  List<DiscoveredDevice> get discoveredDevices => _discoveredDevices;
  List<PairedDevice> get pairedDevices => _pairedDevices;
  PairingChallenge? get pendingChallenge => _pendingChallenge;
  String? get connectedDeviceId => _connectedDeviceId;
  String? get errorMessage => _errorMessage;
  bool get isDiscovering => _isDiscovering;
  StreamSettings get settings => _settings;
  StreamStats get stats => _stats;
  VideoFrameData? get latestFrame => _latestFrame;
  int? get videoTextureId => _videoTextureId;
  bool get hasDecodedFrame => _hasDecodedFrame;
  List<AndroidAppInfo> get installedApps => _installedApps;
  String get currentRemotePath => _currentRemotePath;
  List<RemoteFileEntry> get remoteFiles => _remoteFiles;
  List<FileTransferTask> get transfers => List.unmodifiable(_transfers);
  List<ClipboardEntry> get clipboardHistory =>
      List.unmodifiable(_clipboardHistory);
  List<AndroidNotification> get notifications => _notifications;

  PairedDevice? get connectedDevice {
    if (_connectedDeviceId == null) return null;
    for (final d in _pairedDevices) {
      if (d.deviceId == _connectedDeviceId) return d;
    }
    return null;
  }

  Future<void> initialize() async {
    _subs.addAll([
      bridge.discoveredDevicesStream.listen((devices) {
        _discoveredDevices = devices;
        notifyListeners();
      }),
      bridge.connectionStatusStream.listen((nextStatus) {
        _status = nextStatus;
        if (nextStatus == EclipseConnectionStatus.disconnected) {
          _connectedDeviceId = null;
        }
        notifyListeners();
      }),
      bridge.videoFramesStream.listen((frame) {
        _latestFrame = frame;
        if (Platform.isMacOS &&
            _videoTextureId != null &&
            frame.rgbaBytes.isNotEmpty) {
          _videoChannel.invokeMethod<bool>(
            'decodeNal',
            {'bytes': frame.rgbaBytes},
          ).then((_) {
            if (!_hasDecodedFrame) {
              _hasDecodedFrame = true;
              notifyListeners();
            }
          }).catchError((_) {});
        }
        notifyListeners();
      }),
      bridge.streamStatsStream.listen((nextStats) {
        _stats = nextStats;
        notifyListeners();
      }),
      bridge.fileTransfersStream.listen((task) {
        final idx = _transfers.indexWhere((t) => t.id == task.id);
        if (idx == -1) {
          _transfers.insert(0, task);
        } else {
          _transfers[idx] = task;
        }
        notifyListeners();
      }),
      bridge.clipboardStream.listen((entry) {
        _clipboardHistory.insert(0, entry);
        if (_clipboardHistory.length > 50) {
          _clipboardHistory.removeLast();
        }
        notifyListeners();
      }),
      bridge.notificationsStream.listen((items) {
        _notifications = items;
        notifyListeners();
      }),
    ]);

    await bridge.initialize();
    _pairedDevices = await bridge.getPairedDevices();
    notifyListeners();
    if (Platform.isMacOS) {
      _videoChannel.invokeMethod<int>('initTexture').then((id) {
        if (id != null && id >= 0) {
          _videoTextureId = id;
        }
      }).catchError((_) {
        // Ignore in widget tests without macOS host plugin.
      });
    }
  }

  @override
  void dispose() {
    if (Platform.isMacOS && _videoTextureId != null) {
      _videoChannel.invokeMethod<void>('disposeTexture').catchError((_) {});
    }
    for (final sub in _subs) {
      sub.cancel();
    }
    bridge.dispose();
    super.dispose();
  }

  void setActiveTab(EclipseNavTab tab) {
    if (_activeTab == tab) return;
    _activeTab = tab;
    notifyListeners();
  }

  Future<void> toggleDiscovery() async {
    _errorMessage = null;
    if (_isDiscovering) {
      _isDiscovering = false;
      await bridge.stopDiscovery();
    } else {
      _isDiscovering = true;
      await bridge.startDiscovery();
    }
    notifyListeners();
  }

  Future<void> startPairing(String deviceId) async {
    _errorMessage = null;
    _pendingChallenge = await bridge.requestPairing(deviceId);
    notifyListeners();
  }

  Future<void> resolvePairing(bool accepted) async {
    final challenge = _pendingChallenge;
    if (challenge == null) return;
    final ok = await bridge.confirmPairing(challenge.deviceId, accepted);
    _pendingChallenge = null;
    if (ok) {
      _pairedDevices = await bridge.getPairedDevices();
    }
    notifyListeners();
  }

  Future<void> revokeDevice(String deviceId) async {
    await bridge.revokePairedDevice(deviceId);
    _pairedDevices = await bridge.getPairedDevices();
    notifyListeners();
  }

  Future<void> connectToDevice(String deviceId) async {
    _errorMessage = null;
    _connectedDeviceId = deviceId;
    await bridge.connect(deviceId);
    _installedApps = await bridge.fetchInstalledApps();
    _remoteFiles = await bridge.listDirectory(_currentRemotePath);
    _activeTab = EclipseNavTab.mirror;
    notifyListeners();
  }

  Future<void> disconnect() async {
    await bridge.disconnect();
    _connectedDeviceId = null;
    _latestFrame = null;
    notifyListeners();
  }

  void sendMouseInput(MouseInputEvent event) {
    bridge.sendMouseInput(event);
  }

  void sendKeyInput(KeyInputEvent event) {
    bridge.sendKeyInput(event);
  }

  void sendNavAction(AndroidNavAction action) {
    bridge.sendNavAction(action);
  }

  Future<void> refreshApps() async {
    _installedApps = await bridge.fetchInstalledApps();
    notifyListeners();
  }

  Future<void> launchApp(String packageName) async {
    await bridge.launchApp(packageName);
  }

  Future<void> navigateDirectory(String path) async {
    _currentRemotePath = path;
    _remoteFiles = await bridge.listDirectory(path);
    notifyListeners();
  }

  Future<void> navigateUpDirectory() async {
    if (_currentRemotePath == '/' || _currentRemotePath == '/sdcard') {
      await navigateDirectory('/sdcard');
      return;
    }
    final parts = _currentRemotePath.split('/')..removeLast();
    final parent = parts.isEmpty ? '/' : parts.join('/');
    await navigateDirectory(parent.isEmpty ? '/' : parent);
  }

  Future<void> uploadFile(String localPath) async {
    await bridge.uploadFile(localPath, _currentRemotePath);
  }

  Future<void> downloadFile(RemoteFileEntry entry, String localDir) async {
    await bridge.downloadFile(entry.path, localDir);
  }

  Future<void> sendClipboardText(String text) async {
    if (text.trim().isEmpty) return;
    await bridge.sendClipboardText(text);
  }

  Future<void> invokeNotificationAction(
    String notificationId,
    String actionId, {
    String? replyText,
  }) async {
    await bridge.invokeNotificationAction(
      notificationId,
      actionId,
      replyText: replyText,
    );
  }

  Future<void> dismissNotification(String notificationId) async {
    await bridge.dismissNotification(notificationId);
  }

  Future<void> updateSettings(StreamSettings next) async {
    _settings = next;
    await bridge.updateStreamSettings(next);
    notifyListeners();
  }
}
