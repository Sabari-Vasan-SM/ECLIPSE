import 'dart:async';
import 'dart:typed_data';

import '../models/android_app.dart';
import '../models/device.dart';
import '../models/input_event.dart';
import '../models/notification_item.dart';
import '../models/remote_file.dart';
import '../models/stream_settings.dart';

class VideoFrameData {
  const VideoFrameData({
    required this.width,
    required this.height,
    required this.rgbaBytes,
    required this.timestampUs,
  });

  final int width;
  final int height;
  final Uint8List rgbaBytes;
  final int timestampUs;
}

abstract class EclipseBridge {
  bool get isNativeAvailable;

  Stream<List<DiscoveredDevice>> get discoveredDevicesStream;
  Stream<EclipseConnectionStatus> get connectionStatusStream;
  Stream<VideoFrameData> get videoFramesStream;
  Stream<StreamStats> get streamStatsStream;
  Stream<FileTransferTask> get fileTransfersStream;
  Stream<ClipboardEntry> get clipboardStream;
  Stream<List<AndroidNotification>> get notificationsStream;

  Future<void> initialize();
  Future<void> dispose();

  // Discovery & Pairing
  Future<void> startDiscovery();
  Future<void> stopDiscovery();
  Future<List<PairedDevice>> getPairedDevices();
  Future<PairingChallenge> requestPairing(String deviceId);
  Future<bool> confirmPairing(String deviceId, bool accepted);
  Future<void> revokePairedDevice(String deviceId);

  // Connection
  Future<void> connect(String deviceId);
  Future<void> disconnect();

  // Screen Mirroring & Input
  void sendMouseInput(MouseInputEvent event);
  void sendKeyInput(KeyInputEvent event);
  void sendNavAction(AndroidNavAction action);

  // App Launcher
  Future<List<AndroidAppInfo>> fetchInstalledApps();
  Future<void> launchApp(String packageName);

  // File Manager
  Future<List<RemoteFileEntry>> listDirectory(String remotePath);
  Future<void> uploadFile(String localPath, String remoteDir);
  Future<void> downloadFile(String remotePath, String localDir);

  // Clipboard & Notifications
  Future<void> sendClipboardText(String text);
  Future<void> invokeNotificationAction(
    String notificationId,
    String actionId, {
    String? replyText,
  });
  Future<void> dismissNotification(String notificationId);

  // Stream Settings
  Future<void> updateStreamSettings(StreamSettings settings);
}
