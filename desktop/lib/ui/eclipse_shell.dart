import 'package:flutter/material.dart';

import '../models/device.dart';
import '../state/eclipse_controller.dart';
import '../theme/eclipse_theme.dart';
import 'views/clipboard_notifications_view.dart';
import 'views/discovery_view.dart';
import 'views/files_view.dart';
import 'views/launcher_view.dart';
import 'views/mirroring_view.dart';
import 'views/settings_view.dart';

class EclipseShell extends StatelessWidget {
  const EclipseShell({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final isConnected =
            controller.status == EclipseConnectionStatus.connected;

        return Scaffold(
          body: Column(
            children: [
              _TopStatusBar(
                controller: controller,
                isConnected: isConnected,
              ),
              const Divider(),
              Expanded(
                child: Row(
                  children: [
                    NavigationRail(
                      backgroundColor: EclipseTheme.bgSurface,
                      selectedIndex: controller.activeTab.index,
                      onDestinationSelected: (index) => controller.setActiveTab(
                        EclipseNavTab.values[index],
                      ),
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(
                          icon: Icon(Icons.devices),
                          label: Text('Devices'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.phonelink),
                          label: Text('Mirror'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.apps),
                          label: Text('Apps'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.folder_outlined),
                          label: Text('Files'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.notifications_none),
                          label: Text('Sync'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.tune),
                          label: Text('Settings'),
                        ),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(
                      child: switch (controller.activeTab) {
                        EclipseNavTab.devices =>
                          DiscoveryView(controller: controller),
                        EclipseNavTab.mirror =>
                          MirroringView(controller: controller),
                        EclipseNavTab.apps =>
                          LauncherView(controller: controller),
                        EclipseNavTab.files =>
                          FilesView(controller: controller),
                        EclipseNavTab.clipboardAndNotifications =>
                          ClipboardNotificationsView(controller: controller),
                        EclipseNavTab.settings =>
                          SettingsView(controller: controller),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TopStatusBar extends StatelessWidget {
  const _TopStatusBar({
    required this.controller,
    required this.isConnected,
  });

  final EclipseController controller;
  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final device = controller.connectedDevice;
    return Container(
      height: 52,
      color: EclipseTheme.bgSurface,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      child: Row(
        children: [
          const Icon(Icons.brightness_3, color: EclipseTheme.accent, size: 20),
          const SizedBox(width: 10),
          const Text(
            'ECLIPSE',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.4,
              fontSize: 15,
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: EclipseTheme.bgElevated,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: EclipseTheme.borderSubtle),
            ),
            child: Text(
              controller.isNativeAvailable
                  ? 'QUIC P2P • Native FFI'
                  : 'QUIC P2P • Loopback',
              style: const TextStyle(
                fontSize: 11,
                color: EclipseTheme.textSecondary,
              ),
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: EclipseTheme.bgElevated,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isConnected
                    ? EclipseTheme.accentMint
                    : EclipseTheme.borderSubtle,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isConnected
                        ? EclipseTheme.accentMint
                        : EclipseTheme.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  isConnected
                      ? 'Connected: ${device?.name ?? controller.connectedDeviceId}'
                      : controller.status.name.toUpperCase(),
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          if (isConnected) ...[
            const SizedBox(width: 10),
            TextButton(
              onPressed: controller.disconnect,
              child: const Text('Disconnect'),
            ),
          ],
        ],
      ),
    );
  }
}
