import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/device.dart';
import '../../models/input_event.dart';
import '../../state/eclipse_controller.dart';
import '../../theme/eclipse_theme.dart';

class MirroringView extends StatefulWidget {
  const MirroringView({
    super.key,
    required this.controller,
  });

  final EclipseController controller;

  @override
  State<MirroringView> createState() => _MirroringViewState();
}

class _MirroringViewState extends State<MirroringView> {
  final FocusNode _keyboardFocus = FocusNode();
  bool _captureInput = true;

  @override
  void dispose() {
    _keyboardFocus.dispose();
    super.dispose();
  }

  MouseButton _mapButtons(int buttons) {
    if ((buttons & kPrimaryMouseButton) != 0) return MouseButton.left;
    if ((buttons & kSecondaryMouseButton) != 0) return MouseButton.right;
    if ((buttons & kMiddleMouseButton) != 0) return MouseButton.middle;
    return MouseButton.none;
  }

  void _emitMouse(
    MouseEventKind kind,
    Offset localPos,
    Size surfaceSize, {
    int buttons = 0,
    Offset scrollDelta = Offset.zero,
  }) {
    if (!_captureInput || surfaceSize.width <= 0 || surfaceSize.height <= 0) {
      return;
    }
    final nx = (localPos.dx / surfaceSize.width).clamp(0.0, 1.0);
    final ny = (localPos.dy / surfaceSize.height).clamp(0.0, 1.0);
    widget.controller.sendMouseInput(
      MouseInputEvent(
        kind: kind,
        normalizedX: nx,
        normalizedY: ny,
        button: _mapButtons(buttons),
        scrollDeltaX: scrollDelta.dx,
        scrollDeltaY: scrollDelta.dy,
      ),
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!_captureInput) return KeyEventResult.ignored;
    final isDown = event is KeyDownEvent || event is KeyRepeatEvent;
    final isUp = event is KeyUpEvent;
    if (!isDown && !isUp) return KeyEventResult.ignored;

    final keyboard = HardwareKeyboard.instance;
    widget.controller.sendKeyInput(
      KeyInputEvent(
        keyCode: event.logicalKey.keyId,
        isDown: isDown,
        character: event.character,
        ctrl: keyboard.isControlPressed,
        alt: keyboard.isAltPressed,
        shift: keyboard.isShiftPressed,
        meta: keyboard.isMetaPressed,
      ),
    );
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final isConnected =
        widget.controller.status == EclipseConnectionStatus.connected;
    final stats = widget.controller.stats;
    final frame = widget.controller.latestFrame;

    final aspectRatio = (frame != null && frame.width > 0 && frame.height > 0)
        ? frame.width / frame.height
        : (stats.width > 0 && stats.height > 0
            ? stats.width / stats.height
            : 9 / 20);

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          _buildToolbar(isConnected, stats.currentFps, stats.bitrateKbps, stats.rttMs),
          const SizedBox(height: 14),
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: aspectRatio,
                child: Focus(
                  focusNode: _keyboardFocus,
                  onKeyEvent: _handleKeyEvent,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(constraints.maxWidth, constraints.maxHeight);
                      return Listener(
                        key: const Key('mirror_surface'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: (e) {
                          _keyboardFocus.requestFocus();
                          _emitMouse(MouseEventKind.down, e.localPosition, size,
                              buttons: e.buttons);
                        },
                        onPointerMove: (e) => _emitMouse(
                          MouseEventKind.move,
                          e.localPosition,
                          size,
                          buttons: e.buttons,
                        ),
                        onPointerUp: (e) => _emitMouse(
                          MouseEventKind.up,
                          e.localPosition,
                          size,
                          buttons: e.buttons,
                        ),
                        onPointerSignal: (e) {
                          if (e is PointerScrollEvent) {
                            _emitMouse(
                              MouseEventKind.scroll,
                              e.localPosition,
                              size,
                              scrollDelta: e.scrollDelta,
                            );
                          }
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.black,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: _captureInput && isConnected
                                  ? EclipseTheme.accent
                                  : EclipseTheme.borderSubtle,
                              width: 2,
                            ),
                          ),
                          child: isConnected &&
                                  widget.controller.videoTextureId != null &&
                                  widget.controller.hasDecodedFrame
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(16),
                                  child: Texture(
                                    textureId: widget.controller.videoTextureId!,
                                  ),
                                )
                              : Center(
                                  child: isConnected
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.cast_connected,
                                        size: 42,
                                        color: EclipseTheme.accent.withValues(alpha: 0.85),
                                      ),
                                      const SizedBox(height: 12),
                                      Text(
                                        frame != null
                                            ? 'Live Video Surface (${frame.width}×${frame.height})'
                                            : 'Connected • Ready for Video Stream (${stats.width}×${stats.height})',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: EclipseTheme.textPrimary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      const Text(
                                        'Click inside surface to capture mouse & keyboard',
                                        style: TextStyle(
                                          color: EclipseTheme.textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  )
                                : const Text(
                                    'No active device session.\nConnect a paired Android device from Devices.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: EclipseTheme.textSecondary,
                                    ),
                                  ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(bool isConnected, int fps, int bitrateKbps, int rttMs) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _NavButton(
              key: const Key('nav_back_btn'),
              icon: Icons.arrow_back,
              label: 'Back',
              onPressed: isConnected
                  ? () => widget.controller.sendNavAction(AndroidNavAction.back)
                  : null,
            ),
            _NavButton(
              key: const Key('nav_home_btn'),
              icon: Icons.circle_outlined,
              label: 'Home',
              onPressed: isConnected
                  ? () => widget.controller.sendNavAction(AndroidNavAction.home)
                  : null,
            ),
            _NavButton(
              key: const Key('nav_recents_btn'),
              icon: Icons.crop_square,
              label: 'Recents',
              onPressed: isConnected
                  ? () =>
                      widget.controller.sendNavAction(AndroidNavAction.recents)
                  : null,
            ),
            _NavButton(
              key: const Key('nav_power_btn'),
              icon: Icons.power_settings_new,
              label: 'Power',
              onPressed: isConnected
                  ? () => widget.controller.sendNavAction(AndroidNavAction.power)
                  : null,
            ),
            const SizedBox(width: 8),
            FilterChip(
              label: Text(_captureInput ? 'Input Capture: ON' : 'Input Capture: OFF'),
              selected: _captureInput,
              onSelected: (v) => setState(() => _captureInput = v),
            ),
            const SizedBox(width: 8),
            Text(
              isConnected
                  ? '$fps FPS • ${(bitrateKbps / 1000).toStringAsFixed(1)} Mbps • ${rttMs}ms RTT'
                  : 'Offline',
              style: const TextStyle(
                fontSize: 12,
                color: EclipseTheme.textSecondary,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label),
    );
  }
}
