import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../models/sensor_reading.dart';
import 'solar_monitoring_adapter.dart';

/// Real-time device snapshot or delta received from Firebase Realtime Database
/// (`/solar_system/live_data`, `/SolarMonitoring`, or `/devices/{deviceId}`).
class FirebaseDeviceEvent {
  final String deviceId; // e.g. 'SOLAR_001', 'SOLAR_002', 'SOLAR_003'
  final String? displayName;
  final String? arrayZone;
  final String? hardwareMac;
  final String? firmwareVersion;
  final String? status; // 'online' | 'offline' | 'stale' | custom status
  final String? systemStatus; // Display status from `/solar_system/live_data/status`
  final String? localIp;
  final int? rssiDbm;
  final DateTime? lastSeen;
  final SensorReading? reading;
  final bool isLiveDataSnapshot;
  final bool isSolarMonitoringSnapshot;
  final bool freshnessVerified;
  final bool isAuthOrPermissionError;
  final String? connectionError;
  final DateTime receivedAt;

  const FirebaseDeviceEvent({
    required this.deviceId,
    this.displayName,
    this.arrayZone,
    this.hardwareMac,
    this.firmwareVersion,
    this.status,
    this.systemStatus,
    this.localIp,
    this.rssiDbm,
    this.lastSeen,
    this.reading,
    this.isLiveDataSnapshot = false,
    this.isSolarMonitoringSnapshot = false,
    this.freshnessVerified = true,
    this.isAuthOrPermissionError = false,
    this.connectionError,
    required this.receivedAt,
  });
}

class FirebaseServiceException implements Exception {
  final String code;
  final String message;

  const FirebaseServiceException(this.code, this.message);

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
    int limitToLast = 500,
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

  /// Opens a dedicated read-only Firebase RTDB SSE stream on `config.normalizedSolarMonitoringPath`
  /// (default `/SolarMonitoring`) mapping nested DS18B20/INA226/SHT31 sensors to [deviceId].
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  });

  Future<void> stopSolarMonitoringStream();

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
/// implemented over `dart:io` [HttpClient] (REST + `text/event-stream` SSE) so
/// it runs with 100% parity on both Android and Windows Desktop without native
/// C++ desktop plugin build failures.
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

  HttpClient? _sseClient;
  StreamSubscription<String>? _sseLineSub;
  bool _streaming = false;

  HttpClient? _solarSseClient;
  StreamSubscription<String>? _solarSseSub;
  bool _solarStreaming = false;

  bool _disposed = false;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _streamController.stream;

  @override
  bool get isStreaming => _streaming;

  @override
  bool get isSolarMonitoringStreaming => _solarStreaming;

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
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 6));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.write(
        jsonEncode({
          'email': cleanEmail,
          'password': password,
          'returnSecureToken': true,
        }),
      );
      final resp = await req.close().timeout(const Duration(seconds: 6));
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 6));
      final decoded = jsonDecode(body);

      if (resp.statusCode != HttpStatus.ok || decoded is! Map<String, dynamic>) {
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
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> signOut() async {
    await stopRealtimeStream();
    await stopSolarMonitoringStream();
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
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 12));

      if (resp.statusCode == HttpStatus.unauthorized ||
          resp.statusCode == HttpStatus.forbidden) {
        throw const FirebaseServiceException(
          'permission-denied',
          'Firebase Security Rules denied read access. Sign in with an authorized account.',
        );
      }
      if (resp.statusCode != HttpStatus.ok) {
        throw FirebaseServiceException(
          'http-${resp.statusCode}',
          'Firebase Realtime Database returned HTTP ${resp.statusCode}.',
        );
      }

      final decoded = jsonDecode(body);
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
    } finally {
      client.close(force: true);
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
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final req =
          await client.patchUrl(uri).timeout(const Duration(seconds: 5));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.write(
        jsonEncode({
          'device_id': device.id,
          'name': device.name,
          'array_zone': device.normalizedArrayZone,
          if (device.hardwareMac != null) 'hardware_mac': device.hardwareMac,
          if (device.firmwareVersion != null)
            'firmware_version': device.firmwareVersion,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
      final resp = await req.close().timeout(const Duration(seconds: 5));
      await resp.drain<void>();
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> removeDeviceFromCloud({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
  }) async {
    if (!config.isConfigured) return;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      for (final path in ['/devices/$deviceId', '/history/$deviceId']) {
        final uri = config.buildDatabaseRestUri(path, idToken: idToken);
        final req =
            await client.deleteUrl(uri).timeout(const Duration(seconds: 5));
        final resp = await req.close().timeout(const Duration(seconds: 5));
        await resp.drain<void>();
      }
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = 500,
  }) async {
    if (!config.isConfigured) return const <SensorReading>[];
    final uri = config.buildDatabaseRestUri(
      '/history/$deviceId',
      idToken: idToken,
      query: {
        'orderBy': '"received_at"',
        'limitToLast': '$limitToLast',
      },
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 6));
      final resp = await req.close().timeout(const Duration(seconds: 6));
      if (resp.statusCode != HttpStatus.ok) {
        return const <SensorReading>[];
      }
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 6));
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return const <SensorReading>[];
      }
      final samples = <SensorReading>[];
      for (final entry in decoded.values) {
        if (entry is Map<String, dynamic>) {
          try {
            samples.add(SensorReading.fromJson(entry));
          } catch (_) {}
        }
      }
      samples.sort((a, b) => a.receivedAt.compareTo(b.receivedAt));
      return samples;
    } finally {
      client.close(force: true);
    }
  }

  static const Duration _sseConnectTimeout = Duration(seconds: 15);
  static const int _maxSseRedirects = 5;

  /// Opens a Firebase RTDB SSE response, following HTTP redirects manually so
  /// `Accept: text/event-stream` and `Cache-Control: no-cache` headers are
  /// preserved across regional streaming host redirects.
  Future<HttpClientResponse> _openSseResponse(
    HttpClient client,
    Uri initialUri,
  ) async {
    client.connectionTimeout = _sseConnectTimeout;
    var currentUri = initialUri;
    for (var hop = 0; hop <= _maxSseRedirects; hop++) {
      final req = await client.getUrl(currentUri).timeout(_sseConnectTimeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final resp = await req.close().timeout(_sseConnectTimeout);

      final code = resp.statusCode;
      final isRedirect = code == HttpStatus.movedPermanently ||
          code == HttpStatus.found ||
          code == HttpStatus.seeOther ||
          code == HttpStatus.temporaryRedirect ||
          code == HttpStatus.permanentRedirect;
      if (!isRedirect) {
        return resp;
      }

      final location = resp.headers.value(HttpHeaders.locationHeader);
      await resp.drain<void>();
      if (location == null || location.trim().isEmpty) {
        throw const FirebaseServiceException(
          'stream-redirect-error',
          'Firebase Realtime Database returned a redirect without a Location header.',
        );
      }
      currentUri = currentUri.resolve(location.trim());
    }
    throw const FirebaseServiceException(
      'stream-redirect-loop',
      'Firebase Realtime Database exceeded the maximum SSE redirect limit.',
    );
  }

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
    final client = HttpClient();
    _sseClient = client;

    try {
      final resp = await _openSseResponse(client, uri);

      if (resp.statusCode != HttpStatus.ok) {
        client.close(force: true);
        _sseClient = null;
        throw FirebaseServiceException(
          'stream-http-${resp.statusCode}',
          'Firebase live stream ($livePath) rejected with HTTP ${resp.statusCode}.',
        );
      }

      _streaming = true;
      String? currentEvent;
      final dataBuffer = StringBuffer();

      _sseLineSub = resp
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (String line) {
          if (_disposed) return;
          if (line.isEmpty) {
            // End of SSE frame
            if ((currentEvent == 'put' || currentEvent == 'patch') &&
                dataBuffer.isNotEmpty) {
              _handleSseJsonPayload(
                dataBuffer.toString(),
                isPatch: currentEvent == 'patch',
              );
            }
            currentEvent = null;
            dataBuffer.clear();
            return;
          }
          if (line.startsWith('event:')) {
            currentEvent = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            dataBuffer.write(line.substring(5).trim());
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
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      client.close(force: true);
      _sseClient = null;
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
    if (subKey == 'telemetry' && data is Map<String, dynamic>) {
      final parsed = _parseSingleDeviceNode(
        deviceId,
        {'telemetry': data},
        now,
      );
      return parsed == null ? const [] : [parsed];
    }
    if (subKey == 'status' && data is Map<String, dynamic>) {
      final parsed = _parseSingleDeviceNode(
        deviceId,
        {'status': data},
        now,
      );
      return parsed == null ? const [] : [parsed];
    }
    if (subKey == 'metadata' && data is Map<String, dynamic>) {
      final parsed = _parseSingleDeviceNode(
        deviceId,
        {'metadata': data},
        now,
      );
      return parsed == null ? const [] : [parsed];
    }

    return const <FirebaseDeviceEvent>[];
  }

  FirebaseDeviceEvent? _parseSingleDeviceNode(
    String deviceId,
    Map<String, dynamic> node,
    DateTime now,
  ) {
    final meta = node['metadata'] is Map<String, dynamic>
        ? node['metadata'] as Map<String, dynamic>
        : node;
    final statusMap = node['status'] is Map<String, dynamic>
        ? node['status'] as Map<String, dynamic>
        : null;
    final telemetryMap = node['telemetry'] is Map<String, dynamic>
        ? node['telemetry'] as Map<String, dynamic>
        : (node.containsKey('temperature') ||
                node.containsKey('ambient_temperature') ||
                node.containsKey('humidity')
            ? node
            : null);

    final displayName =
        ((meta['name'] ?? meta['display_name']) as String?)?.trim();
    final arrayZone = (meta['array_zone'] as String?)?.trim();
    final hardwareMac = (meta['hardware_mac'] as String?)?.trim();
    final firmwareVersion = (meta['firmware_version'] as String?)?.trim();

    String? stateStr = (statusMap?['state'] ?? statusMap?['status']) as String?;
    final localIp =
        ((statusMap?['local_ip'] ?? statusMap?['ip_address']) as String?)
            ?.trim();
    final rssiDbm = statusMap?['rssi_dbm'] is int
        ? statusMap!['rssi_dbm'] as int
        : null;

    DateTime? lastSeen;
    final rawLastSeen =
        statusMap?['last_seen'] ?? telemetryMap?['timestamp'] ?? telemetryMap?['received_at'];
    if (rawLastSeen is String) {
      lastSeen = DateTime.tryParse(rawLastSeen);
    } else if (rawLastSeen is int) {
      lastSeen = DateTime.fromMillisecondsSinceEpoch(
        rawLastSeen > 10000000000 ? rawLastSeen : rawLastSeen * 1000,
      );
    }

    SensorReading? reading;
    if (telemetryMap != null) {
      try {
        reading = SensorReading.fromJson(
          telemetryMap,
          receivedAt: lastSeen ?? now,
        );
        stateStr ??= 'online';
      } catch (_) {
        reading = null;
      }
    }

    return FirebaseDeviceEvent(
      deviceId: deviceId,
      displayName: displayName,
      arrayZone: arrayZone,
      hardwareMac: hardwareMac,
      firmwareVersion: firmwareVersion,
      status: stateStr?.trim().toLowerCase(),
      localIp: localIp,
      rssiDbm: rssiDbm,
      lastSeen: lastSeen ?? reading?.receivedAt,
      reading: reading,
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
    final client = HttpClient();
    _solarSseClient = client;

    try {
      final resp = await _openSseResponse(client, uri);

      if (resp.statusCode == HttpStatus.unauthorized ||
          resp.statusCode == HttpStatus.forbidden) {
        client.close(force: true);
        _solarSseClient = null;
        throw FirebaseServiceException(
          'permission-denied',
          'Firebase authentication or security rules denied read access to $solarPath (HTTP ${resp.statusCode}).',
        );
      }
      if (resp.statusCode != HttpStatus.ok) {
        client.close(force: true);
        _solarSseClient = null;
        throw FirebaseServiceException(
          'stream-http-${resp.statusCode}',
          'Firebase SolarMonitoring stream ($solarPath) rejected with HTTP ${resp.statusCode}.',
        );
      }

      _solarStreaming = true;
      String? currentEvent;
      final dataBuffer = StringBuffer();

      _solarSseSub = resp
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (String line) {
          if (_disposed) return;
          if (line.isEmpty) {
            final evName = currentEvent?.toLowerCase();
            if ((evName == 'put' || evName == 'patch') &&
                dataBuffer.isNotEmpty) {
              _handleSolarSseJsonPayload(
                dataBuffer.toString(),
                isPatch: evName == 'patch',
              );
            } else if (evName == 'cancel' || evName == 'auth_revoked') {
              _solarStreaming = false;
              _emitSolarStreamError(
                'Firebase Realtime Database revoked read access to $solarPath (authentication expired or permission denied).',
                isAuthError: true,
              );
            }
            currentEvent = null;
            dataBuffer.clear();
            return;
          }
          if (line.startsWith('event:')) {
            currentEvent = line.substring(6).trim();
          } else if (line.startsWith('data:')) {
            dataBuffer.write(line.substring(5).trim());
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
    } on FirebaseServiceException {
      rethrow;
    } catch (e) {
      client.close(force: true);
      _solarSseClient = null;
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
  Future<void> stopRealtimeStream() async {
    _streaming = false;
    await _sseLineSub?.cancel();
    _sseLineSub = null;
    try {
      _sseClient?.close(force: true);
    } catch (_) {}
    _sseClient = null;
  }

  @override
  Future<void> stopSolarMonitoringStream() async {
    _solarStreaming = false;
    await _solarSseSub?.cancel();
    _solarSseSub = null;
    try {
      _solarSseClient?.close(force: true);
    } catch (_) {}
    _solarSseClient = null;
    _solarAdapter.reset();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stopRealtimeStream());
    unawaited(stopSolarMonitoringStream());
    _streamController.close();
  }
}
