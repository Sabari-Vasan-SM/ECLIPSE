import 'package:flutter/material.dart';

import '../../models/device.dart';
import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class DiscoveryView extends StatelessWidget {
  const DiscoveryView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    final challenge = controller.pendingChallenge;

    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Local Devices',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Peer-to-peer mDNS discovery over local Wi-Fi (_eclipse._udp.local.) — no cloud or accounts.',
                      style: TextStyle(
                        color: EclipseTheme.textSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                key: const Key('scan_wifi_button'),
                onPressed: controller.toggleDiscovery,
                icon: Icon(
                  controller.isDiscovering ? Icons.stop : Icons.wifi_find,
                  size: 18,
                ),
                label: Text(
                  controller.isDiscovering ? 'Stop Scan' : 'Scan Wi-Fi',
                ),
              ),
            ],
          ),
          if (challenge != null) ...[
            const SizedBox(height: 16),
            _PairingVerificationCard(
              challenge: challenge,
              onAccept: () => controller.resolvePairing(true),
              onReject: () => controller.resolvePairing(false),
            ),
          ],
          const SizedBox(height: 20),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 760;
                final discoveredSection = _DiscoveredDevicesCard(
                  controller: controller,
                );
                final pairedSection = _PairedDevicesCard(
                  controller: controller,
                );

                if (isWide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: discoveredSection),
                      const SizedBox(width: 16),
                      Expanded(child: pairedSection),
                    ],
                  );
                }
                return Column(
                  children: [
                    Expanded(child: discoveredSection),
                    const SizedBox(height: 16),
                    Expanded(child: pairedSection),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _PairingVerificationCard extends StatelessWidget {
  const _PairingVerificationCard({
    required this.challenge,
    required this.onAccept,
    required this.onReject,
  });

  final PairingChallenge challenge;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: EclipseTheme.bgElevated,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            const Icon(Icons.verified_user, color: EclipseTheme.accent, size: 28),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Verify Pairing Code with ${challenge.deviceName}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Fingerprint: ${challenge.fingerprint}',
                    style: const TextStyle(
                      fontSize: 12,
                      color: EclipseTheme.textSecondary,
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: EclipseTheme.bgBase,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: EclipseTheme.accent),
              ),
              child: Text(
                challenge.verificationCode,
                key: const Key('pairing_code_text'),
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 2,
                  fontFamily: 'monospace',
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              key: const Key('reject_pairing_button'),
              onPressed: onReject,
              child: const Text('Reject'),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              key: const Key('confirm_pairing_button'),
              onPressed: onAccept,
              child: const Text('Confirm Match'),
            ),
          ],
        ),
      ),
    );
  }
}

class _DiscoveredDevicesCard extends StatelessWidget {
  const _DiscoveredDevicesCard({required this.controller});

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    final devices = controller.discoveredDevices;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Discovered on LAN',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (controller.isDiscovering)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
            Expanded(
              child: devices.isEmpty
                  ? const Center(
                      child: Text(
                        'Click "Scan Wi-Fi" to discover nearby Android devices.',
                        style: TextStyle(color: EclipseTheme.textSecondary),
                      ),
                    )
                  : ListView.separated(
                      itemCount: devices.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final dev = devices[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          leading: const CircleAvatar(
                            backgroundColor: EclipseTheme.bgElevated,
                            child: Icon(Icons.phone_android,
                                color: EclipseTheme.accent),
                          ),
                          title: Text(dev.name),
                          subtitle: Text(
                            '${dev.model} • ${dev.ipAddress}:${dev.port}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: EclipseTheme.textSecondary,
                            ),
                          ),
                          trailing: dev.isPaired
                              ? ElevatedButton(
                                  onPressed: () =>
                                      controller.connectToDevice(dev.deviceId),
                                  child: const Text('Connect'),
                                )
                              : OutlinedButton(
                                  key: Key('pair_btn_${dev.deviceId}'),
                                  onPressed: () =>
                                      controller.startPairing(dev.deviceId),
                                  child: const Text('Pair'),
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PairedDevicesCard extends StatelessWidget {
  const _PairedDevicesCard({required this.controller});

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    final paired = controller.pairedDevices;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paired Devices',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            const Divider(),
            Expanded(
              child: paired.isEmpty
                  ? const Center(
                      child: Text(
                        'No paired devices yet.',
                        style: TextStyle(color: EclipseTheme.textSecondary),
                      ),
                    )
                  : ListView.separated(
                      itemCount: paired.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final dev = paired[index];
                        final isConnected =
                            controller.connectedDeviceId == dev.deviceId;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          leading: Icon(
                            Icons.verified,
                            color: isConnected
                                ? EclipseTheme.accentMint
                                : EclipseTheme.textSecondary,
                          ),
                          title: Text(dev.name),
                          subtitle: Text(
                            dev.fingerprint,
                            style: const TextStyle(
                              fontSize: 11,
                              color: EclipseTheme.textSecondary,
                              fontFamily: 'monospace',
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isConnected)
                                OutlinedButton(
                                  onPressed: controller.disconnect,
                                  child: const Text('Disconnect'),
                                )
                              else
                                ElevatedButton(
                                  key: Key('connect_btn_${dev.deviceId}'),
                                  onPressed: () =>
                                      controller.connectToDevice(dev.deviceId),
                                  child: const Text('Connect'),
                                ),
                              const SizedBox(width: 8),
                              IconButton(
                                key: Key('revoke_btn_${dev.deviceId}'),
                                tooltip: 'Revoke pairing',
                                icon: const Icon(Icons.delete_outline,
                                    color: EclipseTheme.danger),
                                onPressed: () =>
                                    controller.revokeDevice(dev.deviceId),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
