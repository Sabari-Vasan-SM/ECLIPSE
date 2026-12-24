import 'package:flutter/material.dart';

import '../../models/stream_settings.dart';
import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  Widget build(BuildContext context) {
    final s = controller.settings;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Connection & Performance',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          const Text(
            'All settings are stored locally. Zero telemetry, zero cloud endpoints.',
            style: TextStyle(color: EclipseTheme.textSecondary, fontSize: 13),
          ),
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Stream Resolution',
                          style: TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      DropdownButton<ResolutionPreset>(
                        key: const Key('resolution_dropdown'),
                        value: s.resolution,
                        items: ResolutionPreset.values
                            .map(
                              (preset) => DropdownMenuItem(
                                value: preset,
                                child: Text(preset.label),
                              ),
                            )
                            .toList(),
                        onChanged: (next) {
                          if (next != null) {
                            controller.updateSettings(
                              s.copyWith(resolution: next),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Target Frame Rate (FPS)',
                          style: TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 30, label: Text('30')),
                          ButtonSegment(value: 60, label: Text('60')),
                          ButtonSegment(value: 120, label: Text('120')),
                        ],
                        selected: {s.targetFps},
                        onSelectionChanged: (sel) {
                          controller.updateSettings(
                            s.copyWith(targetFps: sel.first),
                          );
                        },
                      ),
                    ],
                  ),
                  const Divider(height: 28),
                  Text(
                    'Video Bitrate: ${s.bitrateMbps} Mbps',
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
                  Slider(
                    key: const Key('bitrate_slider'),
                    value: s.bitrateMbps.toDouble(),
                    min: 2,
                    max: 30,
                    divisions: 14,
                    label: '${s.bitrateMbps} Mbps',
                    onChanged: (v) => controller.updateSettings(
                      s.copyWith(bitrateMbps: v.round()),
                    ),
                  ),
                  const Divider(height: 24),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Adaptive Quality'),
                    subtitle: const Text(
                      'Dynamically adjust bitrate based on QUIC RTT & packet loss.',
                      style: TextStyle(
                        fontSize: 12,
                        color: EclipseTheme.textSecondary,
                      ),
                    ),
                    value: s.adaptiveQuality,
                    onChanged: (v) => controller.updateSettings(
                      s.copyWith(adaptiveQuality: v),
                    ),
                  ),
                  const Divider(height: 24),
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Auto-Lock / Disconnect Timeout',
                          style: TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      DropdownButton<int>(
                        value: s.autoLockMinutes,
                        items: const [
                          DropdownMenuItem(value: 5, child: Text('5 min')),
                          DropdownMenuItem(value: 15, child: Text('15 min')),
                          DropdownMenuItem(value: 30, child: Text('30 min')),
                          DropdownMenuItem(value: 0, child: Text('Never')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            controller.updateSettings(
                              s.copyWith(autoLockMinutes: v),
                            );
                          }
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
