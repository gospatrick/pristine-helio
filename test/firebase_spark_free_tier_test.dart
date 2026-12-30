import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pristine_helio/core/theme.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/services/customer_auth_service.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:pristine_helio/widgets/status_chip.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PassthroughHttpOverrides extends HttpOverrides {}

class _NoopEsp32Transport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Local HTTP disabled in Spark test.',
    );
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    return ConnectionTestResult(
      status: ConnectionDiagnosticStatus.unknownError,
      isSuccess: false,
      title: 'Offline',
      message: 'No local AP.',
      testedAt: DateTime.now(),
    );
  }

  @override
  void close() {}
}

class _SparkSpyFirebaseService implements FirebaseRealtimeService {
  final StreamController<FirebaseDeviceEvent> _controller =
      StreamController<FirebaseDeviceEvent>.broadcast();

  bool deviceNodeActive = true;
  bool throwQuotaOnStart = false;
  int startDeviceNodeCalls = 0;
  int startSolarCalls = 0;
  int startRealtimeCalls = 0;
  int fetchAllCalls = 0;
  int fetchHistoryCalls = 0;
  int? lastHistoryLimit;
  int stopDeviceNodeCalls = 0;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _controller.stream;

  @override
  bool get isDeviceNodeStreaming => deviceNodeActive && !throwQuotaOnStart;

  @override
  bool get isSolarMonitoringStreaming => false;

  @override
  bool get isStreaming => false;

  void emitQuotaExceededEvent() {
    _controller.add(
      FirebaseDeviceEvent(
        deviceId: 'SOLAR_001',
        isDeviceNodeSnapshot: true,
        isQuotaExceededError: true,
        freshnessVerified: false,
        connectionError:
            'Firebase Spark free-tier quota exceeded (HTTP 429). Cached data and Open-Meteo remain available.',
        receivedAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> startDeviceNodeStream({
    required FirebaseProjectConfig config,
    required String deviceId,
    String? idToken,
  }) async {
    startDeviceNodeCalls++;
    if (throwQuotaOnStart) {
      throw const FirebaseServiceException(
        'quota-exceeded',
        'Firebase Spark free-tier quota exceeded (/devices/SOLAR_001, HTTP 429). '
            'Live stream paused; cached readings, Open-Meteo weather/AQI, and Local HTTP fallback remain available.',
      );
    }
  }

  @override
  Future<void> stopDeviceNodeStream() async {
    stopDeviceNodeCalls++;
  }

  @override
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startSolarCalls++;
  }

  @override
  Future<void> stopSolarMonitoringStream() async {}

  @override
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startRealtimeCalls++;
  }

  @override
  Future<void> stopRealtimeStream() async {}

  @override
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    fetchAllCalls++;
    return const [];
  }

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = FirebaseProjectConfig.defaultHistoryQueryLimit,
  }) async {
    fetchHistoryCalls++;
    lastHistoryLimit = limitToLast;
    return [
      SensorReading(
        ambientTemperature: 26.5,
        humidity: 58.0,
        receivedAt: DateTime(2026, 12, 30, 10, 0),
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
  }) =>
      const [];

  @override
  List<FirebaseDeviceEvent> parseDevicesTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
  }) =>
      const [];

  @override
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) =>
      const [];

  @override
  Future<void> removeDeviceFromCloud({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
  }) async {}

  @override
  Future<FirebaseAuthSession> signInWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> signOut() async {}

  @override
  Future<FirebaseAuthSession> signUpWithEmailPassword({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> upsertDeviceMetadata({
    required FirebaseProjectConfig config,
    required String idToken,
    required Esp32Device device,
  }) async {}

  @override
  void dispose() {
    _controller.close();
  }
}

FirebaseAuthSession _makeSession(String uid) => FirebaseAuthSession(
      uid: uid,
      email: '$uid@example.com',
      idToken: 'tok_$uid',
      refreshToken: 'ref_$uid',
      expiresAt: DateTime.now().add(const Duration(hours: 1)),
      emailVerified: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('default FirebaseProjectConfig runs strictly in Spark free-tier mode with zero Blaze URLs', () {
    const config = FirebaseProjectConfig();
    expect(config.isSparkFreeTierMode, isTrue);
    expect(config.hasBackendFunctionsUrl, isFalse);
    expect(FirebaseProjectConfig.defaultHistoryQueryLimit, 60);
    expect(config.projectId, 'pristine-helio-retrofit');
    expect(
      config.databaseUrl,
      'https://pristine-helio-retrofit-default-rtdb.firebaseio.com',
    );
  });

  test('Spark mode opens only /devices/SOLAR_001 SSE stream and rate-limits history to 60 records', () async {
    final spy = _SparkSpyFirebaseService();
    final esp32 = Esp32Provider(
      transport: _NoopEsp32Transport(),
      firebaseService: spy,
    );
    addTearDown(esp32.dispose);
    await esp32.load();
    await esp32.updateFirebaseConfig(
      const FirebaseProjectConfig(
        mode: TelemetryConnectionMode.firebaseRealtimeDb,
      ),
    );
    await esp32.bindAuthenticatedCustomer(
      session: _makeSession('mXZ5LD5O8yO49n03VUKuJzemYJG2'),
      ownedDevices: const [
        Esp32Device(
          id: 'SOLAR_001',
          name: 'Solar Unit 01',
          ownerUid: 'mXZ5LD5O8yO49n03VUKuJzemYJG2',
        ),
      ],
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));

    // Only the primary /devices/SOLAR_001 stream should open (no redundant legacy streams).
    expect(spy.startDeviceNodeCalls, 1);
    expect(spy.startSolarCalls, 0);
    expect(spy.startRealtimeCalls, 0);
    expect(spy.fetchAllCalls, 0);
    expect(spy.fetchHistoryCalls, 1);
    expect(spy.lastHistoryLimit, 60);

    // Refreshing immediately must NOT re-download /history/SOLAR_001 (5-min cooldown).
    await esp32.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(spy.fetchHistoryCalls, 1);
  });

  test('HTTP 429 quota exceeded pauses cloud streams, preserves cached history, and never fakes ONLINE', () async {
    final spy = _SparkSpyFirebaseService();
    final esp32 = Esp32Provider(
      transport: _NoopEsp32Transport(),
      firebaseService: spy,
    );
    addTearDown(esp32.dispose);
    await esp32.load();
    await esp32.updateFirebaseConfig(
      const FirebaseProjectConfig(
        mode: TelemetryConnectionMode.firebaseRealtimeDb,
      ),
    );
    await esp32.bindAuthenticatedCustomer(
      session: _makeSession('mXZ5LD5O8yO49n03VUKuJzemYJG2'),
      ownedDevices: const [
        Esp32Device(
          id: 'SOLAR_001',
          name: 'Solar Unit 01',
          ownerUid: 'mXZ5LD5O8yO49n03VUKuJzemYJG2',
        ),
      ],
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(esp32.history.length, 1);

    // Now simulate Spark quota exceeded on stream event.
    spy.emitQuotaExceededEvent();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(esp32.isFirebaseQuotaExceeded, isTrue);
    expect(esp32.quotaExceededNotice, contains('Spark free-tier quota exceeded'));
    expect(esp32.isConnected, isFalse);
    expect(esp32.history.length, 1); // Cached history preserved!
    expect(spy.stopDeviceNodeCalls, greaterThanOrEqualTo(1));

    // Also verify startup HTTP 429 fails gracefully without throwing.
    spy.throwQuotaOnStart = true;
    await esp32.startFirebaseLiveStream();
    expect(esp32.isFirebaseQuotaExceeded, isTrue);
    expect(esp32.isConnected, isFalse);
  });

  test('fetchDeviceHistory uses Spark-safe orderBy="\$key" & limitToLast=60 and handles HTTP 429', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      Uri? capturedUri;
      int nextStatus = HttpStatus.ok;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((HttpRequest req) async {
        capturedUri = req.uri;
        req.response.statusCode = nextStatus;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          nextStatus == HttpStatus.ok
              ? jsonEncode({
                  '-O1': {
                    'ambient_temperature': 26.2,
                    'humidity': 59.0,
                    'timestamp': '2026-12-30T05:00:00Z',
                  },
                })
              : jsonEncode({'error': 'Quota exceeded'}),
        );
        await req.response.close();
      });

      final service = HttpFirebaseRealtimeService();
      const prodCfg = FirebaseProjectConfig(
        mode: TelemetryConnectionMode.firebaseRealtimeDb,
      );
      final built = prodCfg.buildDatabaseRestUri(
        '/history/SOLAR_001',
        idToken: 'tok_test',
        query: {
          'orderBy': r'"$key"',
          'limitToLast': '${FirebaseProjectConfig.defaultHistoryQueryLimit}',
        },
      );
      expect(built.path, '/history/SOLAR_001.json');
      expect(built.queryParameters['orderBy'], r'"$key"');
      expect(built.queryParameters['limitToLast'], '60');

      final testUri = built.replace(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
      );
      final rows = await service.debugFetchDeviceHistoryAtUri(testUri);
      expect(rows, hasLength(1));
      expect(rows.single.ambientTemperature, 26.2);
      expect(capturedUri?.queryParameters['orderBy'], r'"$key"');
      expect(capturedUri?.queryParameters['limitToLast'], '60');

      nextStatus = HttpStatus.tooManyRequests;
      await expectLater(
        () => service.debugFetchDeviceHistoryAtUri(testUri),
        throwsA(
          predicate((e) => e is FirebaseServiceException && e.isQuotaExceeded),
        ),
      );

      service.dispose();
      await server.close(force: true);
    }, _PassthroughHttpOverrides());
  });

  test('CustomerAuthService explains Spark mode instead of demanding Cloud Functions for pairing', () async {
    const service = HttpCustomerAuthService();
    const sparkCfg = FirebaseProjectConfig(
      mode: TelemetryConnectionMode.firebaseRealtimeDb,
      projectId: 'pristine-helio-retrofit',
      apiKey: 'AIzaSyTestSparkOnly',
      databaseUrl: 'https://pristine-helio-retrofit-default-rtdb.firebaseio.com',
      backendFunctionsBaseUrl: '',
    );
    expect(sparkCfg.isSparkFreeTierMode, isTrue);

    await expectLater(
      () => service.claimDeviceWithPairingCode(
        config: sparkCfg,
        session: _makeSession('uid_cust'),
        pairingCode: 'TESTCODE123',
      ),
      throwsA(
        predicate(
          (e) =>
              e is CustomerAuthException &&
              e.code == 'spark-mode-no-functions' &&
              e.message.contains('Spark free tier'),
        ),
      ),
    );
  });

  testWidgets('TelemetryStatusBanners renders firebase_quota_banner cleanly', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.theme,
        home: const Scaffold(
          body: TelemetryStatusBanners(
            quotaExceededNotice:
                'Firebase Spark free-tier quota exceeded (HTTP 429).',
            isConnected: false,
            isFreshnessUnverified: false,
            hasVerifiedLiveUpdates: false,
          ),
        ),
      ),
    );

    expect(find.byKey(const Key('firebase_quota_banner')), findsOneWidget);
    expect(find.textContaining('HTTP 429'), findsOneWidget);
  });
}
