enum EclipseConnectionStatus {
  disconnected,
  discovering,
  pairingPending,
  connecting,
  connected,
  error,
}

class DiscoveredDevice {
  const DiscoveredDevice({
    required this.deviceId,
    required this.name,
    required this.model,
    required this.ipAddress,
    required this.port,
    required this.fingerprint,
    this.isPaired = false,
  });

  final String deviceId;
  final String name;
  final String model;
  final String ipAddress;
  final int port;
  final String fingerprint;
  final bool isPaired;

  DiscoveredDevice copyWith({
    bool? isPaired,
  }) {
    return DiscoveredDevice(
      deviceId: deviceId,
      name: name,
      model: model,
      ipAddress: ipAddress,
      port: port,
      fingerprint: fingerprint,
      isPaired: isPaired ?? this.isPaired,
    );
  }
}

class PairedDevice {
  const PairedDevice({
    required this.deviceId,
    required this.name,
    required this.model,
    required this.fingerprint,
    required this.pairedAt,
    this.lastIpAddress,
    this.lastPort,
  });

  final String deviceId;
  final String name;
  final String model;
  final String fingerprint;
  final DateTime pairedAt;
  final String? lastIpAddress;
  final int? lastPort;
}

class PairingChallenge {
  const PairingChallenge({
    required this.deviceId,
    required this.deviceName,
    required this.verificationCode,
    required this.fingerprint,
  });

  final String deviceId;
  final String deviceName;
  final String verificationCode;
  final String fingerprint;
}
