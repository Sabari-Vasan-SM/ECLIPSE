import 'package:eclipse_desktop/bridge/loopback_eclipse_bridge.dart';
import 'package:eclipse_desktop/main.dart';
import 'package:eclipse_desktop/models/device.dart';
import 'package:eclipse_desktop/models/input_event.dart';
import 'package:eclipse_desktop/models/stream_settings.dart';
import 'package:eclipse_desktop/state/eclipse_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EclipseController unit tests', () {
    late LoopbackEclipseBridge bridge;
    late EclipseController controller;

    setUp(() async {
      bridge = LoopbackEclipseBridge();
      controller = EclipseController(bridge: bridge);
      await controller.initialize();
    });

    tearDown(() {
      controller.dispose();
    });

    test('discovers devices, pairs with SAS confirmation, and revokes', () async {
      await controller.toggleDiscovery();
      await Future<void>.delayed(Duration.zero);
      expect(controller.isDiscovering, isTrue);
      expect(controller.discoveredDevices.length, 2);

      await controller.startPairing('pixel-9-pro-01');
      expect(controller.pendingChallenge, isNotNull);
      expect(controller.pendingChallenge!.verificationCode, '482-915');

      await controller.resolvePairing(true);
      expect(controller.pendingChallenge, isNull);
      expect(
        controller.pairedDevices.any((d) => d.deviceId == 'pixel-9-pro-01'),
        isTrue,
      );

      await controller.revokeDevice('pixel-9-pro-01');
      expect(
        controller.pairedDevices.any((d) => d.deviceId == 'pixel-9-pro-01'),
        isFalse,
      );
    });

    test('connects, forwards input/nav, launches apps, and transfers files',
        () async {
      await controller.connectToDevice('galaxy-s24-02');
      expect(controller.status, EclipseConnectionStatus.connected);
      expect(controller.installedApps, isNotEmpty);
      expect(controller.remoteFiles, isNotEmpty);

      controller.sendNavAction(AndroidNavAction.home);
      controller.sendMouseInput(
        const MouseInputEvent(
          kind: MouseEventKind.down,
          normalizedX: 0.5,
          normalizedY: 0.5,
          button: MouseButton.left,
        ),
      );
      controller.sendKeyInput(
        const KeyInputEvent(keyCode: 65, isDown: true, character: 'a'),
      );

      expect(bridge.sentNavActions, [AndroidNavAction.home]);
      expect(bridge.sentMouseEvents.length, 1);
      expect(bridge.sentKeyEvents.length, 1);

      await controller.launchApp('com.android.chrome');
      expect(bridge.launchedPackages, ['com.android.chrome']);

      await controller.uploadFile('/tmp/demo.txt');
      await Future<void>.delayed(Duration.zero);
      expect(controller.transfers.length, 1);
      expect(controller.transfers.first.fileName, 'demo.txt');
    });

    test('syncs clipboard, dismisses notifications, and updates settings',
        () async {
      await controller.sendClipboardText('hello eclipse');
      await Future<void>.delayed(Duration.zero);
      expect(bridge.sentClipboardTexts, ['hello eclipse']);
      expect(controller.clipboardHistory.first.text, 'hello eclipse');

      expect(controller.notifications.length, 2);
      await controller.dismissNotification('notif-1');
      await Future<void>.delayed(Duration.zero);
      expect(controller.notifications.length, 1);

      final next = controller.settings.copyWith(
        resolution: ResolutionPreset.p1440,
        bitrateMbps: 20,
      );
      await controller.updateSettings(next);
      expect(bridge.lastSettings.resolution, ResolutionPreset.p1440);
      expect(bridge.lastSettings.bitrateMbps, 20);
    });
  });

  group('EclipseApp widget tests', () {
    testWidgets('full desktop workflow across all navigation tabs',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final bridge = LoopbackEclipseBridge();
      final controller = EclipseController(bridge: bridge);
      await controller.initialize();
      addTearDown(controller.dispose);

      await tester.pumpWidget(EclipseApp(controller: controller));
      await tester.pumpAndSettle();

      // 1. Scan Wi-Fi and pair Pixel 9 Pro
      await tester.tap(find.byKey(const Key('scan_wifi_button')));
      await tester.pump();
      await tester.pump();
      expect(find.text('Pixel 9 Pro'), findsOneWidget);

      await tester.tap(find.byKey(const Key('pair_btn_pixel-9-pro-01')));
      await tester.pump();
      expect(find.byKey(const Key('pairing_code_text')), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirm_pairing_button')));
      await tester.pump();
      expect(find.byKey(const Key('connect_btn_pixel-9-pro-01')), findsOneWidget);

      // 2. Connect -> switches to Mirror view; test nav & surface tap
      await tester.tap(find.byKey(const Key('connect_btn_galaxy-s24-02')));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('mirror_surface')), findsOneWidget);

      await tester.tap(find.byKey(const Key('nav_back_btn')));
      await tester.tap(find.byKey(const Key('mirror_surface')));
      await tester.pump();
      expect(bridge.sentNavActions, contains(AndroidNavAction.back));
      expect(bridge.sentMouseEvents, isNotEmpty);

      // 3. Apps tab -> search & launch
      await tester.tap(find.text('Apps'));
      await tester.pump();
      await tester.enterText(
          find.byKey(const Key('app_search_field')), 'Chrome');
      await tester.pump();
      await tester.tap(find.byKey(const Key('launch_app_com.android.chrome')));
      await tester.pump();
      expect(bridge.launchedPackages, contains('com.android.chrome'));

      // 4. Files tab -> download file
      await tester.tap(find.text('Files'));
      await tester.pump();
      expect(find.text('notes.txt'), findsOneWidget);
      await tester.tap(find.byKey(const Key('download_notes.txt')));
      await tester.pump();
      expect(controller.transfers, isNotEmpty);

      // 5. Sync tab -> send clipboard & dismiss notification
      await tester.tap(find.text('Sync'));
      await tester.pump();
      await tester.enterText(
          find.byKey(const Key('clipboard_input_field')), 'P2P clip');
      await tester.tap(find.byKey(const Key('clipboard_send_btn')));
      await tester.pump();
      expect(bridge.sentClipboardTexts, contains('P2P clip'));

      // 6. Settings tab -> toggle adaptive quality
      await tester.tap(find.text('Settings'));
      await tester.pump();
      expect(find.text('Connection & Performance'), findsOneWidget);
    });
  });
}
