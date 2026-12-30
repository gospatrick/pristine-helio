import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/daily_readings.dart';
import '../models/data_source_mode.dart';
import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../models/sensor_reading.dart';
import '../services/customer_auth_service.dart';
import '../services/esp32_service.dart';
import '../services/firebase_realtime_service.dart';
import '../services/sensor_history_store.dart';
import 'demo_data_provider.dart';

/// Connection lifecycle for an individual ESP32-S3 solar monitoring unit.
enum Esp32ConnectionStatus {
  disconnected,
  connecting,
  connected,
  reconnecting,
  error,
}

/// Telemetry freshness classification separating verified live updates from
/// unverified initial Firebase snapshots lacking hardware timestamps.
enum TelemetryFreshness {
  none,
  unverified,
  live,
  stale,
  error,
}

/// Genuine 5-state hardware device status requested for `/devices/SOLAR_001`.
/// Never marks a device [online] merely because Firebase authentication succeeded.
enum DeviceHealthStatus {
  online,
  partial,
  waitingForData,
  offline,
  registrationError;

  String get label {
    switch (this) {
      case DeviceHealthStatus.online:
        return 'ONLINE';
      case DeviceHealthStatus.partial:
        return 'PARTIAL';
      case DeviceHealthStatus.waitingForData:
        return 'WAITING FOR DATA';
      case DeviceHealthStatus.offline:
        return 'OFFLINE';
      case DeviceHealthStatus.registrationError:
        return 'REGISTRATION ERROR';
    }
  }
}

/// Isolated runtime state and history store for a single registered [Esp32Device]
/// (`SOLAR_001`, `SOLAR_002`, `SOLAR_003`, …).
class Esp32DeviceSession {
  Esp32Device device;
  final SensorHistoryStore historyStore;

  Esp32ConnectionStatus status = Esp32ConnectionStatus.disconnected;
  TelemetryFreshness freshness = TelemetryFreshness.none;
  bool isStale = false;
  bool isRefreshing = false;
  bool isTestingConnection = false;
  bool isWaitingForData = false;
  bool hasRegistrationError = false;
  SensorReading? liveReading;
  String? systemStatus;
  DateTime? lastUpdated;
  String? lastError;
  ConnectionTestResult? lastTestResult;
  int reconnectAttempts = 0;

  /// True only for the in-memory Demo Mode session. Simulated sessions never
  /// report verified live hardware updates.
  bool isSimulated = false;

  Timer? pollTimer;
  Timer? reconnectTimer;
  Future<bool>? inFlightFetch;

  Esp32DeviceSession({
    required this.device,
    required this.historyStore,
  }) : lastUpdated = device.lastReading?.receivedAt;

  bool get isConnected => status == Esp32ConnectionStatus.connected;
  bool get isFreshnessUnverified =>
      freshness == TelemetryFreshness.unverified;
  bool get hasVerifiedLiveUpdates =>
      !isSimulated &&
      isConnected &&
      !isStale &&
      freshness == TelemetryFreshness.live;
  bool get hasUnverifiedElectricalUnits =>
      liveReading?.hasUnverifiedElectricalUnits ?? false;
  bool get isPolling => pollTimer?.isActive ?? false;
  bool get hasLiveReading => liveReading != null;
  bool get hasConnectionFailure =>
      !isConnected &&
      (status == Esp32ConnectionStatus.error ||
          status == Esp32ConnectionStatus.reconnecting ||
          lastError != null);

  /// Genuine 5-state hardware status:
  /// - [DeviceHealthStatus.registrationError]: ownership validation failed
  /// - [DeviceHealthStatus.online]: fresh, complete core telemetry received
  /// - [DeviceHealthStatus.partial]: fresh telemetry received with missing core channels
  /// - [DeviceHealthStatus.waitingForData]: ownership valid & stream active, no telemetry yet
  /// - [DeviceHealthStatus.offline]: no fresh telemetry within configured timeout
  DeviceHealthStatus get healthStatus {
    if (hasRegistrationError) return DeviceHealthStatus.registrationError;
    if (isConnected && !isStale && liveReading != null) {
      return liveReading!.isPartialTelemetry
          ? DeviceHealthStatus.partial
          : DeviceHealthStatus.online;
    }
    if (isWaitingForData && !isConnected) {
      return DeviceHealthStatus.waitingForData;
    }
    return DeviceHealthStatus.offline;
  }

  String get healthStatusLabel => healthStatus.label;

  /// Latest reading received during the current active connection, or the
  /// last persisted reading recorded for this device ID.
  SensorReading? get lastReceivedReading => liveReading ?? device.lastReading;

  DateTime? get lastSuccessfulConnection => device.lastSuccessfulConnection;

  String get connectionLabel {
    if (isSimulated) return 'Simulated';
    if (isFreshnessUnverified) return 'Freshness Unverified';
    if (isConnected && isStale) return 'Stale';
    switch (status) {
      case Esp32ConnectionStatus.disconnected:
        return 'Disconnected';
      case Esp32ConnectionStatus.connecting:
        return 'Connecting';
      case Esp32ConnectionStatus.connected:
        return 'Connected';
      case Esp32ConnectionStatus.reconnecting:
        return 'Reconnecting';
      case Esp32ConnectionStatus.error:
        return 'Error';
    }
  }

  /// Explicit device state label distinguishing:
  /// - `Connected`
  /// - `Data available — freshness unverified`
  /// - `Stale` (last-seen timestamp older than staleThresholdSeconds)
  /// - `Connection Failed`
  /// - `Offline`
  /// - `Connecting…`
  String get profileStateLabel {
    if (isSimulated) return 'Simulated (Demo)';
    if (isFreshnessUnverified) return 'Data available — freshness unverified';
    if (isConnected && isStale) return 'Stale';
    if (isConnected) return 'Connected';
    if (status == Esp32ConnectionStatus.connecting) return 'Connecting…';
    if (hasConnectionFailure) return 'Connection Failed';
    return 'Offline';
  }

  String get statusLabel {
    if (isSimulated) return 'Simulated (Demo)';
    if (isFreshnessUnverified) return 'Data available — freshness unverified';
    if (isConnected && isStale) return 'Stale (Heartbeat Delay)';
    switch (status) {
      case Esp32ConnectionStatus.disconnected:
        return 'Disconnected';
      case Esp32ConnectionStatus.connecting:
        return 'Connecting…';
      case Esp32ConnectionStatus.connected:
        return 'Connected';
      case Esp32ConnectionStatus.reconnecting:
        return 'Reconnecting…';
      case Esp32ConnectionStatus.error:
        return 'Connection Error';
    }
  }

  void cancelTimers() {
    pollTimer?.cancel();
    pollTimer = null;
    reconnectTimer?.cancel();
    reconnectTimer = null;
  }
}

/// Esp32Provider — Multi-ESP32 Firebase Realtime Database & Local HTTP
/// Telemetry Coordinator (6–20 Solar Monitoring Units: `SOLAR_001`..`SOLAR_020`).
///
/// Architecture:
/// `ESP32-S3 devices → Wi-Fi router with internet → Firebase Realtime Database → Flutter Android & Windows applications`
/// (with local `/api/sensors` HTTP polling preserved as a working fallback).
class Esp32Provider extends ChangeNotifier {
  static const String defaultHost = '10.49.238.173';
  static const int defaultPort = 80;
  static const String defaultEndpointPath = '/api/sensors';
  static const String defaultHotspotSsid = 'Pristine-Helio-AP';
  static const String primaryDefaultDeviceId = 'SOLAR_001';
  static const String legacyPrimaryDeviceId = 'esp32_node_01';
  static const String primaryDefaultDeviceName = 'Solar Unit 01';
  static const String demoDeviceId = 'DEMO_001';
  static const String demoDeviceName = 'Demo Device (simulated)';

  // Multi-device & Firebase storage keys
  static const String _kDevicesJson = 'esp32.devices.v2';
  static const String _kSelectedDeviceId = 'esp32.selectedDeviceId.v2';
  static const String _kFirebaseConfigJson = 'esp32.firebaseConfig.v1';
  static const String _kFirebaseAuthJson = 'esp32.firebaseAuthSession.v1';

  // Legacy single-device storage keys (used for seamless migration)
  static const String _kIp = 'esp32.ipAddress';
  static const String _kPort = 'esp32.port';
  static const String _kPath = 'esp32.endpointPath';
  static const String _kAutoReconnect = 'esp32.autoReconnect';
  static const String _kLastSuccess = 'esp32.lastSuccessfulConnection';
  static const String _legacyPlaceholderIp = '192.168.1.104';

  final Esp32Transport _transport;
  final FirebaseRealtimeService _firebaseService;
  final SensorHistoryStore? _injectedPrimaryHistoryStore;
  final Duration _pollInterval;
  final Duration _baseReconnectDelay;
  final DemoDataProvider _demo;

  DataSourceMode _dataSourceMode = DataSourceMode.realHardware;
  Esp32DeviceSession? _demoSession;
  List<String> _resumePollingIds = const <String>[];
  final Map<String, Esp32DeviceSession> _sessions =
      <String, Esp32DeviceSession>{};
  final List<String> _deviceOrder = <String>[];
  String _selectedDeviceId = primaryDefaultDeviceId;

  FirebaseProjectConfig _firebaseConfig = const FirebaseProjectConfig();
  FirebaseAuthSession? _authSession;
  String? _boundCustomerUid;
  bool _isAuthenticating = false;
  String? _firebaseAuthError;
  String? _ownershipBlockedNotice;
  bool _firebaseQuotaExceeded = false;
  String? _quotaExceededNotice;
  final Map<String, DateTime> _lastHistoryFetchAt = <String, DateTime>{};
  static const Duration _historyFetchCooldown = Duration(minutes: 5);
  StreamSubscription<FirebaseDeviceEvent>? _firebaseStreamSub;
  Timer? _stalenessWatchdogTimer;
  Esp32DeviceSession? _transientEmptySession;
  final Completer<void> _loadCompleter = Completer<void>();

  bool _disposed = false;

  Future<void> get ready => _loadCompleter.future;

  Esp32Provider({
    Esp32Transport? transport,
    FirebaseRealtimeService? firebaseService,
    SensorHistoryStore? historyStore,
    Duration pollInterval = const Duration(seconds: 4),
    Duration baseReconnectDelay = const Duration(seconds: 4),
    DemoDataProvider? demoDataProvider,
  })  : _transport = transport ?? HttpEsp32Transport(),
        _firebaseService = firebaseService ?? HttpFirebaseRealtimeService(),
        _injectedPrimaryHistoryStore = historyStore,
        _pollInterval = pollInterval,
        _baseReconnectDelay = baseReconnectDelay,
        _demo = demoDataProvider ?? DemoDataProvider() {
    final initialDevice = const Esp32Device(
      id: primaryDefaultDeviceId,
      name: primaryDefaultDeviceName,
      hotspotSsid: defaultHotspotSsid,
      ipAddress: defaultHost,
      port: defaultPort,
      endpointPath: defaultEndpointPath,
    );
    _sessions[initialDevice.id] = Esp32DeviceSession(
      device: initialDevice,
      historyStore: _createHistoryStore(initialDevice.id),
    );
    _deviceOrder.add(initialDevice.id);
    _selectedDeviceId = initialDevice.id;

    _firebaseStreamSub =
        _firebaseService.deviceStream.listen(_onFirebaseDeviceEvent);
  }

  /// Normalizes legacy `'esp32_node_01'` references to `'SOLAR_001'` so both
  /// canonical `SOLAR_001`..`SOLAR_020` IDs and legacy references resolve
  /// cleanly.
  String _resolveId(String deviceId) {
    final trimmed = deviceId.trim();
    if (trimmed == legacyPrimaryDeviceId &&
        !_sessions.containsKey(legacyPrimaryDeviceId) &&
        _sessions.containsKey(primaryDefaultDeviceId)) {
      return primaryDefaultDeviceId;
    }
    return trimmed;
  }

  SensorHistoryStore _createHistoryStore(String deviceId) {
    final injected = _injectedPrimaryHistoryStore;
    if ((deviceId == primaryDefaultDeviceId ||
            deviceId == legacyPrimaryDeviceId) &&
        injected != null) {
      return injected;
    }
    return SensorHistoryStore(
      deviceId: deviceId,
      allowLegacyMigration: deviceId == primaryDefaultDeviceId ||
          deviceId == legacyPrimaryDeviceId,
    );
  }

  // ── Firebase Cloud & Authentication Accessors ─────────────────────────────

  FirebaseProjectConfig get firebaseConfig => _firebaseConfig;
  TelemetryConnectionMode get connectionMode => _firebaseConfig.mode;
  bool get isFirebaseConfigured => _firebaseConfig.isConfigured;
  FirebaseAuthSession? get authSession => _authSession;
  bool get isAuthenticated =>
      _authSession != null && !_authSession!.isExpired;
  bool get isAuthenticating => _isAuthenticating;
  String? get firebaseAuthError => _firebaseAuthError;
  String? get ownershipBlockedNotice => _ownershipBlockedNotice;
  bool get isFirebaseQuotaExceeded => _firebaseQuotaExceeded;
  String? get quotaExceededNotice => _quotaExceededNotice;
  bool get isFirebaseStreaming =>
      _firebaseService.isDeviceNodeStreaming ||
      _firebaseService.isStreaming ||
      _firebaseService.isSolarMonitoringStreaming;
  bool get isDeviceNodeStreaming => _firebaseService.isDeviceNodeStreaming;
  bool get isSolarMonitoringStreaming =>
      _firebaseService.isSolarMonitoringStreaming;

  /// Genuine 5-state health status for the currently selected device, surfacing
  /// [DeviceHealthStatus.registrationError] whenever ownership validation blocks
  /// access to the configured device.
  DeviceHealthStatus get selectedHealthStatus {
    if (_ownershipBlockedNotice != null && _ownershipBlockedNotice!.isNotEmpty) {
      return DeviceHealthStatus.registrationError;
    }
    return selectedSession.healthStatus;
  }

  // ── Multi-Device Accessors (`SOLAR_001`, `SOLAR_002`, `SOLAR_003`, …) ─────

  /// Ordered list of all registered ESP32 devices (supports 6–20+ units).
  /// In Demo Mode only the simulated device is listed.
  List<Esp32Device> get devices => isDemoMode
      ? <Esp32Device>[_demoSession!.device]
      : _deviceOrder
      .map((id) => _sessions[id]?.device)
      .whereType<Esp32Device>()
      .toList(growable: false);

  /// Ordered list of all device sessions.
  List<Esp32DeviceSession> get deviceSessions => isDemoMode
      ? <Esp32DeviceSession>[_demoSession!]
      : _deviceOrder
      .map((id) => _sessions[id])
      .whereType<Esp32DeviceSession>()
      .toList(growable: false);

  /// Number of currently online ESP32 units.
  int get connectedDeviceCount =>
      isDemoMode ? 0 : _sessions.values.where((s) => s.isConnected).length;

  int get onlineDeviceCount => connectedDeviceCount;
  int get offlineDeviceCount =>
      (_sessions.length - connectedDeviceCount).clamp(0, _sessions.length);
  String? get boundCustomerUid => _boundCustomerUid;

  /// Number of connected units whose last-seen timestamp is stale.
  int get staleDeviceCount =>
      _sessions.values.where((s) => s.isConnected && s.isStale).length;

  /// Number of units currently in a failed connection state.
  int get failedDeviceCount =>
      _sessions.values.where((s) => s.hasConnectionFailure).length;

  /// Returns the runtime session for [deviceId], if present and owned by the
  /// bound customer (when an authenticated customer session is active).
  Esp32DeviceSession? sessionFor(String deviceId) {
    final s = _sessions[_resolveId(deviceId)];
    if (s == null) return null;
    if (_boundCustomerUid != null && s.device.ownerUid != _boundCustomerUid) {
      return null;
    }
    return s;
  }

  /// Currently selected device ID for the main dashboard and detail screens.
  String get selectedDeviceId =>
      isDemoMode ? demoDeviceId : _selectedDeviceId;

  // ── Data source (Real hardware vs. Demo) ──────────────────────────────────

  DataSourceMode get dataSourceMode => _dataSourceMode;
  bool get isDemoMode =>
      _dataSourceMode == DataSourceMode.demo && _demoSession != null;

  /// Switches between real hardware readings and clearly-labelled simulated
  /// readings. Demo Mode stops every Firebase stream and local poller, keeps
  /// the real sessions untouched, and never writes anything to Firebase. The
  /// choice is intentionally **not persisted**: the app always starts in real
  /// hardware mode.
  Future<void> setDataSourceMode(DataSourceMode mode) async {
    if (_disposed || mode == _dataSourceMode) return;
    if (mode.isDemo) {
      await _enterDemoMode();
    } else {
      _exitDemoMode();
    }
  }

  Future<void> _enterDemoMode() async {
    await stopFirebaseLiveStream();
    _resumePollingIds = _sessions.entries
        .where((e) => e.value.isPolling)
        .map((e) => e.key)
        .toList(growable: false);
    for (final s in _sessions.values) {
      s.cancelTimers();
    }

    final store =
        SensorHistoryStore(deviceId: demoDeviceId, persistent: false);
    store.seedInMemory(_demo.buildHistory());
    final session = Esp32DeviceSession(
      device: Esp32Device(
        id: demoDeviceId,
        name: demoDeviceName,
        ownerUid: _boundCustomerUid,
        ipAddress: 'simulated',
        arrayZone: 'Simulated array',
      ),
      historyStore: store,
    )..isSimulated = true;
    _demoSession = session;
    _dataSourceMode = DataSourceMode.demo;
    _demo.start(_onDemoReading);
    _notify();
  }

  void _exitDemoMode() {
    _demo.stop();
    _demoSession = null;
    _dataSourceMode = DataSourceMode.realHardware;
    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        _firebaseConfig.hasDatabaseUrl) {
      unawaited(startFirebaseLiveStream());
    }
    for (final id in _resumePollingIds) {
      if (_sessions.containsKey(id)) _startPollingFor(id);
    }
    _resumePollingIds = const <String>[];
    _notify();
  }

  void _onDemoReading(SensorReading reading) {
    final session = _demoSession;
    if (_disposed || session == null || !_dataSourceMode.isDemo) return;
    session
      ..liveReading = reading
      ..lastUpdated = reading.receivedAt
      ..lastError = null
      ..isStale = false
      ..freshness = TelemetryFreshness.live
      ..status = Esp32ConnectionStatus.connected;
    unawaited(session.historyStore.append(reading));
    _notify();
  }

  /// Currently selected [Esp32DeviceSession].
  Esp32DeviceSession get selectedSession {
    final demo = _demoSession;
    if (_dataSourceMode == DataSourceMode.demo && demo != null) return demo;
    final existing = _sessions[_selectedDeviceId];
    if (existing != null) return existing;
    if (_deviceOrder.isNotEmpty) {
      _selectedDeviceId = _deviceOrder.first;
      return _sessions[_selectedDeviceId]!;
    }
    if (_boundCustomerUid != null) {
      return _transientEmptySession ??= Esp32DeviceSession(
        device: Esp32Device(
          id: 'UNASSIGNED',
          name: 'No Paired Device',
          ownerUid: _boundCustomerUid,
          ipAddress: defaultHost,
          port: defaultPort,
          endpointPath: defaultEndpointPath,
        ),
        historyStore: SensorHistoryStore(deviceId: 'UNASSIGNED'),
      );
    }
    final fallback = const Esp32Device(
      id: primaryDefaultDeviceId,
      name: primaryDefaultDeviceName,
      hotspotSsid: defaultHotspotSsid,
      ipAddress: defaultHost,
      port: defaultPort,
      endpointPath: defaultEndpointPath,
    );
    final session = Esp32DeviceSession(
      device: fallback,
      historyStore: _createHistoryStore(fallback.id),
    );
    _sessions[fallback.id] = session;
    _deviceOrder.add(fallback.id);
    _selectedDeviceId = fallback.id;
    return session;
  }

  /// Currently selected [Esp32Device].
  Esp32Device get selectedDevice => selectedSession.device;

  // ── Selected-Device Delegated Accessors ───────────────────────────────────

  Esp32Config get config => selectedDevice.config;
  Esp32ConnectionStatus get status => selectedSession.status;
  bool get autoReconnect => selectedDevice.autoReconnect;
  bool get isRefreshing => selectedSession.isRefreshing;
  bool get isTestingConnection => selectedSession.isTestingConnection;
  SensorReading? get liveReading => selectedSession.liveReading;
  SensorReading? get currentReading => selectedSession.liveReading;
  DateTime? get lastUpdated => selectedSession.lastUpdated;
  DateTime? get lastSuccessfulConnection =>
      selectedSession.lastSuccessfulConnection;
  String? get lastError => selectedSession.lastError;
  ConnectionTestResult? get lastTestResult => selectedSession.lastTestResult;
  bool get isPolling =>
      selectedSession.isPolling ||
      (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
          selectedSession.isConnected);
  bool get isConnected => selectedSession.isConnected;
  bool get hasLiveReading => selectedSession.hasLiveReading;
  String? get systemStatus =>
      selectedSession.systemStatus ?? selectedSession.liveReading?.systemStatus;
  String get connectionLabel => selectedSession.connectionLabel;
  String get profileStateLabel => selectedSession.profileStateLabel;
  String get statusLabel => selectedSession.statusLabel;

  /// Isolated historical sensor readings for the currently selected device.
  List<SensorReading> get history => selectedSession.historyStore.records;

  /// Isolated historical sensor readings for a specific [deviceId].
  List<SensorReading> historyForDevice(String deviceId) =>
      sessionFor(deviceId)?.historyStore.records ?? const <SensorReading>[];

  /// Builds 7-day daily reading buckets for the currently selected device.
  List<DailyReadings> lastSevenDays({DateTime? today}) =>
      selectedSession.historyStore.buildDailyReadings(days: 7, today: today);

  /// Builds 30-day daily reading buckets for the currently selected device.
  List<DailyReadings> lastThirtyDays({DateTime? today}) =>
      selectedSession.historyStore.buildDailyReadings(days: 30, today: today);

  /// Returns stored readings recorded on [day] for the currently selected device.
  List<SensorReading> readingsForDate(DateTime day) =>
      selectedSession.historyStore.readingsForDate(day);

  void _log(String message) {
    if (kDebugMode) {
      debugPrint('[Esp32Provider] $message');
    }
  }

  // ── Persistence & Migration ───────────────────────────────────────────────

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawDevices = prefs.getStringList(_kDevicesJson);
      final savedSelectedId = prefs.getString(_kSelectedDeviceId);
      final rawFirebaseJson = prefs.getString(_kFirebaseConfigJson);
      final rawAuthJson = prefs.getString(_kFirebaseAuthJson);

      if (rawFirebaseJson != null && rawFirebaseJson.isNotEmpty) {
        try {
          final decodedFb = jsonDecode(rawFirebaseJson);
          if (decodedFb is Map<String, dynamic>) {
            _firebaseConfig = FirebaseProjectConfig.fromJson(decodedFb);
          }
        } catch (_) {}
      }

      if (rawAuthJson != null && rawAuthJson.isNotEmpty) {
        try {
          final decodedAuth = jsonDecode(rawAuthJson);
          if (decodedAuth is Map<String, dynamic>) {
            final session = FirebaseAuthSession.fromJson(decodedAuth);
            if (!session.isExpired) {
              _authSession = session;
            }
          }
        } catch (_) {}
      }

      final loadedDevices = <Esp32Device>[];
      if (rawDevices != null && rawDevices.isNotEmpty) {
        for (final item in rawDevices) {
          try {
            final decoded = jsonDecode(item);
            if (decoded is Map<String, dynamic>) {
              var dev = Esp32Device.fromJson(decoded);
              if (dev.id == legacyPrimaryDeviceId) {
                dev = dev.copyWith(id: primaryDefaultDeviceId);
              }
              loadedDevices.add(dev);
            }
          } catch (_) {}
        }
      }

      if (loadedDevices.isEmpty) {
        final savedIp = prefs.getString(_kIp)?.trim();
        final savedPort = prefs.getInt(_kPort);
        final savedPath = prefs.getString(_kPath);
        final savedAuto = prefs.getBool(_kAutoReconnect);
        final savedLastSuccess = prefs.getString(_kLastSuccess);

        final resolvedIp = (savedIp != null &&
                savedIp != _legacyPlaceholderIp &&
                Esp32Config.isValidHost(savedIp))
            ? savedIp
            : defaultHost;
        final resolvedPort =
            (savedPort != null && savedPort >= 1 && savedPort <= 65535)
                ? savedPort
                : defaultPort;
        final resolvedPath =
            (savedPath != null && savedPath.trim().isNotEmpty)
                ? (savedPath.trim().startsWith('/')
                    ? savedPath.trim()
                    : '/${savedPath.trim()}')
                : defaultEndpointPath;

        loadedDevices.add(
          Esp32Device(
            id: primaryDefaultDeviceId,
            name: primaryDefaultDeviceName,
            hotspotSsid: defaultHotspotSsid,
            ipAddress: resolvedIp,
            port: resolvedPort,
            endpointPath: resolvedPath,
            autoReconnect: savedAuto ?? true,
            lastSuccessfulConnection: savedLastSuccess != null
                ? DateTime.tryParse(savedLastSuccess)
                : null,
          ),
        );
      }

      for (final s in _sessions.values) {
        s.cancelTimers();
      }
      _sessions.clear();
      _deviceOrder.clear();

      for (final dev in loadedDevices) {
        final store = _createHistoryStore(dev.id);
        await store.load();
        final latestFromHistory =
            store.records.isNotEmpty ? store.records.last : null;
        final hydratedDevice = (dev.lastReading == null &&
                latestFromHistory != null)
            ? dev.copyWith(lastReading: latestFromHistory)
            : dev;

        _sessions[dev.id] = Esp32DeviceSession(
          device: hydratedDevice,
          historyStore: store,
        );
        _deviceOrder.add(dev.id);
      }

      final normalizedSavedSel = savedSelectedId == legacyPrimaryDeviceId
          ? primaryDefaultDeviceId
          : savedSelectedId;
      if (normalizedSavedSel != null &&
          _sessions.containsKey(normalizedSavedSel)) {
        _selectedDeviceId = normalizedSavedSel;
      } else {
        _selectedDeviceId = _deviceOrder.first;
      }

      if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
          _firebaseConfig.hasDatabaseUrl) {
        unawaited(startFirebaseLiveStream());
      }
    } catch (e) {
      _log('Could not load multi-device preferences: $e');
    }
    if (!_loadCompleter.isCompleted) {
      _loadCompleter.complete();
    }
    _notify();
  }

  Future<void> _persistDevices() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = _deviceOrder
          .map((id) => _sessions[id]?.device)
          .whereType<Esp32Device>()
          .map((d) => jsonEncode(d.toJson()))
          .toList();
      await prefs.setStringList(_kDevicesJson, encoded);
      await prefs.setString(_kSelectedDeviceId, _selectedDeviceId);

      final sel = selectedDevice;
      await prefs.setString(_kIp, sel.ipAddress);
      await prefs.setInt(_kPort, sel.port);
      await prefs.setString(_kPath, sel.normalizedEndpointPath);
      await prefs.setBool(_kAutoReconnect, sel.autoReconnect);
      if (sel.lastSuccessfulConnection != null) {
        await prefs.setString(
          _kLastSuccess,
          sel.lastSuccessfulConnection!.toIso8601String(),
        );
      }
    } catch (e) {
      _log('Could not persist devices: $e');
    }
  }

  Future<void> _persistFirebaseConfig() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kFirebaseConfigJson,
        jsonEncode(_firebaseConfig.toJson()),
      );
      if (_authSession != null) {
        await prefs.setString(
          _kFirebaseAuthJson,
          jsonEncode(_authSession!.toJson()),
        );
      } else {
        await prefs.remove(_kFirebaseAuthJson);
      }
    } catch (e) {
      _log('Could not persist Firebase config: $e');
    }
  }

  // ── Firebase Configuration, Authentication & Live Stream ──────────────────

  Future<void> updateFirebaseConfig(
    FirebaseProjectConfig newConfig, {
    bool autoStartStream = false,
  }) async {
    final modeChanged = newConfig.mode != _firebaseConfig.mode;
    _firebaseConfig = newConfig;
    _firebaseAuthError = null;
    _notify();
    await _persistFirebaseConfig();

    if (modeChanged &&
        newConfig.mode == TelemetryConnectionMode.localHttpFallback) {
      await _firebaseService.stopRealtimeStream();
      await _firebaseService.stopSolarMonitoringStream();
      _stalenessWatchdogTimer?.cancel();
      _stalenessWatchdogTimer = null;
    } else if (autoStartStream &&
        newConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        newConfig.hasDatabaseUrl) {
      unawaited(startFirebaseLiveStream());
    }
  }

  Future<bool> signInToFirebase({
    required String email,
    required String password,
  }) async {
    _isAuthenticating = true;
    _firebaseAuthError = null;
    _notify();
    try {
      final session = await _firebaseService.signInWithEmailPassword(
        config: _firebaseConfig,
        email: email,
        password: password,
      );
      if (_disposed) return false;
      _authSession = session;
      if (_firebaseConfig.hasDatabaseUrl &&
          _firebaseConfig.mode != TelemetryConnectionMode.firebaseRealtimeDb) {
        _firebaseConfig = _firebaseConfig.copyWith(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
        );
      }
      await _persistFirebaseConfig();
      if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb) {
        await startFirebaseLiveStream();
      }
      return true;
    } on FirebaseServiceException catch (e) {
      _firebaseAuthError = e.message;
      return false;
    } catch (e) {
      _firebaseAuthError = 'Authentication failed: $e';
      return false;
    } finally {
      if (!_disposed) {
        _isAuthenticating = false;
        _notify();
      }
    }
  }

  Future<bool> signUpForFirebase({
    required String email,
    required String password,
  }) async {
    _isAuthenticating = true;
    _firebaseAuthError = null;
    _notify();
    try {
      final session = await _firebaseService.signUpWithEmailPassword(
        config: _firebaseConfig,
        email: email,
        password: password,
      );
      if (_disposed) return false;
      _authSession = session;
      if (_firebaseConfig.hasDatabaseUrl &&
          _firebaseConfig.mode != TelemetryConnectionMode.firebaseRealtimeDb) {
        _firebaseConfig = _firebaseConfig.copyWith(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
        );
      }
      await _persistFirebaseConfig();
      if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb) {
        await startFirebaseLiveStream();
      }
      return true;
    } on FirebaseServiceException catch (e) {
      _firebaseAuthError = e.message;
      return false;
    } catch (e) {
      _firebaseAuthError = 'Registration failed: $e';
      return false;
    } finally {
      if (!_disposed) {
        _isAuthenticating = false;
        _notify();
      }
    }
  }

  Future<void> signOutFromFirebase() async {
    await clearInMemorySessionOnLogout();
    await _persistFirebaseConfig();
  }

  /// Binds this provider strictly to an authenticated customer's [session.uid]
  /// and loads ONLY [ownedDevices] where `device.ownerUid == session.uid`.
  Future<void> bindAuthenticatedCustomer({
    required FirebaseAuthSession session,
    required List<Esp32Device> ownedDevices,
  }) async {
    if (_disposed) return;
    await stopFirebaseLiveStream();
    for (final s in _sessions.values) {
      s.cancelTimers();
      s.liveReading = null;
      s.systemStatus = null;
      s.lastError = null;
      s.status = Esp32ConnectionStatus.disconnected;
    }
    _sessions.clear();
    _deviceOrder.clear();
    _transientEmptySession = null;

    _boundCustomerUid = session.uid;
    _authSession = session;
    _ownershipBlockedNotice = null;

    final strictlyOwned = ownedDevices
        .where((d) => d.ownerUid == session.uid)
        .toList(growable: false);

    for (final dev in strictlyOwned) {
      final store = _createHistoryStore(dev.id);
      await store.load();
      final latestFromHistory =
          store.records.isNotEmpty ? store.records.last : null;
      final hydrated = (dev.lastReading == null && latestFromHistory != null)
          ? dev.copyWith(lastReading: latestFromHistory)
          : dev;
      _sessions[dev.id] = Esp32DeviceSession(
        device: hydrated,
        historyStore: store,
      )..isWaitingForData =
          _firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
              _firebaseConfig.hasDatabaseUrl;
      _deviceOrder.add(dev.id);
    }

    _selectedDeviceId =
        _deviceOrder.isNotEmpty ? _deviceOrder.first : 'UNASSIGNED';

    final solarDeviceId = _firebaseConfig.solarMonitoringDeviceId.trim().isNotEmpty
        ? _firebaseConfig.solarMonitoringDeviceId.trim()
        : primaryDefaultDeviceId;
    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        _firebaseConfig.hasDatabaseUrl &&
        _firebaseConfig.hasSolarMonitoringPath &&
        !_sessions.containsKey(solarDeviceId)) {
      _ownershipBlockedNotice =
          'Device $solarDeviceId is not registered to the signed-in customer account '
          '(${session.uid}). Checked /user_devices/${session.uid}, '
          '/devices/$solarDeviceId/ownerUid, and /devices/$solarDeviceId/user_devices. '
          'Ownership validation blocked live telemetry.';
    }
    _notify();

    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        _firebaseConfig.hasDatabaseUrl &&
        strictlyOwned.isNotEmpty) {
      unawaited(startFirebaseLiveStream());
    }
  }

  /// Registers a device returned by the trusted backend pairing flow.
  /// Rejects any device whose [device.ownerUid] does not match [_boundCustomerUid]
  /// or whose normalized [device.hardwareMac] conflicts with another registered device.
  Future<void> registerPairedDevice(Esp32Device device) async {
    if (_boundCustomerUid != null && device.ownerUid != _boundCustomerUid) {
      throw const CustomerAuthException(
        'OWNERSHIP_MISMATCH',
        'Cannot register a device that does not belong to the signed-in customer.',
      );
    }
    final normalizedMac = Esp32Device.normalizeMacAddress(device.hardwareMac);
    if (normalizedMac != null) {
      for (final existing in _sessions.values) {
        if (existing.device.id == device.id) continue;
        final existingMac =
            Esp32Device.normalizeMacAddress(existing.device.hardwareMac);
        if (existingMac == normalizedMac) {
          throw CustomerAuthException(
            'DUPLICATE_HARDWARE_MAC',
            'MAC address $normalizedMac is already registered to device ${existing.device.id}.',
          );
        }
      }
    }
    final sanitizedDevice = device.copyWith(
      hardwareMac: normalizedMac,
      factoryMac: Esp32Device.normalizeMacAddress(device.factoryMac),
      stationMacVerified: device.stationMacVerified && normalizedMac != null,
    );
    final store = _createHistoryStore(sanitizedDevice.id);
    await store.load();
    _sessions[sanitizedDevice.id] = Esp32DeviceSession(
      device: sanitizedDevice,
      historyStore: store,
    );
    if (!_deviceOrder.contains(sanitizedDevice.id)) {
      _deviceOrder.add(sanitizedDevice.id);
    }
    _selectedDeviceId = sanitizedDevice.id;
    _notify();
  }

  /// Non-destructively merges BigQuery historical samples for [deviceId] into
  /// its isolated [SensorHistoryStore] without discarding local history.
  Future<int> mergeDeviceCloudHistory({
    required String deviceId,
    required List<SensorReading> readings,
  }) async {
    final session = _sessions[_resolveId(deviceId)];
    if (session == null || readings.isEmpty) return 0;
    final added = await session.historyStore.mergeCloudReadings(readings);
    if (added > 0) {
      if (session.device.lastReading == null &&
          session.historyStore.records.isNotEmpty) {
        session.device = session.device.copyWith(
          lastReading: session.historyStore.records.last,
        );
      }
      _notify();
    }
    return added;
  }

  /// Pulls recent BigQuery telemetry history for [deviceId] from the Cloud Run
  /// API using the signed-in customer's Firebase ID token.
  Future<int> syncCloudHistoryFromBackend({
    required String deviceId,
    required CustomerAuthService authService,
    int limit = 200,
  }) async {
    final auth = _authSession;
    if (auth == null ||
        auth.isExpired ||
        !_firebaseConfig.useCloudRunApi ||
        !_firebaseConfig.hasBackendFunctionsUrl) {
      return 0;
    }
    try {
      final readings = await authService.fetchCloudDeviceHistory(
        config: _firebaseConfig,
        session: auth,
        deviceId: _resolveId(deviceId),
        limit: limit,
      );
      return await mergeDeviceCloudHistory(
        deviceId: deviceId,
        readings: readings,
      );
    } catch (_) {
      return 0;
    }
  }

  /// Clears all in-memory customer, device selection, polling timers, Firebase
  /// listeners, and live sensor readings on logout while preserving persistent
  /// device records and [SensorHistoryStore] data in [SharedPreferences].
  Future<void> clearInMemorySessionOnLogout() async {
    if (_dataSourceMode.isDemo) {
      _demo.stop();
      _demoSession = null;
      _dataSourceMode = DataSourceMode.realHardware;
      _resumePollingIds = const <String>[];
    }
    await stopFirebaseLiveStream();
    for (final s in _sessions.values) {
      s.cancelTimers();
      s.liveReading = null;
      s.systemStatus = null;
      s.lastError = null;
      s.lastTestResult = null;
      s.isRefreshing = false;
      s.isTestingConnection = false;
      s.isStale = false;
      s.freshness = TelemetryFreshness.none;
      s.status = Esp32ConnectionStatus.disconnected;
    }
    _sessions.clear();
    _deviceOrder.clear();
    _transientEmptySession = null;
    _boundCustomerUid = null;
    _authSession = null;
    _firebaseAuthError = null;
    _ownershipBlockedNotice = null;
    _firebaseQuotaExceeded = false;
    _quotaExceededNotice = null;
    _lastHistoryFetchAt.clear();
    _selectedDeviceId = 'UNASSIGNED';
    _notify();
  }

  /// Starts live Firebase Realtime Database streams:
  /// 1. Primary actual database node: `/devices/{deviceId}` (covering
  ///    `metadata`, `latest`, `sensorData`, `telemetry`, `status`, `user_devices`).
  /// 2. Legacy compatibility fallbacks: `SolarMonitoring/` and
  ///    `/solar_system/live_data` when configured.
  ///
  /// Strictly enforces customer ownership validation and never marks a device
  /// `ONLINE` merely because authentication succeeded.
  Future<void> startFirebaseLiveStream() async {
    if (_dataSourceMode.isDemo) return;
    if (!_firebaseConfig.hasDatabaseUrl) return;
    final token = isAuthenticated ? _authSession!.idToken : null;
    final session = selectedSession;

    final targetDeviceId =
        _firebaseConfig.solarMonitoringDeviceId.trim().isNotEmpty
            ? _firebaseConfig.solarMonitoringDeviceId.trim()
            : primaryDefaultDeviceId;
    final targetSession = _sessions[targetDeviceId];
    final ownershipBlocked = _boundCustomerUid != null &&
        (targetSession == null ||
            targetSession.device.ownerUid != _boundCustomerUid);

    if (ownershipBlocked) {
      final uidLabel = _boundCustomerUid!;
      _ownershipBlockedNotice =
          'Device $targetDeviceId is not registered to the signed-in customer account '
          '($uidLabel). Checked /user_devices/$uidLabel, '
          '/devices/$targetDeviceId/ownerUid, and /devices/$targetDeviceId/user_devices. '
          'Ownership validation blocked live telemetry.';
      if (targetSession != null) {
        targetSession.hasRegistrationError = true;
        targetSession.isWaitingForData = false;
      }
      _notify();
      return;
    }

    _ownershipBlockedNotice = null;
    _firebaseQuotaExceeded = false;
    _quotaExceededNotice = null;
    if (targetSession != null) {
      targetSession.hasRegistrationError = false;
    }

    // 1. Primary real-time SSE stream on `/devices/{deviceId}.json`
    var deviceNodeStreamActive = false;
    String? deviceNodeError;
    try {
      await _firebaseService.startDeviceNodeStream(
        config: _firebaseConfig,
        deviceId: targetDeviceId,
        idToken: token,
      );
      deviceNodeStreamActive = _firebaseService.isDeviceNodeStreaming;
      if (deviceNodeStreamActive) {
        final target = targetSession ?? session;
        if (!target.isConnected && target.liveReading == null) {
          target.isWaitingForData = true;
        }
        // Spark bandwidth optimization: rate-limit history downloads to once
        // every 5 minutes and cap to defaultHistoryQueryLimit (60 records).
        final lastHist = _lastHistoryFetchAt[targetDeviceId];
        final shouldFetchHistory = token != null &&
            token.isNotEmpty &&
            (lastHist == null ||
                DateTime.now().difference(lastHist) >= _historyFetchCooldown);
        if (shouldFetchHistory) {
          _lastHistoryFetchAt[targetDeviceId] = DateTime.now();
          unawaited(
            _firebaseService
                .fetchDeviceHistory(
                  config: _firebaseConfig,
                  idToken: token,
                  deviceId: targetDeviceId,
                  limitToLast: FirebaseProjectConfig.defaultHistoryQueryLimit,
                )
                .then((rows) async {
                  if (!_disposed && rows.isNotEmpty) {
                    await mergeDeviceCloudHistory(
                      deviceId: targetDeviceId,
                      readings: rows,
                    );
                  }
                })
                .catchError((Object err) {
                  if (!_disposed &&
                      err is FirebaseServiceException &&
                      err.isQuotaExceeded) {
                    _firebaseQuotaExceeded = true;
                    _quotaExceededNotice = err.message;
                    _notify();
                  }
                }),
          );
        }
      }
    } on FirebaseServiceException catch (e) {
      deviceNodeError = e.message;
      if (e.isQuotaExceeded) {
        _firebaseQuotaExceeded = true;
        _quotaExceededNotice = e.message;
        final target = targetSession ?? session;
        target.lastError = e.message;
        target.freshness = TelemetryFreshness.error;
        target.isWaitingForData = false;
        if (!target.isConnected) {
          target.status = Esp32ConnectionStatus.error;
        }
        _notify();
        return;
      }
    } catch (e) {
      deviceNodeError = 'Firebase /devices/$targetDeviceId stream error: $e';
    }

    // Spark connection optimization: when the primary `/devices/{deviceId}` SSE
    // stream is active, skip redundant legacy `/SolarMonitoring` and
    // `/solar_system/live_data` listeners to minimize concurrent connections
    // and download bandwidth.
    var solarStreamActive = false;
    String? solarStreamError;
    String? legacyStreamError;
    if (!deviceNodeStreamActive) {
      // 2. Legacy `SolarMonitoring/` stream compatibility
      if (_firebaseConfig.hasSolarMonitoringPath) {
        try {
          await _firebaseService.startSolarMonitoringStream(
            config: _firebaseConfig,
            idToken: token,
          );
          solarStreamActive = true;
        } on FirebaseServiceException catch (e) {
          solarStreamError = e.message;
          if (e.isQuotaExceeded) {
            _firebaseQuotaExceeded = true;
            _quotaExceededNotice = e.message;
          }
          final target = targetSession ?? session;
          target.lastError = e.message;
          target.freshness = TelemetryFreshness.error;
          target.isWaitingForData = false;
          if (!target.isConnected) {
            target.status = Esp32ConnectionStatus.error;
          }
        } catch (e) {
          solarStreamError = 'Firebase SolarMonitoring stream error: $e';
          final target = targetSession ?? session;
          target.lastError = solarStreamError;
          target.freshness = TelemetryFreshness.error;
          target.isWaitingForData = false;
          if (!target.isConnected) {
            target.status = Esp32ConnectionStatus.error;
          }
        }
      }

      // 3. Legacy `/solar_system/live_data` fallback compatibility
      if (!_firebaseQuotaExceeded) {
        try {
          await _firebaseService.fetchAllDevices(
            config: _firebaseConfig,
            idToken: token,
          );
          await _firebaseService.startRealtimeStream(
            config: _firebaseConfig,
            idToken: token,
          );
        } on FirebaseServiceException catch (e) {
          legacyStreamError = e.message;
          if (e.isQuotaExceeded) {
            _firebaseQuotaExceeded = true;
            _quotaExceededNotice = e.message;
          }
        } catch (e) {
          legacyStreamError = 'Firebase Realtime Database connection error: $e';
        }
      }
    }

    if (deviceNodeStreamActive || solarStreamActive) {
      session.lastError = null;
      _startStalenessWatchdog();
    } else if (solarStreamError != null) {
      // Surface the SolarMonitoring permission/network error when /devices stream is inactive.
    } else if (deviceNodeError != null) {
      final target = targetSession ?? session;
      target.lastError = deviceNodeError;
      target.freshness = TelemetryFreshness.error;
      target.isWaitingForData = false;
      if (!target.isConnected) {
        target.status = Esp32ConnectionStatus.error;
      }
    } else if (legacyStreamError != null) {
      session.lastError = legacyStreamError;
      if (!session.isConnected) {
        session.status = Esp32ConnectionStatus.error;
      }
    } else {
      _startStalenessWatchdog();
    }
    _notify();
  }

  Future<void> stopFirebaseLiveStream() async {
    await _firebaseService.stopDeviceNodeStream();
    await _firebaseService.stopRealtimeStream();
    await _firebaseService.stopSolarMonitoringStream();
    for (final s in _sessions.values) {
      s.isWaitingForData = false;
    }
    _stalenessWatchdogTimer?.cancel();
    _stalenessWatchdogTimer = null;
    _notify();
  }

  /// Pushes all locally registered ESP32 devices (`SOLAR_001`, `SOLAR_002`, …)
  /// to `/devices/{deviceId}/metadata` in Firebase Realtime Database.
  Future<int> syncDevicesToFirebase() async {
    if (_dataSourceMode.isDemo) {
      throw const FirebaseServiceException(
        'demo-mode',
        'Demo Mode never writes to Firebase. Switch to Real hardware first.',
      );
    }
    if (!_firebaseConfig.isConfigured || !isAuthenticated) {
      throw const FirebaseServiceException(
        'unauthenticated',
        'Configure Firebase and sign in before syncing devices to the cloud.',
      );
    }
    final token = _authSession!.idToken;
    final list = devices;
    for (final dev in list) {
      await _firebaseService.upsertDeviceMetadata(
        config: _firebaseConfig,
        idToken: token,
        device: dev,
      );
    }
    return list.length;
  }

  /// Ingests a [FirebaseDeviceEvent] or a Firebase Realtime Database JSON tree
  /// update (`path`, `data`), routing telemetry strictly to that unique
  /// `deviceId` (`SOLAR_001`, `SOLAR_002`, `SOLAR_003`, …) and its isolated
  /// [SensorHistoryStore].
  Future<void> ingestFirebaseEvent(FirebaseDeviceEvent event) async {
    await _onFirebaseDeviceEvent(event);
  }

  Future<void> ingestFirebaseTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
  }) async {
    final events = _firebaseService.parseDevicesTree(
      path,
      data,
      receivedAt: receivedAt,
    );
    for (final ev in events) {
      await _onFirebaseDeviceEvent(ev);
    }
  }

  /// Directly ingests a Firebase `/solar_system/live_data` snapshot or child
  /// field update (`voltage_v`, `current_a`, `power_w`, `status`).
  Future<void> ingestFirebaseLiveData(
    dynamic data, {
    String path = FirebaseProjectConfig.defaultLiveDataPath,
    DateTime? receivedAt,
  }) async {
    await ingestFirebaseTree(path, data, receivedAt: receivedAt);
  }

  /// Directly ingests a `/devices/{deviceId}` RTDB snapshot or partial field
  /// update through [FirebaseRealtimeService.parseDeviceNodeTree].
  Future<void> ingestDeviceNodeUpdate(
    String deviceId,
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) async {
    final events = _firebaseService.parseDeviceNodeTree(
      deviceId,
      path,
      data,
      receivedAt: receivedAt,
      isPatch: isPatch,
      isInitial: isInitial,
    );
    for (final ev in events) {
      await _onFirebaseDeviceEvent(ev);
    }
  }

  /// Directly ingests a `SolarMonitoring/` RTDB snapshot or partial field
  /// update through [FirebaseRealtimeService.parseSolarMonitoringTree].
  Future<void> ingestSolarMonitoringUpdate(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) async {
    final events = _firebaseService.parseSolarMonitoringTree(
      path,
      data,
      receivedAt: receivedAt,
      isPatch: isPatch,
      isInitial: isInitial,
    );
    for (final ev in events) {
      await _onFirebaseDeviceEvent(ev);
    }
  }

  Future<void> _onFirebaseDeviceEvent(FirebaseDeviceEvent event) async {
    if (_disposed) return;
    final id = event.deviceId.trim();
    if (id.isEmpty) return;

    var session = _sessions[id];
    if (session != null &&
        _boundCustomerUid != null &&
        session.device.ownerUid != _boundCustomerUid) {
      if (event.isSolarMonitoringSnapshot || event.isDeviceNodeSnapshot) {
        session.hasRegistrationError = true;
        _ownershipBlockedNotice =
            'Device $id is not owned by the signed-in customer account. Ownership check blocked live telemetry.';
        _notify();
      }
      return;
    }
    if (session == null) {
      // Defense in depth: when bound to a customer UID, ignore events for
      // devices not registered and owned by this customer.
      if (_boundCustomerUid != null) {
        if (event.isSolarMonitoringSnapshot || event.isDeviceNodeSnapshot) {
          _ownershipBlockedNotice =
              'Device $id is not registered to the signed-in customer account. Ownership validation prevented assigning live telemetry.';
          _notify();
        }
        return;
      }
      final newDev = Esp32Device(
        id: id,
        name: (event.displayName != null && event.displayName!.isNotEmpty)
            ? event.displayName!
            : id,
        deviceModel: (event.deviceModel != null && event.deviceModel!.isNotEmpty)
            ? event.deviceModel!
            : Esp32Device.defaultDeviceModel,
        arrayZone: (event.arrayZone != null && event.arrayZone!.isNotEmpty)
            ? event.arrayZone!
            : Esp32Device.defaultArrayZone,
        ipAddress: (event.localIp != null && event.localIp!.isNotEmpty)
            ? event.localIp!
            : defaultHost,
        hardwareMac: Esp32Device.normalizeMacAddress(event.hardwareMac),
        factoryMac: Esp32Device.normalizeMacAddress(event.factoryMac),
        chipModel: event.chipModel,
        chipRevision: event.chipRevision,
        stationMacVerified: event.stationMacVerified == true &&
            Esp32Device.isValidMacAddress(event.hardwareMac),
        firmwareVersion: event.firmwareVersion,
        rssiDbm: event.rssiDbm,
      );
      final store = _createHistoryStore(id);
      await store.load();
      session = Esp32DeviceSession(device: newDev, historyStore: store);
      _sessions[id] = session;
      _deviceOrder.add(id);
    }

    if (event.connectionError != null && event.connectionError!.isNotEmpty) {
      session.lastError = event.connectionError;
      session.isWaitingForData = false;
      if (event.isQuotaExceededError) {
        _firebaseQuotaExceeded = true;
        _quotaExceededNotice = event.connectionError;
        // Pause active cloud streams cleanly to avoid hammering exhausted Spark quota.
        unawaited(_firebaseService.stopDeviceNodeStream());
        unawaited(_firebaseService.stopSolarMonitoringStream());
        unawaited(_firebaseService.stopRealtimeStream());
      }
      if (event.isSolarMonitoringSnapshot || event.isDeviceNodeSnapshot) {
        if (event.isAuthOrPermissionError) {
          session.hasRegistrationError = true;
        }
        session.freshness = TelemetryFreshness.error;
        session.status = Esp32ConnectionStatus.error;
        session.isStale = false;
      } else if (!session.isConnected) {
        session.status = Esp32ConnectionStatus.error;
      }
      _notify();
      return;
    }

    if (event.isDeviceNodeSnapshot) {
      final validMac = Esp32Device.normalizeMacAddress(event.hardwareMac);
      final validFactoryMac = Esp32Device.normalizeMacAddress(event.factoryMac);
      session.device = session.device.copyWith(
        name: (event.displayName != null && event.displayName!.isNotEmpty)
            ? event.displayName
            : null,
        deviceModel: (event.deviceModel != null && event.deviceModel!.isNotEmpty)
            ? event.deviceModel
            : null,
        arrayZone: (event.arrayZone != null && event.arrayZone!.isNotEmpty)
            ? event.arrayZone
            : null,
        ipAddress: (event.localIp != null && event.localIp!.isNotEmpty)
            ? event.localIp
            : null,
        hardwareMac: validMac ?? session.device.hardwareMac,
        factoryMac: validFactoryMac ?? session.device.factoryMac,
        chipModel: (event.chipModel != null && event.chipModel!.isNotEmpty)
            ? event.chipModel
            : null,
        chipRevision: event.chipRevision ?? session.device.chipRevision,
        stationMacVerified: event.stationMacVerified ??
            session.device.stationMacVerified,
        firmwareVersion: event.firmwareVersion ?? session.device.firmwareVersion,
        rssiDbm: event.rssiDbm ?? session.device.rssiDbm,
      );
      session.hasRegistrationError = false;
      session.lastError = null;
      _ownershipBlockedNotice = null;

      final reading = event.reading;
      if (reading == null || reading.activeChannelCount == 0) {
        // Ownership valid and listening, but no telemetry has arrived yet.
        session.liveReading = null;
        session.status = Esp32ConnectionStatus.disconnected;
        session.isStale = false;
        session.isWaitingForData = true;
        session.freshness = TelemetryFreshness.none;
        _notify();
        return;
      }

      session.isWaitingForData = false;
      if (event.hasExplicitTimestamp && event.lastSeen != null) {
        final ageSec = event.receivedAt.difference(event.lastSeen!).inSeconds;
        if (ageSec >= _firebaseConfig.offlineThresholdSeconds) {
          // Stale historical reading on initial snapshot: device is OFFLINE.
          session.liveReading = null;
          session.status = Esp32ConnectionStatus.disconnected;
          session.isStale = false;
          session.freshness = TelemetryFreshness.none;
          session.lastUpdated = event.lastSeen;
          session.device = session.device.copyWith(
            lastSuccessfulConnection: event.lastSeen,
            lastReading: reading,
          );
          _notify();
          await _persistDevices();
          return;
        }
        session.liveReading = reading;
        session.lastUpdated = event.lastSeen;
        session.status = Esp32ConnectionStatus.connected;
        session.isStale = ageSec >= _firebaseConfig.staleThresholdSeconds;
        session.freshness = session.isStale
            ? TelemetryFreshness.stale
            : TelemetryFreshness.live;
        session.reconnectAttempts = 0;
        session.device = session.device.copyWith(
          lastSuccessfulConnection: event.lastSeen,
          lastReading: reading,
        );
        await session.historyStore.append(reading);
      } else if (!event.freshnessVerified) {
        // Initial snapshot without a hardware timestamp: never claim ONLINE.
        session.liveReading = reading;
        session.status = Esp32ConnectionStatus.disconnected;
        session.isStale = false;
        session.freshness = TelemetryFreshness.unverified;
        session.lastUpdated = null;
      } else {
        // Genuine live SSE update arrived in real time.
        session.liveReading = reading;
        session.lastUpdated = event.receivedAt;
        session.status = Esp32ConnectionStatus.connected;
        session.isStale = false;
        session.freshness = TelemetryFreshness.live;
        session.reconnectAttempts = 0;
        session.device = session.device.copyWith(
          lastSuccessfulConnection: event.receivedAt,
          lastReading: reading,
        );
        await session.historyStore.append(reading);
      }
      _notify();
      await _persistDevices();
      return;
    }

    if (event.isSolarMonitoringSnapshot) {
      session.liveReading = event.reading;
      session.lastError = null;
      _ownershipBlockedNotice = null;
      if (!event.freshnessVerified) {
        // Initial snapshot only: do not claim Online or invent a timestamp.
        session.status = Esp32ConnectionStatus.disconnected;
        session.isStale = false;
        session.freshness = event.reading != null
            ? TelemetryFreshness.unverified
            : TelemetryFreshness.none;
        session.lastUpdated = null;
      } else {
        session.status = Esp32ConnectionStatus.connected;
        session.isStale = false;
        session.freshness = TelemetryFreshness.live;
        session.lastUpdated = event.receivedAt;
        session.reconnectAttempts = 0;
        session.device = session.device.copyWith(
          lastSuccessfulConnection: event.receivedAt,
          lastReading: event.reading ?? session.device.lastReading,
        );
        if (event.reading != null && event.reading!.activeChannelCount > 0) {
          await session.historyStore.append(event.reading!);
        }
      }
      _notify();
      await _persistDevices();
      return;
    }

    final validMac = Esp32Device.normalizeMacAddress(event.hardwareMac);
    final validFactoryMac = Esp32Device.normalizeMacAddress(event.factoryMac);
    session.device = session.device.copyWith(
      name: (event.displayName != null && event.displayName!.isNotEmpty)
          ? event.displayName
          : null,
      deviceModel: (event.deviceModel != null && event.deviceModel!.isNotEmpty)
          ? event.deviceModel
          : null,
      arrayZone: (event.arrayZone != null && event.arrayZone!.isNotEmpty)
          ? event.arrayZone
          : null,
      ipAddress: (event.localIp != null && event.localIp!.isNotEmpty)
          ? event.localIp
          : null,
      hardwareMac: validMac ?? session.device.hardwareMac,
      factoryMac: validFactoryMac ?? session.device.factoryMac,
      chipModel: (event.chipModel != null && event.chipModel!.isNotEmpty)
          ? event.chipModel
          : null,
      chipRevision: event.chipRevision ?? session.device.chipRevision,
      stationMacVerified:
          event.stationMacVerified ?? session.device.stationMacVerified,
      firmwareVersion: event.firmwareVersion ?? session.device.firmwareVersion,
      rssiDbm: event.rssiDbm ?? session.device.rssiDbm,
    );

    if (event.isLiveDataSnapshot) {
      session.systemStatus = event.systemStatus;
      if (event.reading == null && event.systemStatus == null) {
        session.liveReading = null;
        session.lastError = null;
        session.freshness = TelemetryFreshness.none;
        _notify();
        return;
      }
      session.liveReading = event.reading;
      session.lastUpdated = event.reading?.receivedAt ?? event.receivedAt;
      session.lastError = null;
      session.isStale = false;
      session.freshness = TelemetryFreshness.live;
      session.reconnectAttempts = 0;
      session.status = Esp32ConnectionStatus.connected;
      session.device = session.device.copyWith(
        lastSuccessfulConnection: event.lastSeen ?? event.receivedAt,
        lastReading: event.reading ?? session.device.lastReading,
      );
      if (event.reading != null && event.reading!.activeChannelCount > 0) {
        await session.historyStore.append(event.reading!);
      }
      _notify();
      await _persistDevices();
      return;
    }

    final statusLower = event.status?.toLowerCase();
    if (statusLower == 'offline') {
      session.status = Esp32ConnectionStatus.disconnected;
      session.freshness = TelemetryFreshness.none;
      session.isStale = false;
      session.liveReading = null;
      session.systemStatus = event.systemStatus ?? 'Offline';
      if (event.lastSeen != null) {
        session.device = session.device.copyWith(
          lastSuccessfulConnection: event.lastSeen,
        );
      }
      _notify();
      await _persistDevices();
      return;
    }

    if (event.systemStatus != null) {
      session.systemStatus = event.systemStatus;
    }

    if (event.reading != null) {
      session.liveReading = event.reading;
      session.lastUpdated = event.reading!.receivedAt;
      session.lastError = null;
      session.isStale = false;
      session.freshness = TelemetryFreshness.live;
      session.reconnectAttempts = 0;
      session.status = Esp32ConnectionStatus.connected;
      session.device = session.device.copyWith(
        lastSuccessfulConnection: event.lastSeen ?? event.receivedAt,
        lastReading: event.reading,
      );
      await session.historyStore.append(event.reading!);
    } else if (statusLower == 'online') {
      session.status = Esp32ConnectionStatus.connected;
      session.isStale = false;
      session.freshness = TelemetryFreshness.live;
      session.lastError = null;
      session.device = session.device.copyWith(
        lastSuccessfulConnection: event.lastSeen ?? event.receivedAt,
      );
    } else if (statusLower == 'stale') {
      session.isStale = true;
      session.freshness = TelemetryFreshness.stale;
    }

    _notify();
    await _persistDevices();
  }

  /// Evaluates last-seen timestamps across all active devices against
  /// [_firebaseConfig.staleThresholdSeconds] (`15s`) and
  /// [_firebaseConfig.offlineThresholdSeconds] (`30s`).
  void checkFleetStaleness({DateTime? now}) {
    if (_disposed) return;
    final ref = now ?? DateTime.now();
    var changed = false;

    for (final s in _sessions.values) {
      if (!s.isConnected) continue;
      final lastSeen = s.lastUpdated ?? s.lastSuccessfulConnection;
      if (lastSeen == null) continue;

      final ageSeconds = ref.difference(lastSeen).inSeconds;
      if (ageSeconds >= _firebaseConfig.offlineThresholdSeconds) {
        s.status = Esp32ConnectionStatus.disconnected;
        s.freshness = TelemetryFreshness.none;
        s.isStale = false;
        s.isWaitingForData = false;
        s.liveReading = null;
        changed = true;
      } else if (ageSeconds >= _firebaseConfig.staleThresholdSeconds) {
        if (!s.isStale) {
          s.isStale = true;
          s.freshness = TelemetryFreshness.stale;
          changed = true;
        }
      } else if (s.isStale) {
        s.isStale = false;
        s.freshness = TelemetryFreshness.live;
        changed = true;
      }
    }

    if (changed) {
      _notify();
    }
  }

  // ── Device Registry Management (`SOLAR_001`, `SOLAR_002`, `SOLAR_003`, …) ──

  Future<void> selectDevice(String deviceId) async {
    final resolved = _resolveId(deviceId);
    final target = _sessions[resolved];
    if (target == null || _selectedDeviceId == resolved) {
      return;
    }
    if (_boundCustomerUid != null &&
        target.device.ownerUid != _boundCustomerUid) {
      return;
    }
    _selectedDeviceId = resolved;
    _notify();
    await _persistDevices();
  }

  Future<ConnectionTestResult> testCandidateConfig(Esp32Config candidate) {
    return _transport.testConnection(candidate);
  }

  /// Registers a new ESP32 device using canonical IDs (`SOLAR_001`, `SOLAR_002`,
  /// `SOLAR_003`, … or a custom [customId]) with its own isolated history store.
  Future<Esp32Device> addDevice({
    String? customId,
    required String name,
    String arrayZone = Esp32Device.defaultArrayZone,
    String hotspotSsid = defaultHotspotSsid,
    required String ipAddress,
    int port = defaultPort,
    String endpointPath = defaultEndpointPath,
    bool autoReconnect = true,
    bool selectAfterAdd = true,
  }) async {
    if (_dataSourceMode.isDemo) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Switch to Real hardware mode to add a device. Demo Mode never writes to Firebase.',
      );
    }
    final nextNum = (_deviceOrder.length + 1).toString().padLeft(2, '0');
    final trimmedName =
        name.trim().isEmpty ? 'Solar Unit $nextNum' : name.trim();
    final trimmedZone = arrayZone.trim().isEmpty
        ? Esp32Device.defaultArrayZone
        : arrayZone.trim();
    final trimmedSsid = hotspotSsid.trim().isEmpty
        ? 'Pristine-Helio-AP-$nextNum'
        : hotspotSsid.trim();
    final trimmedIp = ipAddress.trim();
    if (!Esp32Config.isValidHost(trimmedIp)) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Enter a valid ESP32 IPv4 address or hostname.',
      );
    }
    if (port < 1 || port > 65535) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Port must be between 1 and 65535.',
      );
    }
    final rawPath = endpointPath.trim();
    final normalizedPath = rawPath.isEmpty
        ? defaultEndpointPath
        : (rawPath.startsWith('/') ? rawPath : '/$rawPath');

    final uniqueId = (customId != null &&
            customId.trim().isNotEmpty &&
            !_sessions.containsKey(customId.trim()))
        ? customId.trim()
        : _generateUniqueDeviceId();

    final newDevice = Esp32Device(
      id: uniqueId,
      name: trimmedName,
      arrayZone: trimmedZone,
      hotspotSsid: trimmedSsid,
      ipAddress: trimmedIp,
      port: port,
      endpointPath: normalizedPath,
      autoReconnect: autoReconnect,
    );

    final store = _createHistoryStore(uniqueId);
    await store.load();

    _sessions[uniqueId] = Esp32DeviceSession(
      device: newDevice,
      historyStore: store,
    );
    _deviceOrder.add(uniqueId);
    if (selectAfterAdd) {
      _selectedDeviceId = uniqueId;
    }

    _notify();
    await _persistDevices();

    if (_firebaseConfig.isConfigured && isAuthenticated) {
      unawaited(
        _firebaseService.upsertDeviceMetadata(
          config: _firebaseConfig,
          idToken: _authSession!.idToken,
          device: newDevice,
        ),
      );
    }
    return newDevice;
  }

  String _generateUniqueDeviceId() {
    var index = _deviceOrder.length + 1;
    while (true) {
      final candidate = 'SOLAR_${index.toString().padLeft(3, '0')}';
      if (!_sessions.containsKey(candidate)) {
        return candidate;
      }
      index += 1;
    }
  }

  Future<void> updateDevice(
    String deviceId, {
    String? name,
    String? arrayZone,
    String? hotspotSsid,
    required String ipAddress,
    int? port,
    String? endpointPath,
    bool? autoReconnect,
  }) async {
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (session == null) return;

    final trimmedIp = ipAddress.trim();
    if (!Esp32Config.isValidHost(trimmedIp)) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Enter a valid ESP32 IPv4 address or hostname.',
      );
    }

    final nextPort = port ?? session.device.port;
    if (nextPort < 1 || nextPort > 65535) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Port must be between 1 and 65535.',
      );
    }

    final rawPath = (endpointPath ?? session.device.endpointPath).trim();
    final nextPath = rawPath.isEmpty
        ? defaultEndpointPath
        : (rawPath.startsWith('/') ? rawPath : '/$rawPath');

    final trimmedName = name?.trim();
    final nextName = (trimmedName != null && trimmedName.isNotEmpty)
        ? trimmedName
        : session.device.name;

    final trimmedZone = arrayZone?.trim();
    final nextZone = (trimmedZone != null && trimmedZone.isNotEmpty)
        ? trimmedZone
        : session.device.arrayZone;

    final trimmedSsid = hotspotSsid?.trim();
    final nextSsid = (trimmedSsid != null && trimmedSsid.isNotEmpty)
        ? trimmedSsid
        : session.device.hotspotSsid;

    final wasActive = session.status == Esp32ConnectionStatus.connected ||
        session.status == Esp32ConnectionStatus.connecting ||
        session.status == Esp32ConnectionStatus.reconnecting;

    session.device = session.device.copyWith(
      name: nextName,
      arrayZone: nextZone,
      hotspotSsid: nextSsid,
      ipAddress: trimmedIp,
      port: nextPort,
      endpointPath: nextPath,
      autoReconnect: autoReconnect ?? session.device.autoReconnect,
    );

    _notify();
    await _persistDevices();

    if (wasActive &&
        !_disposed &&
        _firebaseConfig.mode == TelemetryConnectionMode.localHttpFallback) {
      unawaited(connectDevice(resolved));
    }
  }

  Future<void> removeDevice(String deviceId) async {
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (session == null) return;

    session.cancelTimers();
    await session.historyStore.clear();
    _sessions.remove(resolved);
    _deviceOrder.remove(resolved);

    if (_deviceOrder.isEmpty) {
      final fallback = const Esp32Device(
        id: primaryDefaultDeviceId,
        name: primaryDefaultDeviceName,
        hotspotSsid: defaultHotspotSsid,
        ipAddress: defaultHost,
        port: defaultPort,
        endpointPath: defaultEndpointPath,
      );
      final store = _createHistoryStore(fallback.id);
      await store.load();
      _sessions[fallback.id] = Esp32DeviceSession(
        device: fallback,
        historyStore: store,
      );
      _deviceOrder.add(fallback.id);
      _selectedDeviceId = fallback.id;
    } else if (_selectedDeviceId == resolved) {
      _selectedDeviceId = _deviceOrder.first;
    }

    _notify();
    await _persistDevices();
  }

  // ── Selected-Device Config Helpers ────────────────────────────────────────

  Future<void> updateConfig({
    String? name,
    String? arrayZone,
    String? hotspotSsid,
    required String ipAddress,
    int? port,
    String? endpointPath,
    bool? autoReconnect,
  }) =>
      updateDevice(
        _selectedDeviceId,
        name: name,
        arrayZone: arrayZone,
        hotspotSsid: hotspotSsid,
        ipAddress: ipAddress,
        port: port,
        endpointPath: endpointPath,
        autoReconnect: autoReconnect,
      );

  Future<void> resetEndpointToDefault() => updateDevice(
        _selectedDeviceId,
        ipAddress: defaultHost,
        port: defaultPort,
        endpointPath: defaultEndpointPath,
      );

  Future<void> clearHistory() => clearDeviceHistory(_selectedDeviceId);

  Future<void> clearDeviceHistory(String deviceId) async {
    final session = _sessions[_resolveId(deviceId)];
    if (session == null) return;
    await session.historyStore.clear();
    _notify();
  }

  Future<void> setAutoReconnect(bool enabled) =>
      setDeviceAutoReconnect(_selectedDeviceId, enabled);

  Future<void> setDeviceAutoReconnect(String deviceId, bool enabled) async {
    final session = _sessions[_resolveId(deviceId)];
    if (session == null) return;
    session.device = session.device.copyWith(autoReconnect: enabled);
    if (!enabled) {
      session.reconnectTimer?.cancel();
      session.reconnectTimer = null;
      if (session.status == Esp32ConnectionStatus.reconnecting) {
        session.status = Esp32ConnectionStatus.error;
      }
    }
    _notify();
    await _persistDevices();
  }

  // ── Connection, Testing, Polling & Refresh ────────────────────────────────

  void _disconnectOtherLocalProfilesIfRequired(String activeDeviceId) {
    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb) {
      return;
    }
    for (final entry in _sessions.entries) {
      if (entry.key == activeDeviceId) continue;
      final other = entry.value;
      if (other.status != Esp32ConnectionStatus.disconnected ||
          other.isPolling ||
          other.isRefreshing) {
        other.cancelTimers();
        other.reconnectAttempts = 0;
        other.isRefreshing = false;
        other.liveReading = null;
        other.status = Esp32ConnectionStatus.disconnected;
      }
    }
  }

  Future<ConnectionTestResult> testConnection({Esp32Config? customConfig}) {
    if (customConfig != null) {
      return _testCustomConfig(customConfig);
    }
    return testDeviceConnection(_selectedDeviceId);
  }

  Future<ConnectionTestResult> _testCustomConfig(
    Esp32Config customConfig,
  ) async {
    if (_disposed) {
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.unknownError,
        isSuccess: false,
        title: 'Provider Disposed',
        message: 'The ESP32 provider has been disposed.',
        testedAt: DateTime.now(),
      );
    }
    final sel = selectedSession;
    sel.isTestingConnection = true;
    _notify();
    try {
      return await _transport.testConnection(customConfig);
    } finally {
      if (!_disposed) {
        sel.isTestingConnection = false;
        _notify();
      }
    }
  }

  Future<ConnectionTestResult> testDeviceConnection(String deviceId) async {
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (_disposed || session == null) {
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.unknownError,
        isSuccess: false,
        title: 'Device Profile Unavailable',
        message: 'The requested ESP32 device profile is not available.',
        testedAt: DateTime.now(),
      );
    }

    _selectedDeviceId = resolved;
    session.isTestingConnection = true;
    _notify();

    try {
      final result = await _transport.testConnection(session.device.config);
      if (!_disposed && _sessions.containsKey(resolved)) {
        session.lastTestResult = result;
        if (result.isSuccess && result.reading != null) {
          _disconnectOtherLocalProfilesIfRequired(resolved);
          session.liveReading = result.reading;
          session.lastUpdated = result.reading!.receivedAt;
          session.lastError = null;
          session.isStale = false;
          session.freshness = TelemetryFreshness.live;
          session.reconnectAttempts = 0;
          session.status = Esp32ConnectionStatus.connected;
          session.device = session.device.copyWith(
            lastSuccessfulConnection: result.testedAt,
            lastReading: result.reading,
          );
          await session.historyStore.append(result.reading!);
          await _persistDevices();
          _startPollingFor(resolved);
        } else if (!result.isSuccess) {
          session.lastError = result.message;
          if (!session.isConnected) {
            session.status = Esp32ConnectionStatus.error;
          }
        }
      }
      return result;
    } finally {
      if (!_disposed && _sessions.containsKey(resolved)) {
        session.isTestingConnection = false;
        _notify();
      }
    }
  }

  Future<bool> fetchOnce() => fetchDeviceOnce(_selectedDeviceId);

  Future<bool> fetchDeviceOnce(String deviceId) {
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (_disposed || session == null) return Future<bool>.value(false);
    final existing = session.inFlightFetch;
    if (existing != null) return existing;

    final future = _performDeviceFetch(resolved);
    session.inFlightFetch = future;
    future.whenComplete(() {
      if (identical(session.inFlightFetch, future)) {
        session.inFlightFetch = null;
      }
    });
    return future;
  }

  Future<bool> _performDeviceFetch(String deviceId) async {
    if (_dataSourceMode.isDemo) return false;
    final session = _sessions[deviceId];
    if (session == null) return false;

    if (session.status == Esp32ConnectionStatus.disconnected) {
      session.status = Esp32ConnectionStatus.connecting;
      session.lastError = null;
      _notify();
    }

    try {
      final reading = await _transport.fetchReading(session.device.config);
      if (_disposed || !_sessions.containsKey(deviceId)) return false;

      final now = DateTime.now();
      session.liveReading = reading;
      session.lastUpdated = reading.receivedAt;
      session.lastError = null;
      session.isStale = false;
      session.freshness = TelemetryFreshness.live;
      session.reconnectAttempts = 0;
      session.status = Esp32ConnectionStatus.connected;
      session.device = session.device.copyWith(
        lastSuccessfulConnection: now,
        lastReading: reading,
      );

      await session.historyStore.append(reading);
      await _persistDevices();
      if (_disposed) return false;

      _log(
        'Device ${session.device.name} (${session.device.id}) updated -> '
        'temp=${reading.ambientTemperature} °C, humidity=${reading.humidity} %',
      );
      _notify();
      return true;
    } on Esp32Exception catch (e) {
      if (_disposed || !_sessions.containsKey(deviceId)) return false;
      _handleDeviceFetchError(session, e.message);
      return false;
    } catch (e) {
      if (_disposed || !_sessions.containsKey(deviceId)) return false;
      _handleDeviceFetchError(session, 'Failed to communicate with ESP32: $e');
      return false;
    }
  }

  Future<void> connect() => connectDevice(_selectedDeviceId);

  Future<void> connectDevice(String deviceId) async {
    if (_dataSourceMode.isDemo) return;
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (_disposed || session == null) return;

    _selectedDeviceId = resolved;

    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        _firebaseConfig.hasDatabaseUrl) {
      session.status = Esp32ConnectionStatus.connecting;
      session.isRefreshing = true;
      session.lastError = null;
      _notify();
      try {
        await startFirebaseLiveStream();
        session.isRefreshing = false;
        _notify();
        return;
      } catch (e) {
        _log('Firebase Realtime stream failed ($e) — falling back to local HTTP');
      }
    }

    _disconnectOtherLocalProfilesIfRequired(resolved);

    session.cancelTimers();
    session.reconnectAttempts = 0;
    session.status = Esp32ConnectionStatus.connecting;
    session.isRefreshing = true;
    session.lastError = null;
    _notify();

    final ok = await fetchDeviceOnce(resolved);
    if (_disposed || !_sessions.containsKey(resolved)) return;

    session.isRefreshing = false;
    if (ok) {
      _startPollingFor(resolved);
    } else if (session.device.autoReconnect) {
      _scheduleReconnectFor(resolved);
    }
    _notify();
  }

  void _startStalenessWatchdog() {
    _stalenessWatchdogTimer?.cancel();
    _stalenessWatchdogTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => checkFleetStaleness(),
    );
  }

  Future<void> refresh() => refreshDevice(_selectedDeviceId);

  Future<void> refreshDevice(String deviceId) async {
    if (_dataSourceMode.isDemo) {
      _onDemoReading(_demo.nextReading());
      return;
    }
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (_disposed || session == null) return;

    if (session.inFlightFetch != null) {
      if (!session.isRefreshing) {
        session.isRefreshing = true;
        _notify();
      }
      await session.inFlightFetch!;
      if (_disposed || !_sessions.containsKey(resolved)) return;
      session.isRefreshing = false;
      _notify();
      return;
    }

    if (_firebaseConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
        _firebaseConfig.hasDatabaseUrl) {
      session.pollTimer?.cancel();
      session.pollTimer = null;
      session.reconnectTimer?.cancel();
      session.reconnectTimer = null;

      session.isRefreshing = true;
      session.lastError = null;
      _notify();

      try {
        await startFirebaseLiveStream();
      } finally {
        if (!_disposed && _sessions.containsKey(resolved)) {
          session.isRefreshing = false;
          _notify();
        }
      }
      return;
    }

    if (session.status == Esp32ConnectionStatus.disconnected &&
        session.liveReading == null) {
      await connectDevice(resolved);
      return;
    }

    session.pollTimer?.cancel();
    session.pollTimer = null;
    session.reconnectTimer?.cancel();
    session.reconnectTimer = null;

    session.isRefreshing = true;
    session.lastError = null;
    _notify();

    final ok = await fetchDeviceOnce(resolved);
    if (_disposed || !_sessions.containsKey(resolved)) return;

    session.isRefreshing = false;
    if (ok) {
      _startPollingFor(resolved);
    } else if (session.device.autoReconnect) {
      _scheduleReconnectFor(resolved);
    }
    _notify();
  }

  void disconnect() => disconnectDevice(_selectedDeviceId);

  void disconnectDevice(String deviceId) {
    final resolved = _resolveId(deviceId);
    final session = _sessions[resolved];
    if (session == null) return;
    session.cancelTimers();
    session.reconnectAttempts = 0;
    session.isRefreshing = false;
    session.isStale = false;
    session.freshness = TelemetryFreshness.none;
    session.liveReading = null;
    session.lastError = null;
    session.status = Esp32ConnectionStatus.disconnected;
    _log('Disconnected device ${session.device.name} (${session.device.id})');
    _notify();
  }

  void _handleDeviceFetchError(Esp32DeviceSession session, String message) {
    session.lastError = message;
    session.status = session.device.autoReconnect
        ? Esp32ConnectionStatus.reconnecting
        : Esp32ConnectionStatus.error;
    _log(
      'Fetch error on ${session.device.name} (preserved lastUpdated=${session.lastUpdated}): $message',
    );
    _notify();
  }

  void _startPollingFor(String deviceId) {
    final session = _sessions[deviceId];
    if (session == null) return;
    session.pollTimer?.cancel();
    session.reconnectTimer?.cancel();
    session.reconnectTimer = null;

    session.pollTimer = Timer.periodic(_pollInterval, (_) async {
      final current = _sessions[deviceId];
      if (_disposed || current == null || current.inFlightFetch != null) {
        return;
      }
      final ok = await fetchDeviceOnce(deviceId);
      if (!ok && !_disposed && _sessions.containsKey(deviceId)) {
        current.pollTimer?.cancel();
        current.pollTimer = null;
        if (current.device.autoReconnect) {
          _scheduleReconnectFor(deviceId);
        }
      }
    });
  }

  void _scheduleReconnectFor(String deviceId) {
    final session = _sessions[deviceId];
    if (_disposed || session == null || !session.device.autoReconnect) return;

    session.reconnectTimer?.cancel();
    final multiplier = 1 << session.reconnectAttempts.clamp(0, 3);
    final rawMs = _baseReconnectDelay.inMilliseconds * multiplier;
    final cappedMs = rawMs > 30000 ? 30000 : rawMs;
    session.reconnectAttempts += 1;

    session.status = Esp32ConnectionStatus.reconnecting;
    _notify();

    session.reconnectTimer = Timer(Duration(milliseconds: cappedMs), () async {
      final current = _sessions[deviceId];
      if (_disposed || current == null || !current.device.autoReconnect) {
        return;
      }
      final ok = await fetchDeviceOnce(deviceId);
      if (_disposed || !_sessions.containsKey(deviceId)) return;
      if (ok) {
        _startPollingFor(deviceId);
      } else if (current.device.autoReconnect) {
        _scheduleReconnectFor(deviceId);
      }
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _demo.stop();
    _stalenessWatchdogTimer?.cancel();
    _firebaseStreamSub?.cancel();
    for (final s in _sessions.values) {
      s.cancelTimers();
    }
    _firebaseService.dispose();
    _transport.close();
    super.dispose();
  }
}
