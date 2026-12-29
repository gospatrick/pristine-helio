/// DeviceModel — represents a connected monitoring device (e.g. ESP32).
class DeviceModel {
  final String id;
  final String name;
  final String type;         // e.g. 'ESP32-WROOM-32'
  final String status;       // 'Online' | 'Offline' | 'Connecting'
  final String lastSeen;
  final int rssiDbm;         // Wi-Fi signal strength
  final String ipAddress;
  final String firmwareVersion;

  const DeviceModel({
    required this.id,
    required this.name,
    required this.type,
    required this.status,
    required this.lastSeen,
    required this.rssiDbm,
    required this.ipAddress,
    required this.firmwareVersion,
  });

  /// Signal quality label derived from RSSI value.
  String get signalLabel {
    if (rssiDbm >= -55) return 'Excellent';
    if (rssiDbm >= -67) return 'Good';
    if (rssiDbm >= -75) return 'Fair';
    return 'Poor';
  }

  /// Signal quality as a 0–1 fraction.
  double get signalFraction {
    const min = -90.0;
    const max = -30.0;
    return ((rssiDbm - min) / (max - min)).clamp(0.0, 1.0);
  }
}
