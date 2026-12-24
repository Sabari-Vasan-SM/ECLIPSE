enum MouseEventKind {
  move,
  down,
  up,
  scroll,
}

enum MouseButton {
  left,
  right,
  middle,
  none,
}

class MouseInputEvent {
  const MouseInputEvent({
    required this.kind,
    required this.normalizedX,
    required this.normalizedY,
    this.button = MouseButton.none,
    this.scrollDeltaX = 0,
    this.scrollDeltaY = 0,
  });

  final MouseEventKind kind;
  final double normalizedX;
  final double normalizedY;
  final MouseButton button;
  final double scrollDeltaX;
  final double scrollDeltaY;
}

class KeyInputEvent {
  const KeyInputEvent({
    required this.keyCode,
    required this.isDown,
    this.character,
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.meta = false,
  });

  final int keyCode;
  final bool isDown;
  final String? character;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final bool meta;
}

enum AndroidNavAction {
  back,
  home,
  recents,
  power,
  volumeUp,
  volumeDown,
}
