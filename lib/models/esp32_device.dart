import 'sensor_reading.dart';
import '../services/esp32_service.dart';

/// Persisted registry record and connection metadata for a single ESP32-S3
/// solar monitoring unit (e.g. `SOLAR_001`, `SOLAR_002`, `SOLAR_003`).
///
/// Devices are uniquely identified by their immutable [id], never solely by
/// IP address. Each device maps to organized Firebase Realtime Database paths
/// for registration metadata, live telemetry, connection status, last-seen
/// timestamp, and device-specific sensor history.
class Esp32Device {
  static const int defaultPort = 80;
  static const String defaultEndpointPath = '/api/sensors';
  static const String defaultHotspotSsid = 'Pristine-Helio-AP';
  static const String defaultArrayZone = 'Primary Solar Array';
  static const String defaultDeviceModel = 'ESP32-S3';

  final String id;
  final String name;
  final String deviceModel;
  final String? ownerUid;
  final DateTime? registeredAt;
  final String arrayZone;
  final String hotspotSsid;
  final String ipAddress;
  final int port;
  final String endpointPath;
  final String? hardwareMac;
  final String? firmwareVersion;
  final int? rssiDbm;
  final bool autoReconnect;
  final DateTime? lastSuccessfulConnection;
  final SensorReading? lastReading;

  const Esp32Device({
    required this.id,
    required this.name,
    this.deviceModel = defaultDeviceModel,
    this.ownerUid,
    this.registeredAt,
    this.arrayZone = defaultArrayZone,
    this.hotspotSsid = defaultHotspotSsid,
    this.ipAddress = '10.49.238.173',
    this.port = defaultPort,
    this.endpointPath = defaultEndpointPath,
    this.hardwareMac,
    this.firmwareVersion,
    this.rssiDbm,
    this.autoReconnect = true,
    this.lastSuccessfulConnection,
    this.lastReading,
  });

  DateTime? get lastSeen => lastSuccessfulConnection ?? lastReading?.receivedAt;

  String get normalizedHotspotSsid {
    final trimmed = hotspotSsid.trim();
    return trimmed.isEmpty ? 'Unconfirmed SSID' : trimmed;
  }

  String get normalizedArrayZone {
    final trimmed = arrayZone.trim();
    return trimmed.isEmpty ? defaultArrayZone : trimmed;
  }

  String get normalizedEndpointPath {
    final trimmed = endpointPath.trim();
    if (trimmed.isEmpty) return defaultEndpointPath;
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }

  Esp32Config get config => Esp32Config(
        ipAddress: ipAddress.trim(),
        port: port,
        endpointPath: normalizedEndpointPath,
      );

  String get endpointUrl =>
      'http://${ipAddress.trim()}:$port$normalizedEndpointPath';

  // ── Firebase Realtime Database Multi-Device Paths ─────────────────────────

  /// Root Firebase Realtime Database path for this device: `/devices/{id}`
  String get firebaseDeviceRootPath => '/devices/$id';

  /// Device registration & metadata path: `/devices/{id}/metadata`
  String get firebaseMetadataPath => '/devices/$id/metadata';

  /// Live sensor telemetry path: `/devices/{id}/telemetry`
  String get firebaseTelemetryPath => '/devices/$id/telemetry';

  /// Connection status & last-seen timestamp path: `/devices/{id}/status`
  String get firebaseStatusPath => '/devices/$id/status';

  /// Device-specific historical readings path: `/history/{id}`
  String get firebaseHistoryPath => '/history/$id';

  /// Device write-authorization ACL path: `/device_acl/{id}`
  String get firebaseAclPath => '/device_acl/$id';

  /// Canonical MQTT-over-TLS telemetry topic for Cloud Run ingestion.
  String get mqttTlsTelemetryTopic => 'pristine_helio/v1/devices/$id/telemetry';

  /// Canonical MQTT-over-TLS connection status topic for Cloud Run ingestion.
  String get mqttTlsStatusTopic => 'pristine_helio/v1/devices/$id/status';

  Esp32Device copyWith({
    String? id,
    String? name,
    String? deviceModel,
    String? ownerUid,
    DateTime? registeredAt,
    String? arrayZone,
    String? hotspotSsid,
    String? ipAddress,
    int? port,
    String? endpointPath,
    String? hardwareMac,
    String? firmwareVersion,
    int? rssiDbm,
    bool? autoReconnect,
    DateTime? lastSuccessfulConnection,
    bool clearLastSuccessfulConnection = false,
    SensorReading? lastReading,
    bool clearLastReading = false,
  }) {
    return Esp32Device(
      id: id ?? this.id,
      name: name ?? this.name,
      deviceModel: deviceModel ?? this.deviceModel,
      ownerUid: ownerUid ?? this.ownerUid,
      registeredAt: registeredAt ?? this.registeredAt,
      arrayZone: arrayZone ?? this.arrayZone,
      hotspotSsid: hotspotSsid ?? this.hotspotSsid,
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      endpointPath: endpointPath ?? this.endpointPath,
      hardwareMac: hardwareMac ?? this.hardwareMac,
      firmwareVersion: firmwareVersion ?? this.firmwareVersion,
      rssiDbm: rssiDbm ?? this.rssiDbm,
      autoReconnect: autoReconnect ?? this.autoReconnect,
      lastSuccessfulConnection: clearLastSuccessfulConnection
          ? null
          : (lastSuccessfulConnection ?? this.lastSuccessfulConnection),
      lastReading:
          clearLastReading ? null : (lastReading ?? this.lastReading),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'device_model': deviceModel,
        if (ownerUid != null && ownerUid!.isNotEmpty) 'ownerUid': ownerUid,
        if (registeredAt != null)
          'registeredAt': registeredAt!.toIso8601String(),
        'array_zone': normalizedArrayZone,
        'hotspot_ssid': hotspotSsid.trim(),
        'ip_address': ipAddress.trim(),
        'port': port,
        'endpoint_path': normalizedEndpointPath,
        if (hardwareMac != null) 'hardware_mac': hardwareMac,
        if (firmwareVersion != null) 'firmware_version': firmwareVersion,
        if (rssiDbm != null) 'rssi_dbm': rssiDbm,
        'auto_reconnect': autoReconnect,
        if (lastSuccessfulConnection != null)
          'last_successful_connection':
              lastSuccessfulConnection!.toIso8601String(),
        if (lastReading != null) 'last_reading': lastReading!.toJson(),
      };

  factory Esp32Device.fromJson(Map<String, dynamic> json) {
    final rawId =
        ((json['id'] ?? json['device_id']) as String?)?.trim();
    final rawName =
        ((json['name'] ?? json['display_name']) as String?)?.trim();
    final rawModel =
        ((json['deviceModel'] ?? json['device_model']) as String?)?.trim();
    final rawOwnerUid =
        ((json['ownerUid'] ?? json['owner_uid']) as String?)?.trim();
    final rawRegAt = json['registeredAt'] ?? json['registered_at'];
    final rawZone = (json['array_zone'] as String?)?.trim();
    final rawSsid = (json['hotspot_ssid'] as String?)?.trim();
    final rawIp =
        ((json['ip_address'] ?? json['local_ip']) as String?)?.trim();
    final rawPort = json['port'];
    final rawPath = (json['endpoint_path'] as String?)?.trim();
    final rawMac = (json['hardware_mac'] as String?)?.trim();
    final rawFw = (json['firmware_version'] as String?)?.trim();
    final rawRssi = json['rssi_dbm'];
    final rawAuto = json['auto_reconnect'];
    final rawLastConn =
        json['last_successful_connection'] ?? json['last_seen'];
    final rawLastReading = json['last_reading'] ?? json['telemetry'];

    if (rawId == null || rawId.isEmpty) {
      throw const FormatException('Invalid stored Esp32Device record.');
    }

    final resolvedIp = (rawIp != null && rawIp.isNotEmpty)
        ? rawIp
        : '10.49.238.173';
    final port = (rawPort is int && rawPort >= 1 && rawPort <= 65535)
        ? rawPort
        : defaultPort;
    final path = (rawPath != null && rawPath.isNotEmpty)
        ? (rawPath.startsWith('/') ? rawPath : '/$rawPath')
        : defaultEndpointPath;

    DateTime? registeredAt;
    if (rawRegAt is String) {
      registeredAt = DateTime.tryParse(rawRegAt);
    }

    DateTime? lastConn;
    if (rawLastConn is String) {
      lastConn = DateTime.tryParse(rawLastConn);
    }

    SensorReading? lastReading;
    if (rawLastReading is Map<String, dynamic>) {
      try {
        lastReading = SensorReading.fromJson(rawLastReading);
      } catch (_) {
        lastReading = null;
      }
    }

    return Esp32Device(
      id: rawId,
      name: (rawName != null && rawName.isNotEmpty) ? rawName : rawId,
      deviceModel: (rawModel != null && rawModel.isNotEmpty)
          ? rawModel
          : defaultDeviceModel,
      ownerUid:
          (rawOwnerUid != null && rawOwnerUid.isNotEmpty) ? rawOwnerUid : null,
      registeredAt: registeredAt,
      arrayZone: (rawZone != null && rawZone.isNotEmpty)
          ? rawZone
          : defaultArrayZone,
      hotspotSsid: (rawSsid != null && rawSsid.isNotEmpty)
          ? rawSsid
          : defaultHotspotSsid,
      ipAddress: resolvedIp,
      port: port,
      endpointPath: path,
      hardwareMac: (rawMac != null && rawMac.isNotEmpty) ? rawMac : null,
      firmwareVersion: (rawFw != null && rawFw.isNotEmpty) ? rawFw : null,
      rssiDbm: rawRssi is int ? rawRssi : null,
      autoReconnect: rawAuto is bool ? rawAuto : true,
      lastSuccessfulConnection: lastConn,
      lastReading: lastReading,
    );
  }
}
