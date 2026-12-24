import 'dart:io';

import 'package:flutter/material.dart';

import 'bridge/eclipse_bridge.dart';
import 'bridge/ffi_eclipse_bridge.dart';
import 'bridge/loopback_eclipse_bridge.dart';
import 'state/eclipse_controller.dart';
import 'theme/eclipse_theme.dart';
import 'ui/eclipse_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storageDir = '${Directory.systemTemp.path}/eclipse_desktop';
  final EclipseBridge bridge = FfiEclipseBridge.tryLoad(
        storageDir: storageDir,
        deviceName: Platform.localHostname,
      ) ??
      LoopbackEclipseBridge(simulateFrameTick: true);

  final controller = EclipseController(bridge: bridge);
  await controller.initialize();

  runApp(EclipseApp(controller: controller));
}

class EclipseApp extends StatelessWidget {
  const EclipseApp({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Project ECLIPSE',
      debugShowCheckedModeBanner: false,
      theme: EclipseTheme.dark(),
      home: EclipseShell(controller: controller),
    );
  }
}
