import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../models/sensor_reading.dart';
import 'platform_http.dart';
import 'solar_monitoring_adapter.dart';

/// Real-time device snapshot or delta received from Firebase Realtime Database
/// (`/solar_system/live_data`, `/SolarMonitoring`, or `/devices/{deviceId}`).
class FirebaseDeviceEvent {
  final String deviceId; // e.g. 'SOLAR_001', 'SOLAR_002', 'SOLAR_003'
  final String? displayName;
  final String? arrayZone;
  final String? deviceModel;
  final String? hardwareMac;
  final String? factoryMac;
  final String? chipModel;
  final int? chipRevision;
  final bool? stationMacVerified;
  final String? firmwareVersion;
  final String? status; // 'online' | 'offline' | 'stale' | custom status
  final String? systemStatus; // Display status from `/solar_system/live_data/status`
  final String? localIp;
  final int? rssiDbm;
  final DateTime? lastSeen;
  final SensorReading? reading;
  final bool isLiveDataSnapshot;
  final bool isSolarMonitoringSnapshot;
  final bool isDeviceNodeSnapshot;
  final bool hasExplicitTimestamp;
  final bool freshnessVerified;
  final bool isAuthOrPermissionError;
  final bool isQuotaExceededError;
  final String? connectionError;
  final DateTime receivedAt;

  const FirebaseDeviceEvent({
    required this.deviceId,
    this.displayName,
    this.arrayZone,
    this.deviceModel,
    this.hardwareMac,
    this.factoryMac,
    this.chipModel,
    this.chipRevision,
    this.stationMacVerified,
    this.firmwareVersion,
    this.status,
    this.systemStatus,
    this.localIp,
    this.rssiDbm,
    this.lastSeen,
    this.reading,
    this.isLiveDataSnapshot = false,
    this.isSolarMonitoringSnapshot = false,
    this.isDeviceNodeSnapshot = false,
    this.hasExplicitTimestamp = false,
    this.freshnessVerified = true,
    this.isAuthOrPermissionError = false,
    this.isQuotaExceededError = false,
    this.connectionError,
    required this.receivedAt,
  });
}

class FirebaseServiceException implements Exception {
  final String code;
  final String message;

  const FirebaseServiceException(this.code, this.message);

  bool get isQuotaExceeded {
    final c = code.trim().toLowerCase();
    return c == 'quota-exceeded' ||
        c == 'stream-http-429' ||
        c == 'stream-http-402' ||
        c == 'stream-http-503' ||
        c == 'http-429' ||
        c == 'http-402' ||
        c == 'http-503';
  }

  @override
  String toString() => 'FirebaseServiceException($code): $message';
}

/// Service interface for Firebase Authentication and Firebase Realtime Database
/// multi-ESP32 telemetry streaming (`SOLAR_001`, `SOLAR_002`, `SOLAR_003`, …).
abstract class FirebaseRealtimeService {
  Stream<FirebaseDeviceEvent> get deviceStream;
  bool get isStreaming;

  Future<FirebaseAuthSession> signInWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  });

  Future<FirebaseAuthSession> signUpWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  });

  Future<void> signOut();

  /// Fetches `/solar_system/live_data` (and `/devices` when available) once and
  /// emits [FirebaseDeviceEvent]s.
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  });

  /// Registers or updates `/devices/{device.id}/metadata` in Firebase Realtime
  /// Database.
  Future<void> upsertDeviceMetadata({
    required FirebaseProjectConfig config,
    required String idToken,
    required Esp32Device device,
  });

  /// Removes `/devices/{deviceId}` and `/history/{deviceId}` from Firebase.
  Future<void> removeDeviceFromCloud({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
  });

  /// Fetches `/history/{deviceId}` ordered by `received_at` for device-specific
  /// charts and analytics.
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = FirebaseProjectConfig.defaultHistoryQueryLimit,
  });

  /// Opens a live Firebase Realtime Database Server-Sent Events (`text/event-stream`)
  /// subscription on `/solar_system/live_data.json` (or `config.normalizedLiveDataPath`)
  /// so changes to `voltage_v`, `current_a`, `power_w`, and `status` stream in
  /// real time to Android and Windows clients.
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  });

  Future<void> stopRealtimeStream();

  bool get isSolarMonitoringStreaming;

  bool get isDeviceNodeStreaming;

  /// Opens a dedicated read-only Firebase RTDB SSE stream on
  /// `/devices/{deviceId}.json` to receive real-time `put`/`patch` updates for
  /// `metadata`, `latest`, `sensorData`, `telemetry`, `status`, and `user_devices`.
  Future<void> startDeviceNodeStream({
    required FirebaseProjectConfig config,
    required String deviceId,
    String? idToken,
  });

  Future<void> stopDeviceNodeStream();

  /// Opens a dedicated read-only Firebase RTDB SSE stream on `config.normalizedSolarMonitoringPath`
  /// (default `/SolarMonitoring`) mapping nested DS18B20/INA226/SHT31 sensors to [deviceId].
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  });

  Future<void> stopSolarMonitoringStream();

  /// Parses a `/devices/{deviceId}` SSE snapshot or child `put`/`patch` event
  /// covering `metadata`, `latest`, `sensorData`, `telemetry`, and `status`.
  List<FirebaseDeviceEvent> parseDeviceNodeTree(
    String deviceId,
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  });

  /// Parses a `/devices` or `/devices/{deviceId}` JSON tree into discrete
  /// [FirebaseDeviceEvent]s (one per unique ESP32 device ID).
  List<FirebaseDeviceEvent> parseDevicesTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
  });

  /// Parses a `SolarMonitoring/` snapshot or delta path without routing through [parseDevicesTree].
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  });

  void dispose();
}

/// Cross-platform Firebase Authentication + Firebase Realtime Database client
/// backed by [performPlatformHttp] and [openPlatformSse] (`dart:io` on
/// Android/Windows, browser `fetch` / `EventSource` on Flutter Web).
class HttpFirebaseRealtimeService implements FirebaseRealtimeService {
  static const Set<String> _liveDataFieldKeys = <String>{
    'voltage_v',
    'current_a',
    'power_w',
    'status',
  };

  final StreamController<FirebaseDeviceEvent> _streamController =
      StreamController<FirebaseDeviceEvent>.broadcast();

  /// In-memory merged state of `/solar_system/live_data` so single-field SSE
  /// updates (e.g. `path: "/voltage_v", data: 24.6`) preserve sibling fields.
  final Map<String, dynamic> _liveDataCache = <String, dynamic>{};

  final SolarMonitoringAdapter _solarAdapter = SolarMonitoringAdapter();
  String _solarTargetDeviceId =
      FirebaseProjectConfig.defaultSolarMonitoringDeviceId;

  PlatformSseHandle? _sseHandle;
  bool _streaming = false;

  PlatformSseHandle? _solarSseHandle;
  bool _solarStreaming = false;

  PlatformSseHandle? _deviceNodeSseHandle;
  PlatformSseHandle? _rootSensorDataSseHandle;
  bool _deviceNodeStreaming = false;
  String _deviceNodeTargetId =
      FirebaseProjectConfig.defaultSolarMonitoringDeviceId;
  final Map<String, dynamic> _deviceNodeCache = <String, dynamic>{};
  final Map<String, dynamic> _rootSensorDataCache = <String, dynamic>{};
  bool _deviceNodeInitialReceived = false;
  bool _rootSensorDataInitialReceived = false;
  String? _lastDeviceTelemetryFingerprint;
  bool _hasObservedLiveDeviceChange = false;

  bool _disposed = false;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _streamController.stream;

  @override
  bool get isStreaming => _streaming;

  @override
  bool get isSolarMonitoringStreaming => _solarStreaming;

  @override
  bool get isDeviceNodeStreaming => _deviceNodeStreaming;

  @override
  Future<FirebaseAuthSession> signInWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) =>
      _authenticate(
        config: config,
        email: email,
        password: password,
        endpoint: 'signInWithPassword',
      );

  @override
  Future<FirebaseAuthSession> signUpWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) =>
      _authenticate(
        config: config,
        email: email,
        password: password,
        endpoint: 'signUp',
      );

  Future<FirebaseAuthSession> _authenticate({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
    required String endpoint,
  }) async {
    if (!config.isConfigured) {
      throw const FirebaseServiceException(
        'unconfigured',
        'Configure your Firebase Project ID, Web API Key, and Realtime Database URL first.',
      );
    }
    final cleanEmail = email.trim();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      throw const FirebaseServiceException(
        'invalid-email',
        'Enter a valid operator email address.',
      );
    }
    if (password.length < 6) {
      throw const FirebaseServiceException(
        'weak-password',
        'Password must be at least 6 characters.',
      );
    }

    final uri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:$endpoint?key=${config.apiKey.trim()}',
    );
    try {
      final resp = await performPlatformHttp(
        method: 'POST',
        uri: uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode({
          'email': cleanEmail,
          'password': password,
          'returnSecureToken': true,
        }),
        timeout: const Duration(seconds: 6),
      );
      final decoded = jsonDecode(resp.body);

      if (resp.statusCode != 200 || decoded is! Map<String, dynamic>) {
        final errCode = (decoded is Map<String, dynamic> &&
                decoded['error'] is Map<String, dynamic>)
            ? (decoded['error']['message'] as String? ?? 'AUTH_ERROR')
            : 'HTTP_${resp.statusCode}';
        throw FirebaseServiceException(
          errCode,
          'Firebase Authentication failed ($errCode).',
        );
      }

      final idToken = (decoded['idToken'] as String?) ?? '';
      final refreshToken = (decoded['refreshToken'] as String?) ?? '';
      final uid = (decoded['localId'] as String?) ?? '';
      final expiresInSec =
          int.tryParse('${decoded['expiresIn'] ?? '3600'}') ?? 3600;

      return FirebaseAuthSession(
        uid: uid,
        email: cleanEmail,
        idToken: idToken,
        refreshToken: refreshToken,
        expiresAt: DateTime.now().add(Duration(seconds: expiresInSec)),
      );
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      throw FirebaseServiceException(
        'network-error',
        'Unable to reach Firebase Authentication: $e',
      );
    }
  }

  @override
  Future<void> signOut() async {
    await stopRealtimeStream();
    await stopSolarMonitoringStream();
    await stopDeviceNodeStream();
    _deviceNodeCache.clear();
    _rootSensorDataCache.clear();
    _lastDeviceTelemetryFingerprint = null;
    _hasObservedLiveDeviceChange = false;
  }

  @override
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    if (!config.hasDatabaseUrl) {
      throw const FirebaseServiceException(
        'unconfigured',
        'Firebase Realtime Database URL is not configured.',
      );
    }
    final livePath = config.normalizedLiveDataPath;
    final uri = config.buildDatabaseRestUri(livePath, idToken: idToken);
    try {
      final resp = await performPlatformHttp(
        method: 'GET',
        uri: uri,
        headers: const {'Accept': 'application/json'},
        timeout: const Duration(seconds: 12),
      );

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw const FirebaseServiceException(
          'permission-denied',
          'Firebase Security Rules denied read access. Sign in with an authorized account.',
        );
      }
      if (resp.statusCode == 429 ||
          resp.statusCode == 402 ||
          resp.statusCode == 503) {
        throw FirebaseServiceException(
          'quota-exceeded',
          'Firebase Spark free-tier quota exceeded (HTTP ${resp.statusCode}). '
          'Cached readings, Open-Meteo weather/AQI, and Local HTTP fallback remain available.',
        );
      }
      if (resp.statusCode != 200) {
        throw FirebaseServiceException(
          'http-${resp.statusCode}',
          'Firebase Realtime Database returned HTTP ${resp.statusCode}.',
        );
      }

      final decoded = jsonDecode(resp.body);
      final events = parseDevicesTree(livePath, decoded);
      for (final ev in events) {
        if (!_disposed) {
          _streamController.add(ev);
        }
      }
      return events;
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      throw FirebaseServiceException(
        'network-error',
        'Unable to read Firebase Realtime Database ($livePath): $e',
      );
    }
  }

  @override
  Future<void> upsertDeviceMetadata({
    required FirebaseProjectConfig config,
    required String idToken,
    required Esp32Device device,
  }) async {
    if (!config.isConfigured) return;
    final uri = config.buildDatabaseRestUri(
      '/devices/${device.id}/metadata',
      idToken: idToken,
    );
    await performPlatformHttp(
      method: 'PATCH',
      uri: uri,
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'device_id': device.id,
        'name': device.name,
        'board_model': device.deviceModel,
        'array_zone': device.normalizedArrayZone,
        if (Esp32Device.isValidMacAddress(device.hardwareMac))
          'hardware_mac': Esp32Device.normalizeMacAddress(device.hardwareMac),
        if (Esp32Device.isValidMacAddress(device.factoryMac))
          'factory_mac': Esp32Device.normalizeMacAddress(device.factoryMac),
        if (device.firmwareVersion != null)
          'firmware_version': device.firmwareVersion,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }),
      timeout: const Duration(seconds: 5),
    );
  }

  @override
  Future<void> removeDeviceFromCloud({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
  }) async {
    if (!config.isConfigured) return;
    for (final path in ['/devices/$deviceId', '/history/$deviceId']) {
      final uri = config.buildDatabaseRestUri(path, idToken: idToken);
      await performPlatformHttp(
        method: 'DELETE',
        uri: uri,
        timeout: const Duration(seconds: 5),
      );
    }
  }

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = FirebaseProjectConfig.defaultHistoryQueryLimit,
  }) async {
    if (!config.isConfigured) return const <SensorReading>[];
    final safeLimit = limitToLast.clamp(1, 200);
    // Uses `orderBy="$key"` + `limitToLast` so Spark deployments never download
    // the entire archive and do not require custom `.indexOn` security rules.
    final uri = config.buildDatabaseRestUri(
      '/history/$deviceId',
      idToken: idToken,
      query: {
        'orderBy': r'"$key"',
        'limitToLast': '$safeLimit',
      },
    );
    return _fetchDeviceHistoryFromUri(uri);
  }

  @visibleForTesting
  Future<List<SensorReading>> debugFetchDeviceHistoryAtUri(Uri uri) =>
      _fetchDeviceHistoryFromUri(uri);

  Future<List<SensorReading>> _fetchDeviceHistoryFromUri(Uri uri) async {
    final resp = await performPlatformHttp(
      method: 'GET',
      uri: uri,
      timeout: const Duration(seconds: 6),
    );
    if (resp.statusCode == 429 ||
        resp.statusCode == 402 ||
        resp.statusCode == 503) {
      throw FirebaseServiceException(
        'quota-exceeded',
        'Firebase Spark free-tier quota exceeded while loading history (HTTP ${resp.statusCode}). '
        'Local cached history remains intact.',
      );
    }
    if (resp.statusCode != 200) {
      return const <SensorReading>[];
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map<String, dynamic>) {
      return const <SensorReading>[];
    }
    final samples = <SensorReading>[];
    for (final entry in decoded.values) {
      if (entry is Map<String, dynamic>) {
        try {
          samples.add(SensorReading.fromJson(entry));
        } catch (_) {
          try {
            final parsed = SensorReading.fromFirebaseDeviceTelemetry(entry);
            if (parsed.activeChannelCount > 0) {
              samples.add(parsed);
            }
          } catch (_) {}
        }
      }
    }
    samples.sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
    return samples;
  }

  static const Duration _sseConnectTimeout = Duration(seconds: 15);
  static const int _maxSseRedirects = 5;

  @override
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    await stopRealtimeStream();
    if (!config.hasDatabaseUrl) {
      throw const FirebaseServiceException(
        'unconfigured',
        'Configure Firebase Realtime Database before starting live stream.',
      );
    }

    final livePath = config.normalizedLiveDataPath;
    final uri = config.buildDatabaseRestUri(livePath, idToken: idToken);

    try {
      _sseHandle = await openPlatformSse(
        uri: uri,
        connectTimeout: _sseConnectTimeout,
        maxRedirects: _maxSseRedirects,
        onEvent: (eventName, rawData) {
          if (_disposed) return;
          final evName = eventName.toLowerCase();
          if ((evName == 'put' || evName == 'patch') && rawData.isNotEmpty) {
            _handleSseJsonPayload(rawData, isPatch: evName == 'patch');
          }
        },
        onError: (Object error) {
          _streaming = false;
          if (!_disposed) {
            _streamController.add(
              FirebaseDeviceEvent(
                deviceId: 'SOLAR_001',
                isLiveDataSnapshot: true,
                connectionError:
                    'Firebase Realtime Database stream interrupted: $error',
                receivedAt: DateTime.now(),
              ),
            );
          }
        },
        onDone: () {
          _streaming = false;
        },
      );
      _streaming = true;
    } on PlatformHttpException catch (e) {
      if (e.message == 'HTTP 429' ||
          e.message == 'HTTP 402' ||
          e.message == 'HTTP 503') {
        throw FirebaseServiceException(
          'quota-exceeded',
          'Firebase Spark free-tier quota exceeded ($livePath, ${e.message}). '
          'Live stream paused; cached data and Open-Meteo remain available.',
        );
      }
      if (e.message.startsWith('HTTP ')) {
        final code = e.message.substring(5).trim();
        throw FirebaseServiceException(
          'stream-http-$code',
          'Firebase live stream ($livePath) rejected with HTTP $code.',
        );
      }
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase Realtime Database stream ($livePath): ${e.message}',
      );
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase Realtime Database stream ($livePath): $e',
      );
    }
  }

  void _handleSseJsonPayload(String rawJson, {bool isPatch = false}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return;
      final path = (decoded['path'] as String?) ?? '/';
      final data = decoded['data'];
      final events = parseDevicesTree(path, data, isPatch: isPatch);
      for (final ev in events) {
        if (!_disposed) {
          _streamController.add(ev);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FirebaseRealtimeService] Ignored SSE frame: $e');
      }
    }
  }

  bool _isLiveDataMap(Map<dynamic, dynamic> map) {
    return map.containsKey('voltage_v') ||
        map.containsKey('current_a') ||
        map.containsKey('power_w') ||
        (map.containsKey('status') &&
            !map.containsKey('metadata') &&
            !map.containsKey('telemetry'));
  }

  FirebaseDeviceEvent _buildLiveDataEvent(
    Map<dynamic, dynamic> liveMap,
    DateTime now,
  ) {
    final rawDeviceId = (liveMap['device_id'] as String?)?.trim();
    final targetDeviceId = (rawDeviceId != null && rawDeviceId.isNotEmpty)
        ? rawDeviceId
        : 'SOLAR_001';
    final reading = SensorReading.fromFirebaseLiveData(
      liveMap,
      receivedAt: now,
    );
    final rawStatus = liveMap['status'];
    final statusStr = (rawStatus != null && rawStatus.toString().trim().isNotEmpty)
        ? rawStatus.toString().trim()
        : null;

    final hasAnyField = reading.panelVoltage != null ||
        reading.panelCurrent != null ||
        reading.powerWatts != null ||
        reading.panelPower != null ||
        reading.ambientTemperature != null ||
        reading.humidity != null ||
        statusStr != null;

    return FirebaseDeviceEvent(
      deviceId: targetDeviceId,
      status: statusStr?.toLowerCase() ?? (hasAnyField ? 'online' : null),
      systemStatus: statusStr,
      lastSeen: now,
      reading: hasAnyField ? reading : null,
      isLiveDataSnapshot: true,
      receivedAt: now,
    );
  }

  @override
  List<FirebaseDeviceEvent> parseDevicesTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
  }) {
    final now = receivedAt ?? DateTime.now();
    final cleanPath = path.trim();
    final segments = cleanPath
        .split('/')
        .where((s) => s.trim().isNotEmpty)
        .toList();

    // 1. Check if this is a single-field update under `/solar_system/live_data`
    //    e.g. `/voltage_v`, `/current_a`, `/power_w`, `/status`,
    //    `/live_data/voltage_v`, or `/solar_system/live_data/voltage_v`.
    if (segments.isNotEmpty) {
      final lastSeg = segments.last.trim().toLowerCase();
      final isLiveDataFieldPath = _liveDataFieldKeys.contains(lastSeg) &&
          (segments.length == 1 ||
              (segments.length == 2 &&
                  segments[0].toLowerCase() == 'live_data') ||
              (segments.length == 3 &&
                  segments[0].toLowerCase() == 'solar_system' &&
                  segments[1].toLowerCase() == 'live_data'));
      if (isLiveDataFieldPath) {
        if (data == null) {
          _liveDataCache.remove(lastSeg);
        } else {
          _liveDataCache[lastSeg] = data;
        }
        return <FirebaseDeviceEvent>[
          _buildLiveDataEvent(_liveDataCache, now),
        ];
      }
    }

    // 2. Check if the path itself is `/solar_system/live_data` or `/live_data`
    final isLiveDataContainerPath =
        (segments.length == 2 &&
                segments[0].toLowerCase() == 'solar_system' &&
                segments[1].toLowerCase() == 'live_data') ||
            (segments.length == 1 && segments[0].toLowerCase() == 'live_data');

    if (isLiveDataContainerPath) {
      if (data == null) {
        _liveDataCache.clear();
        return <FirebaseDeviceEvent>[
          FirebaseDeviceEvent(
            deviceId: 'SOLAR_001',
            isLiveDataSnapshot: true,
            receivedAt: now,
          ),
        ];
      }
      if (data is Map) {
        if (!isPatch) {
          _liveDataCache.clear();
        }
        for (final entry in data.entries) {
          _liveDataCache[entry.key.toString()] = entry.value;
        }
        return <FirebaseDeviceEvent>[
          _buildLiveDataEvent(_liveDataCache, now),
        ];
      }
    }

    // 3. Handle null root snapshot when streaming `/solar_system/live_data.json`
    if (data == null) {
      if ((cleanPath == '/' || cleanPath.isEmpty) &&
          _liveDataCache.isNotEmpty) {
        _liveDataCache.clear();
        return <FirebaseDeviceEvent>[
          FirebaseDeviceEvent(
            deviceId: 'SOLAR_001',
            isLiveDataSnapshot: true,
            receivedAt: now,
          ),
        ];
      }
      return const <FirebaseDeviceEvent>[];
    }

    // 4. Root `/` map: may be `/solar_system/live_data` payload directly,
    //    `{ "solar_system": { "live_data": { ... } } }`,
    //    `{ "live_data": { ... } }`, or `/devices` (`SOLAR_001`, `SOLAR_002`).
    if (cleanPath == '/' || cleanPath.isEmpty) {
      if (data is! Map) return const <FirebaseDeviceEvent>[];

      if (data['solar_system'] is Map) {
        final solarSys = data['solar_system'] as Map;
        if (solarSys['live_data'] is Map) {
          final liveMap = solarSys['live_data'] as Map;
          if (!isPatch) _liveDataCache.clear();
          for (final entry in liveMap.entries) {
            _liveDataCache[entry.key.toString()] = entry.value;
          }
          return <FirebaseDeviceEvent>[
            _buildLiveDataEvent(_liveDataCache, now),
          ];
        }
      }

      if (data['live_data'] is Map) {
        final liveMap = data['live_data'] as Map;
        if (!isPatch) _liveDataCache.clear();
        for (final entry in liveMap.entries) {
          _liveDataCache[entry.key.toString()] = entry.value;
        }
        return <FirebaseDeviceEvent>[
          _buildLiveDataEvent(_liveDataCache, now),
        ];
      }

      if (_isLiveDataMap(data)) {
        if (!isPatch) _liveDataCache.clear();
        for (final entry in data.entries) {
          _liveDataCache[entry.key.toString()] = entry.value;
        }
        return <FirebaseDeviceEvent>[
          _buildLiveDataEvent(_liveDataCache, now),
        ];
      }

      // Multi-device `/devices` map: keys are device IDs (e.g. SOLAR_001, SOLAR_002)
      final results = <FirebaseDeviceEvent>[];
      for (final entry in data.entries) {
        final devId = entry.key.toString().trim();
        final node = entry.value;
        if (devId.isNotEmpty && node is Map<String, dynamic>) {
          final parsed = _parseSingleDeviceNode(devId, node, now);
          if (parsed != null) results.add(parsed);
        }
      }
      return results;
    }

    // 5. Sub-path `/solar_system` containing `{ "live_data": { ... } }`
    if (segments.length == 1 &&
        segments[0].toLowerCase() == 'solar_system' &&
        data is Map &&
        data['live_data'] is Map) {
      final liveMap = data['live_data'] as Map;
      if (!isPatch) _liveDataCache.clear();
      for (final entry in liveMap.entries) {
        _liveDataCache[entry.key.toString()] = entry.value;
      }
      return <FirebaseDeviceEvent>[
        _buildLiveDataEvent(_liveDataCache, now),
      ];
    }

    // 6. Sub-path update under `/devices`: e.g. `/SOLAR_001`, `/SOLAR_001/telemetry`, `/SOLAR_001/status`
    if (segments.isEmpty) return const <FirebaseDeviceEvent>[];

    final deviceId = segments[0].trim();
    if (segments.length == 1 && data is Map<String, dynamic>) {
      final parsed = _parseSingleDeviceNode(deviceId, data, now);
      return parsed == null ? const [] : [parsed];
    }

    final subKey = segments[1].trim().toLowerCase();
    if ((subKey == 'telemetry' ||
            subKey == 'latest' ||
            subKey == 'sensordata' ||
            subKey == 'status' ||
            subKey == 'metadata') &&
        data is Map<String, dynamic>) {
      final canonicalKey = segments[1].trim();
      final parsed = _parseSingleDeviceNode(
        deviceId,
        {canonicalKey: data},
        now,
      );
      return parsed == null ? const [] : [parsed];
    }

    return const <FirebaseDeviceEvent>[];
  }

  /// Extracts the newest telemetry map + timestamp from a `/devices/{deviceId}`
  /// cache containing any combination of `latest`, `sensorData`, `telemetry`,
  /// and optional companion root `/sensorData` ([rootSensorData]).
  ({Map<dynamic, dynamic> map, DateTime? timestamp})? _selectDeviceTelemetry(
    Map<dynamic, dynamic> node, {
    Map<dynamic, dynamic>? rootSensorData,
  }) {
    final candidates = <({Map<dynamic, dynamic> map, DateTime? ts, int priority})>[];

    DateTime? extractTs(Map<dynamic, dynamic> m) =>
        SensorReading.parseFirebaseTimestamp(
          m['last_seen'] ??
              m['lastSeen'] ??
              m['heartbeat_utc'] ??
              m['heartbeatUtc'] ??
              m['timestamp'] ??
              m['timestamp_ms'] ??
              m['timestampMs'] ??
              m['received_at'] ??
              m['receivedAt'] ??
              m['updated_at'] ??
              m['updatedAt'] ??
              m['ts'],
        );

    void collectSensorDataMap(Map<dynamic, dynamic> sd, int priority) {
      if (sd.isEmpty) return;
      final hasChildMaps = sd.values.any((v) => v is Map);
      if (hasChildMaps) {
        ({Map<dynamic, dynamic> map, DateTime? ts, String key})? newestChild;
        for (final entry in sd.entries) {
          final v = entry.value;
          if (v is! Map || v.isEmpty) continue;
          final childKey = entry.key.toString();
          final childTs = extractTs(v);
          if (newestChild == null) {
            newestChild = (map: v, ts: childTs, key: childKey);
          } else if (childTs != null && newestChild.ts != null) {
            if (childTs.isAfter(newestChild.ts!)) {
              newestChild = (map: v, ts: childTs, key: childKey);
            }
          } else if (childTs != null && newestChild.ts == null) {
            newestChild = (map: v, ts: childTs, key: childKey);
          } else if (childTs == null &&
              newestChild.ts == null &&
              childKey.compareTo(newestChild.key) > 0) {
            newestChild = (map: v, ts: null, key: childKey);
          }
        }
        if (newestChild != null) {
          candidates.add(
            (map: newestChild.map, ts: newestChild.ts, priority: priority),
          );
        }
      } else {
        candidates.add((map: sd, ts: extractTs(sd), priority: priority));
      }
    }

    final latest = node['latest'];
    if (latest is Map && latest.isNotEmpty) {
      candidates.add((map: latest, ts: extractTs(latest), priority: 4));
    }

    final sensorData = node['sensorData'];
    if (sensorData is Map && sensorData.isNotEmpty) {
      collectSensorDataMap(sensorData, 3);
    }

    final telemetry = node['telemetry'];
    if (telemetry is Map && telemetry.isNotEmpty) {
      candidates.add((map: telemetry, ts: extractTs(telemetry), priority: 2));
    }

    if (rootSensorData != null && rootSensorData.isNotEmpty) {
      collectSensorDataMap(rootSensorData, 1);
    }

    if (candidates.isEmpty) return null;

    candidates.sort((a, b) {
      if (a.ts != null && b.ts != null) {
        final cmp = b.ts!.compareTo(a.ts!);
        if (cmp != 0) return cmp;
      } else if (a.ts != null && b.ts == null) {
        return -1;
      } else if (a.ts == null && b.ts != null) {
        return 1;
      }
      return b.priority.compareTo(a.priority);
    });

    final chosen = candidates.first;
    return (map: chosen.map, timestamp: chosen.ts);
  }

  FirebaseDeviceEvent? _parseSingleDeviceNode(
    String deviceId,
    Map<String, dynamic> node,
    DateTime now, {
    Map<dynamic, dynamic>? rootSensorData,
  }) {
    final hasMetadataChild = node['metadata'] is Map;
    final meta = hasMetadataChild
        ? Map<String, dynamic>.from(node['metadata'] as Map)
        : node;
    final statusMap = node['status'] is Map
        ? Map<String, dynamic>.from(node['status'] as Map)
        : null;
    final selectedTel = _selectDeviceTelemetry(
      node,
      rootSensorData: rootSensorData,
    );
    final telemetryMap = selectedTel?.map ??
        ((node.containsKey('temperature') ||
                node.containsKey('ambient_temperature') ||
                node.containsKey('ambientTemp') ||
                node.containsKey('humidity') ||
                node.containsKey('voltage_v') ||
                node.containsKey('voltage'))
            ? node
            : null);

    final displayName =
        ((meta['name'] ?? meta['display_name']) as String?)?.trim();
    final arrayZone = (meta['array_zone'] as String?)?.trim();
    final deviceModel = ((meta['board_model'] ??
                meta['device_model'] ??
                meta['deviceModel'] ??
                node['deviceModel']) as String?)
            ?.trim();
    final hardwareMac =
        Esp32Device.normalizeMacAddress(meta['hardware_mac']?.toString());
    final factoryMac =
        Esp32Device.normalizeMacAddress(meta['factory_mac']?.toString());
    final chipModel = (meta['chip_model'] as String?)?.trim();
    final rawChipRev = meta['chip_revision'];
    final chipRevision = rawChipRev is int
        ? rawChipRev
        : int.tryParse('${rawChipRev ?? ''}');
    final stationMacVerified = meta.containsKey('station_mac_verified')
        ? (meta['station_mac_verified'] == true && hardwareMac != null)
        : null;
    final firmwareVersion = (meta['firmware_version'] as String?)?.trim();

    String? stateStr = (statusMap?['state'] ?? statusMap?['status']) as String?;
    final localIp =
        ((statusMap?['local_ip'] ?? statusMap?['ip_address']) as String?)
            ?.trim();
    final rssiDbm = statusMap?['rssi_dbm'] is int
        ? statusMap!['rssi_dbm'] as int
        : null;

    // Hardware heartbeat timestamps: note that `metadata.updated_at` is written
    // by Flutter metadata sync and is intentionally NOT treated as an ESP32 heartbeat.
    final metadataHeartbeat = hasMetadataChild
        ? SensorReading.parseFirebaseTimestamp(
            meta['last_seen'] ??
                meta['lastSeen'] ??
                meta['heartbeat_utc'] ??
                meta['heartbeatUtc'],
          )
        : null;
    final statusLastSeen = SensorReading.parseFirebaseTimestamp(
      statusMap?['last_seen'] ??
          statusMap?['lastSeen'] ??
          statusMap?['updated_at'],
    );
    final telTimestamp = selectedTel?.timestamp ??
        SensorReading.parseFirebaseTimestamp(
          telemetryMap?['last_seen'] ??
              telemetryMap?['lastSeen'] ??
              telemetryMap?['timestamp'] ??
              telemetryMap?['timestamp_ms'] ??
              telemetryMap?['timestampMs'] ??
              telemetryMap?['received_at'] ??
              telemetryMap?['updated_at'] ??
              telemetryMap?['ts'],
        );
    final candidatesTs = <DateTime>[
      if (metadataHeartbeat != null) metadataHeartbeat,
      if (telTimestamp != null) telTimestamp,
      if (statusLastSeen != null) statusLastSeen,
    ]..sort((a, b) => b.compareTo(a));
    final lastSeen = candidatesTs.isNotEmpty ? candidatesTs.first : null;
    final hasExplicitTs = lastSeen != null;

    SensorReading? reading;
    if (telemetryMap != null) {
      try {
        final parsed = SensorReading.fromFirebaseDeviceTelemetry(
          telemetryMap,
          receivedAt: lastSeen ?? now,
        );
        if (parsed.activeChannelCount > 0) {
          reading = parsed;
          stateStr ??= 'online';
        }
      } catch (_) {
        reading = null;
      }
    }

    return FirebaseDeviceEvent(
      deviceId: deviceId,
      displayName: displayName,
      arrayZone: arrayZone,
      deviceModel: deviceModel,
      hardwareMac: hardwareMac,
      factoryMac: factoryMac,
      chipModel: chipModel,
      chipRevision: chipRevision,
      stationMacVerified: stationMacVerified,
      firmwareVersion: firmwareVersion,
      status: stateStr?.trim().toLowerCase(),
      localIp: localIp,
      rssiDbm: rssiDbm,
      lastSeen: lastSeen ?? reading?.receivedAt,
      reading: reading,
      hasExplicitTimestamp: hasExplicitTs,
      receivedAt: now,
    );
  }

  @override
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    await stopSolarMonitoringStream();
    if (!config.hasDatabaseUrl || !config.hasSolarMonitoringPath) {
      return;
    }

    final targetId = config.solarMonitoringDeviceId.trim().isNotEmpty
        ? config.solarMonitoringDeviceId.trim()
        : FirebaseProjectConfig.defaultSolarMonitoringDeviceId;
    final solarPath = config.normalizedSolarMonitoringPath;
    final uri = config.buildDatabaseRestUri(solarPath, idToken: idToken);
    await _startSolarMonitoringStreamAtUri(
      uri,
      solarPath: solarPath,
      targetDeviceId: targetId,
    );
  }

  @visibleForTesting
  Future<void> debugStartSolarMonitoringStreamAtUri(
    Uri uri, {
    String solarPath = '/SolarMonitoring',
    String targetDeviceId = FirebaseProjectConfig.defaultSolarMonitoringDeviceId,
  }) async {
    await stopSolarMonitoringStream();
    await _startSolarMonitoringStreamAtUri(
      uri,
      solarPath: solarPath,
      targetDeviceId: targetDeviceId,
    );
  }

  Future<void> _startSolarMonitoringStreamAtUri(
    Uri uri, {
    required String solarPath,
    required String targetDeviceId,
  }) async {
    _solarTargetDeviceId = targetDeviceId;

    try {
      _solarSseHandle = await openPlatformSse(
        uri: uri,
        connectTimeout: _sseConnectTimeout,
        maxRedirects: _maxSseRedirects,
        onEvent: (eventName, rawData) {
          if (_disposed) return;
          final evName = eventName.toLowerCase();
          if ((evName == 'put' || evName == 'patch') && rawData.isNotEmpty) {
            _handleSolarSseJsonPayload(rawData, isPatch: evName == 'patch');
          } else if (evName == 'cancel' || evName == 'auth_revoked') {
            _solarStreaming = false;
            _emitSolarStreamError(
              'Firebase Realtime Database revoked read access to $solarPath (authentication expired or permission denied).',
              isAuthError: true,
            );
          }
        },
        onError: (Object error) {
          _solarStreaming = false;
          _emitSolarStreamError(
            'Firebase SolarMonitoring stream interrupted: $error',
          );
        },
        onDone: () {
          final wasStreaming = _solarStreaming;
          _solarStreaming = false;
          if (wasStreaming && !_disposed) {
            _emitSolarStreamError(
              'Firebase SolarMonitoring stream disconnected.',
            );
          }
        },
      );
      _solarStreaming = true;
    } on PlatformHttpException catch (e) {
      if (e.message == 'HTTP 401' || e.message == 'HTTP 403') {
        throw FirebaseServiceException(
          'permission-denied',
          'Firebase authentication or security rules denied read access to $solarPath (${e.message}).',
        );
      }
      if (e.message == 'HTTP 429' ||
          e.message == 'HTTP 402' ||
          e.message == 'HTTP 503') {
        throw FirebaseServiceException(
          'quota-exceeded',
          'Firebase Spark free-tier quota exceeded ($solarPath, ${e.message}). '
          'Live stream paused; cached data and Open-Meteo remain available.',
        );
      }
      if (e.message.startsWith('HTTP ')) {
        final code = e.message.substring(5).trim();
        throw FirebaseServiceException(
          'stream-http-$code',
          'Firebase SolarMonitoring stream ($solarPath) rejected with HTTP $code.',
        );
      }
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase SolarMonitoring stream ($solarPath): ${e.message}',
      );
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase SolarMonitoring stream ($solarPath): $e',
      );
    }
  }

  void _emitSolarStreamError(String message, {bool isAuthError = false}) {
    if (_disposed) return;
    _streamController.add(
      FirebaseDeviceEvent(
        deviceId: _solarTargetDeviceId,
        isSolarMonitoringSnapshot: true,
        freshnessVerified: false,
        isAuthOrPermissionError: isAuthError,
        connectionError: message,
        receivedAt: DateTime.now(),
      ),
    );
  }

  void _handleSolarSseJsonPayload(String rawJson, {bool isPatch = false}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return;
      final path = (decoded['path'] as String?) ?? '/';
      final data = decoded['data'];
      final events = parseSolarMonitoringTree(
        path,
        data,
        isPatch: isPatch,
      );
      for (final ev in events) {
        if (!_disposed) {
          _streamController.add(ev);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FirebaseRealtimeService] Ignored SolarMonitoring SSE frame: $e');
      }
    }
  }

  @override
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) {
    final now = receivedAt ?? DateTime.now();
    final result = _solarAdapter.applyEvent(
      path: path,
      data: data,
      receivedAt: now,
      isPatch: isPatch,
      isInitial: isInitial,
    );
    return <FirebaseDeviceEvent>[
      FirebaseDeviceEvent(
        deviceId: _solarTargetDeviceId,
        isSolarMonitoringSnapshot: true,
        freshnessVerified: result.hasObservedLiveChange,
        lastSeen: result.hasObservedLiveChange ? now : null,
        reading: result.reading,
        receivedAt: now,
      ),
    ];
  }

  @override
  Future<void> startDeviceNodeStream({
    required FirebaseProjectConfig config,
    required String deviceId,
    String? idToken,
  }) async {
    await stopDeviceNodeStream();
    if (!config.hasDatabaseUrl) return;

    final primaryId = config.solarMonitoringDeviceId.trim().isNotEmpty
        ? config.solarMonitoringDeviceId.trim()
        : FirebaseProjectConfig.defaultSolarMonitoringDeviceId;
    final cleanId = deviceId.trim().isNotEmpty ? deviceId.trim() : primaryId;
    final devicePath = config.buildDeviceNodePath(cleanId);
    final uri = config.buildDatabaseRestUri(devicePath, idToken: idToken);
    final companionRootSensorDataUri = cleanId == primaryId
        ? config.buildDatabaseRestUri('/sensorData', idToken: idToken)
        : null;
    await _startDeviceNodeStreamAtUri(
      uri,
      deviceId: cleanId,
      devicePath: devicePath,
      companionRootSensorDataUri: companionRootSensorDataUri,
    );
  }

  @visibleForTesting
  Future<void> debugStartDeviceNodeStreamAtUri(
    Uri uri, {
    String deviceId = FirebaseProjectConfig.defaultSolarMonitoringDeviceId,
    String devicePath = '/devices/SOLAR_001',
    Uri? companionRootSensorDataUri,
  }) async {
    await stopDeviceNodeStream();
    await _startDeviceNodeStreamAtUri(
      uri,
      deviceId: deviceId,
      devicePath: devicePath,
      companionRootSensorDataUri: companionRootSensorDataUri,
    );
  }

  Future<void> _startDeviceNodeStreamAtUri(
    Uri uri, {
    required String deviceId,
    required String devicePath,
    Uri? companionRootSensorDataUri,
  }) async {
    if (_deviceNodeTargetId != deviceId) {
      _deviceNodeCache.clear();
      _rootSensorDataCache.clear();
      _lastDeviceTelemetryFingerprint = null;
      _hasObservedLiveDeviceChange = false;
    }
    _deviceNodeTargetId = deviceId;
    _deviceNodeInitialReceived = false;
    _rootSensorDataInitialReceived = false;

    try {
      _deviceNodeSseHandle = await openPlatformSse(
        uri: uri,
        connectTimeout: _sseConnectTimeout,
        maxRedirects: _maxSseRedirects,
        onEvent: (eventName, rawData) {
          if (_disposed) return;
          final evName = eventName.toLowerCase();
          if ((evName == 'put' || evName == 'patch') && rawData.isNotEmpty) {
            _handleDeviceNodeSseJsonPayload(rawData, isPatch: evName == 'patch');
          } else if (evName == 'cancel' || evName == 'auth_revoked') {
            _deviceNodeStreaming = false;
            _emitDeviceNodeStreamError(
              'Firebase Realtime Database revoked read access to $devicePath (authentication expired or permission denied).',
              isAuthError: true,
            );
          }
        },
        onError: (Object error) {
          _deviceNodeStreaming = false;
          final msg = error.toString().toLowerCase();
          final isQuota = msg.contains('429') ||
              msg.contains('402') ||
              msg.contains('quota') ||
              msg.contains('bandwidth');
          if (_rootSensorDataSseHandle == null || isQuota) {
            _emitDeviceNodeStreamError(
              isQuota
                  ? 'Firebase Spark free-tier quota exceeded ($devicePath). Cached data and Open-Meteo remain available.'
                  : 'Firebase stream ($devicePath) interrupted: $error',
              isQuotaError: isQuota,
            );
          }
        },
        onDone: () {
          final wasStreaming = _deviceNodeStreaming;
          _deviceNodeStreaming = _rootSensorDataSseHandle != null;
          if (wasStreaming && !_deviceNodeStreaming && !_disposed) {
            _emitDeviceNodeStreamError(
              'Firebase stream ($devicePath) disconnected.',
            );
          }
        },
      );
      _deviceNodeStreaming = true;
    } on PlatformHttpException catch (e) {
      if (e.message == 'HTTP 401' || e.message == 'HTTP 403') {
        throw FirebaseServiceException(
          'permission-denied',
          'Firebase authentication or security rules denied read access to $devicePath (${e.message}).',
        );
      }
      if (e.message == 'HTTP 429' ||
          e.message == 'HTTP 402' ||
          e.message == 'HTTP 503') {
        throw FirebaseServiceException(
          'quota-exceeded',
          'Firebase Spark free-tier quota exceeded ($devicePath, ${e.message}). '
          'Live stream paused; cached readings, Open-Meteo weather/AQI, and Local HTTP fallback remain available.',
        );
      }
      if (e.message.startsWith('HTTP ')) {
        final code = e.message.substring(5).trim();
        throw FirebaseServiceException(
          'stream-http-$code',
          'Firebase stream ($devicePath) rejected with HTTP $code.',
        );
      }
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase stream ($devicePath): ${e.message}',
      );
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      throw FirebaseServiceException(
        'stream-network-error',
        'Unable to connect to Firebase stream ($devicePath): $e',
      );
    }

    if (companionRootSensorDataUri != null) {
      try {
        _rootSensorDataSseHandle = await openPlatformSse(
          uri: companionRootSensorDataUri,
          connectTimeout: _sseConnectTimeout,
          maxRedirects: _maxSseRedirects,
          onEvent: (eventName, rawData) {
            if (_disposed) return;
            final evName = eventName.toLowerCase();
            if ((evName == 'put' || evName == 'patch') && rawData.isNotEmpty) {
              _handleRootSensorDataSseJsonPayload(
                rawData,
                isPatch: evName == 'patch',
              );
            }
          },
          onError: (_) {
            _rootSensorDataSseHandle = null;
          },
          onDone: () {
            _rootSensorDataSseHandle = null;
          },
        );
      } catch (_) {
        // Non-fatal if root `/sensorData` is absent or restricted once
        // firmware migrates exclusively to `/devices/SOLAR_001/latest`.
        _rootSensorDataSseHandle = null;
      }
    }
  }

  void _emitDeviceNodeStreamError(
    String message, {
    bool isAuthError = false,
    bool isQuotaError = false,
  }) {
    if (_disposed) return;
    _streamController.add(
      FirebaseDeviceEvent(
        deviceId: _deviceNodeTargetId,
        isDeviceNodeSnapshot: true,
        freshnessVerified: false,
        isAuthOrPermissionError: isAuthError,
        isQuotaExceededError: isQuotaError,
        connectionError: message,
        receivedAt: DateTime.now(),
      ),
    );
  }

  void _handleDeviceNodeSseJsonPayload(String rawJson, {bool isPatch = false}) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return;
      final path = (decoded['path'] as String?) ?? '/';
      final data = decoded['data'];
      final isFirst = !_deviceNodeInitialReceived;
      _deviceNodeInitialReceived = true;
      final events = parseDeviceNodeTree(
        _deviceNodeTargetId,
        path,
        data,
        isPatch: isPatch,
        isInitial: isFirst,
      );
      for (final ev in events) {
        if (!_disposed) {
          _streamController.add(ev);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FirebaseRealtimeService] Ignored device SSE frame: $e');
      }
    }
  }

  void _applyPatchToCache(
    Map<String, dynamic> target,
    List<String> segments,
    dynamic data, {
    required bool isPatch,
  }) {
    if (segments.isEmpty) {
      if (data == null) {
        target.clear();
      } else if (data is Map) {
        if (!isPatch) target.clear();
        for (final entry in data.entries) {
          target[entry.key.toString()] = _cloneJsonValue(entry.value);
        }
      }
      return;
    }

    Map<String, dynamic> cursor = target;
    for (var i = 0; i < segments.length - 1; i++) {
      final key = segments[i];
      final existing = cursor[key];
      if (existing is Map<String, dynamic>) {
        cursor = existing;
      } else if (existing is Map) {
        final promoted = Map<String, dynamic>.from(existing);
        cursor[key] = promoted;
        cursor = promoted;
      } else {
        if (data == null) return;
        final created = <String, dynamic>{};
        cursor[key] = created;
        cursor = created;
      }
    }

    final leaf = segments.last;
    if (data == null) {
      cursor.remove(leaf);
      return;
    }
    if (isPatch && data is Map && cursor[leaf] is Map) {
      final existing = Map<String, dynamic>.from(cursor[leaf] as Map);
      for (final entry in data.entries) {
        if (entry.value == null) {
          existing.remove(entry.key.toString());
        } else {
          existing[entry.key.toString()] = _cloneJsonValue(entry.value);
        }
      }
      cursor[leaf] = existing;
    } else {
      cursor[leaf] = _cloneJsonValue(data);
    }
  }

  dynamic _cloneJsonValue(dynamic value) {
    if (value is Map) {
      return Map<String, dynamic>.fromEntries(
        value.entries.map(
          (e) => MapEntry(e.key.toString(), _cloneJsonValue(e.value)),
        ),
      );
    }
    if (value is List) {
      return value.map(_cloneJsonValue).toList();
    }
    return value;
  }

  void _handleRootSensorDataSseJsonPayload(
    String rawJson, {
    bool isPatch = false,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return;
      final path = (decoded['path'] as String?) ?? '/';
      final data = decoded['data'];
      final isFirst = !_rootSensorDataInitialReceived;
      _rootSensorDataInitialReceived = true;

      final segments = path
          .trim()
          .split('/')
          .where((s) => s.trim().isNotEmpty)
          .toList();
      _applyPatchToCache(
        _rootSensorDataCache,
        segments,
        data,
        isPatch: isPatch,
      );

      final events = _evaluateCachedDeviceNode(
        _deviceNodeTargetId,
        DateTime.now(),
        isInitial: isFirst,
      );
      for (final ev in events) {
        if (!_disposed) {
          _streamController.add(ev);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FirebaseRealtimeService] Ignored root /sensorData SSE frame: $e');
      }
    }
  }

  String _fingerprintReading(
    SensorReading? reading,
    DateTime? explicitHeartbeatTs,
    Map<dynamic, dynamic>? rawSampleCounterSource,
  ) {
    if (reading == null) return '';
    final sampleCounter = rawSampleCounterSource?['sampleTimeMs'] ??
        rawSampleCounterSource?['updatedMillis'] ??
        rawSampleCounterSource?['seq'] ??
        '';
    return [
      reading.panelVoltage?.toStringAsFixed(4) ?? '',
      reading.panelCurrent?.toStringAsFixed(6) ?? '',
      reading.powerWatts?.toStringAsFixed(4) ?? '',
      reading.ambientTemperature?.toStringAsFixed(3) ?? '',
      reading.humidity?.toStringAsFixed(3) ?? '',
      reading.panelTemperature?.toStringAsFixed(3) ?? '',
      reading.solarIrradianceWm2?.toStringAsFixed(2) ?? '',
      reading.lightIntensity?.toStringAsFixed(2) ?? '',
      reading.dustLevel?.toStringAsFixed(2) ?? '',
      reading.batteryVoltage?.toStringAsFixed(3) ?? '',
      reading.batteryPercentage?.toStringAsFixed(1) ?? '',
      reading.systemStatus ?? '',
      explicitHeartbeatTs?.toUtc().toIso8601String() ?? '',
      '$sampleCounter',
    ].join('|');
  }

  List<FirebaseDeviceEvent> _evaluateCachedDeviceNode(
    String deviceId,
    DateTime now, {
    required bool isInitial,
  }) {
    final parsed = _parseSingleDeviceNode(
      deviceId,
      _deviceNodeCache,
      now,
      rootSensorData:
          _rootSensorDataCache.isEmpty ? null : _rootSensorDataCache,
    );
    final reading = parsed?.reading;
    final hasExplicitTs = parsed?.hasExplicitTimestamp ?? false;
    final selectedRaw = _selectDeviceTelemetry(
      _deviceNodeCache,
      rootSensorData:
          _rootSensorDataCache.isEmpty ? null : _rootSensorDataCache,
    );
    final fp = _fingerprintReading(
      reading,
      hasExplicitTs ? parsed?.lastSeen : null,
      selectedRaw?.map,
    );

    if (reading != null && reading.activeChannelCount > 0) {
      if (isInitial) {
        _lastDeviceTelemetryFingerprint ??= fp;
      } else {
        if (_lastDeviceTelemetryFingerprint == null ||
            fp != _lastDeviceTelemetryFingerprint) {
          _hasObservedLiveDeviceChange = true;
          _lastDeviceTelemetryFingerprint = fp;
        }
      }
    }

    final bool verifiedFresh = reading != null &&
        reading.activeChannelCount > 0 &&
        (hasExplicitTs || _hasObservedLiveDeviceChange);

    return <FirebaseDeviceEvent>[
      FirebaseDeviceEvent(
        deviceId: deviceId,
        displayName: parsed?.displayName,
        arrayZone: parsed?.arrayZone,
        deviceModel: parsed?.deviceModel,
        hardwareMac: parsed?.hardwareMac,
        factoryMac: parsed?.factoryMac,
        chipModel: parsed?.chipModel,
        chipRevision: parsed?.chipRevision,
        stationMacVerified: parsed?.stationMacVerified,
        firmwareVersion: parsed?.firmwareVersion,
        status: parsed?.status,
        localIp: parsed?.localIp,
        rssiDbm: parsed?.rssiDbm,
        lastSeen: hasExplicitTs
            ? parsed?.lastSeen
            : (verifiedFresh ? now : null),
        reading: reading,
        isDeviceNodeSnapshot: true,
        hasExplicitTimestamp: hasExplicitTs,
        freshnessVerified: verifiedFresh,
        receivedAt: now,
      ),
    ];
  }

  @override
  List<FirebaseDeviceEvent> parseDeviceNodeTree(
    String deviceId,
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) {
    final now = receivedAt ?? DateTime.now();
    final segments = path
        .trim()
        .split('/')
        .where((s) => s.trim().isNotEmpty)
        .toList();

    _applyPatchToCache(
      _deviceNodeCache,
      segments,
      data,
      isPatch: isPatch,
    );

    return _evaluateCachedDeviceNode(
      deviceId,
      now,
      isInitial: isInitial,
    );
  }

  @override
  Future<void> stopDeviceNodeStream() async {
    _deviceNodeStreaming = false;
    await _deviceNodeSseHandle?.close();
    _deviceNodeSseHandle = null;
    await _rootSensorDataSseHandle?.close();
    _rootSensorDataSseHandle = null;
    _deviceNodeInitialReceived = false;
    _rootSensorDataInitialReceived = false;
  }

  @override
  Future<void> stopRealtimeStream() async {
    _streaming = false;
    await _sseHandle?.close();
    _sseHandle = null;
  }

  @override
  Future<void> stopSolarMonitoringStream() async {
    _solarStreaming = false;
    await _solarSseHandle?.close();
    _solarSseHandle = null;
    _solarAdapter.reset();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stopRealtimeStream());
    unawaited(stopSolarMonitoringStream());
    unawaited(stopDeviceNodeStream());
    _streamController.close();
  }
}
