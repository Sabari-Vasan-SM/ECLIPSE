enum ResolutionPreset {
  p720('720p (1280×720)', 1280, 720),
  p1080('1080p (1920×1080)', 1920, 1080),
  p1440('1440p (2560×1440)', 2560, 1440),
  native('Native', 0, 0);

  const ResolutionPreset(this.label, this.width, this.height);
  final String label;
  final int width;
  final int height;
}

class StreamSettings {
  const StreamSettings({
    this.resolution = ResolutionPreset.p1080,
    this.targetFps = 60,
    this.bitrateMbps = 12,
    this.adaptiveQuality = true,
    this.autoLockMinutes = 15,
    this.bidirectionalClipboard = true,
  });

  final ResolutionPreset resolution;
  final int targetFps;
  final int bitrateMbps;
  final bool adaptiveQuality;
  final int autoLockMinutes;
  final bool bidirectionalClipboard;

  StreamSettings copyWith({
    ResolutionPreset? resolution,
    int? targetFps,
    int? bitrateMbps,
    bool? adaptiveQuality,
    int? autoLockMinutes,
    bool? bidirectionalClipboard,
  }) {
    return StreamSettings(
      resolution: resolution ?? this.resolution,
      targetFps: targetFps ?? this.targetFps,
      bitrateMbps: bitrateMbps ?? this.bitrateMbps,
      adaptiveQuality: adaptiveQuality ?? this.adaptiveQuality,
      autoLockMinutes: autoLockMinutes ?? this.autoLockMinutes,
      bidirectionalClipboard:
          bidirectionalClipboard ?? this.bidirectionalClipboard,
    );
  }
}

class StreamStats {
  const StreamStats({
    this.currentFps = 0,
    this.bitrateKbps = 0,
    this.rttMs = 0,
    this.width = 1080,
    this.height = 2400,
  });

  final int currentFps;
  final int bitrateKbps;
  final int rttMs;
  final int width;
  final int height;
}
