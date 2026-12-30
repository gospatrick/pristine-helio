import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/core/theme.dart';
import 'package:pristine_helio/models/cleaning_service_provider.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/air_quality_provider.dart';
import 'package:pristine_helio/providers/cleaning_services_provider.dart';
import 'package:pristine_helio/providers/customer_auth_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/providers/settings_provider.dart';
import 'package:pristine_helio/providers/weather_provider.dart';
import 'package:pristine_helio/screens/overview_screen.dart';
import 'package:pristine_helio/screens/profile_screen.dart';
import 'package:pristine_helio/screens/readings_screen.dart';
import 'package:pristine_helio/services/cleaning_services_repository.dart';
import 'package:pristine_helio/services/customer_auth_service.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:pristine_helio/services/solar_monitoring_adapter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PassthroughHttpOverrides extends HttpOverrides {}

class _NoopEsp32Transport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Local HTTP disabled in SolarMonitoring integration test.',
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

class _NoopCleaningServicesRepository extends CleaningServicesRepository {
  @override
  Future<List<CleaningServiceProvider>> fetchVerifiedProviders(
    FirebaseProjectConfig config, {
    String? idToken,
  }) async =>
      const [];

  @override
  Future<ServiceQuoteStatus> submitQuoteRequest(
    FirebaseProjectConfig config,
    ServiceQuoteRequest request, {
    String? idToken,
  }) async =>
      ServiceQuoteStatus.draftPendingBackend;
}

class _NoopCustomerAuthService implements CustomerAuthService {
  @override
  Future<FirebaseAuthSession> registerCustomer({
    required FirebaseProjectConfig config,
    required String fullName,
    required String username,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<FirebaseAuthSession> signInCustomer({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> sendEmailVerification({
    required FirebaseProjectConfig config,
    required String idToken,
  }) async {}

  @override
  Future<FirebaseAuthSession> reloadAccountStatus({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async =>
      session;

  @override
  Future<void> sendPasswordResetEmail({
    required FirebaseProjectConfig config,
    required String email,
  }) async {}

  @override
  Future<FirebaseAuthSession> refreshSession({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async =>
      session;

  @override
  Future<List<Esp32Device>> fetchOwnedDevices({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async =>
      const [];

  @override
  Future<List<SensorReading>> fetchCloudDeviceHistory({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int limit = 200,
  }) async =>
      const [];

  @override
  Future<Map<String, dynamic>> fetchCloudDeviceAnalytics({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int days = 7,
  }) async =>
      const <String, dynamic>{};

  @override
  Future<Esp32Device> claimDeviceWithPairingCode({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String pairingCode,
    String? displayName,
    String? arrayZone,
  }) async =>
      throw UnimplementedError();

  @override
  Future<void> transferDeviceOwnership({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    required String newOwnerUid,
  }) async {}

  @override
  Future<void> signOut() async {}
}

class _FakeFirebaseRealtimeService implements FirebaseRealtimeService {
  final StreamController<FirebaseDeviceEvent> _controller =
      StreamController<FirebaseDeviceEvent>.broadcast();
  final SolarMonitoringAdapter _adapter = SolarMonitoringAdapter();

  bool _streaming = false;
  bool _solarStreaming = false;
  String? solarStartErrorCode;
  String? solarStartErrorMessage;
  int startSolarCalls = 0;
  int stopSolarCalls = 0;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _controller.stream;

  @override
  bool get isStreaming => _streaming;

  @override
  bool get isSolarMonitoringStreaming => _solarStreaming;

  @override
  bool get isDeviceNodeStreaming => false;

  @override
  Future<void> startDeviceNodeStream({
    required FirebaseProjectConfig config,
    required String deviceId,
    String? idToken,
  }) async {}

  @override
  Future<void> stopDeviceNodeStream() async {}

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

  void emitEvent(FirebaseDeviceEvent event) {
    _controller.add(event);
  }

  @override
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
    String targetDeviceId =
        FirebaseProjectConfig.defaultSolarMonitoringDeviceId,
  }) {
    final result = _adapter.applyEvent(
      path: path,
      data: data,
      receivedAt: receivedAt,
      isPatch: isPatch,
      isInitial: isInitial,
    );
    return [
      FirebaseDeviceEvent(
        deviceId: targetDeviceId,
        reading: result.reading,
        receivedAt: receivedAt ?? DateTime.now(),
        isSolarMonitoringSnapshot: true,
        freshnessVerified: result.hasObservedLiveChange,
      ),
    ];
  }

  @override
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startSolarCalls++;
    if (solarStartErrorMessage != null) {
      throw FirebaseServiceException(
        solarStartErrorCode ?? 'permission-denied',
        solarStartErrorMessage!,
      );
    }
    _solarStreaming = true;
  }

  @override
  Future<void> stopSolarMonitoringStream() async {
    stopSolarCalls++;
    _solarStreaming = false;
  }

  @override
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    _streaming = true;
  }

  @override
  Future<void> stopRealtimeStream() async {
    _streaming = false;
  }

  @override
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async =>
      const <FirebaseDeviceEvent>[];

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = 500,
  }) async =>
      const <SensorReading>[];

  @override
  List<FirebaseDeviceEvent> parseDevicesTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
  }) =>
      const <FirebaseDeviceEvent>[];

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
  Future<void> signOut() async {
    await stopRealtimeStream();
    await stopSolarMonitoringStream();
  }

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('FirebaseProjectConfig defaults', () {
    test('uses confirmed pristine-helio-retrofit defaults and SolarMonitoring path', () {
      const config = FirebaseProjectConfig();
      expect(config.projectId, 'pristine-helio-retrofit');
      expect(
        config.databaseUrl,
        'https://pristine-helio-retrofit-default-rtdb.firebaseio.com',
      );
      expect(config.solarMonitoringPath, '/SolarMonitoring');
      expect(config.normalizedSolarMonitoringPath, '/SolarMonitoring');
      expect(config.solarMonitoringDeviceId, 'SOLAR_001');
      expect(config.hasDatabaseUrl, isTrue);
      expect(config.hasSolarMonitoringPath, isTrue);
    });
  });

  group('SolarMonitoringAdapter & SensorReading safety', () {
    test('maps full nested SolarMonitoring tree without unit conversion', () {
      final adapter = SolarMonitoringAdapter();
      final result = adapter.applyEvent(
        path: '/',
        isInitial: true,
        data: {
          'DS18B20': {'temperature': 41.25},
          'INA226': {'voltage': 18.4, 'current': -0.25, 'power': 4.6},
          'SHT31': {'temperature': 29.8, 'humidity': 54.0},
        },
      );

      expect(result.isInitialSnapshot, isTrue);
      expect(result.valueChanged, isFalse);
      expect(result.hasObservedLiveChange, isFalse);

      final reading = result.reading!;
      expect(reading.panelTemperature, 41.25);
      expect(reading.ambientTemperature, 29.8);
      expect(reading.humidity, 54.0);
      expect(reading.panelVoltage, 18.4);
      expect(reading.panelCurrent, -0.25);
      expect(reading.rawPowerValue, 4.6);
      expect(reading.hasUnverifiedElectricalUnits, isTrue);
      expect(reading.calculatedPowerFromVi, isNull);
      expect(reading.effectivePowerWatts, isNull);
      expect(reading.effectivePowerKw, isNull);
    });

    test('partial put/patch child updates retain sibling sensor values and track change', () {
      final adapter = SolarMonitoringAdapter();
      final initial = adapter.applyEvent(
        path: '/',
        isInitial: true,
        data: {
          'DS18B20': {'temperature': 38.0},
          'INA226': {'voltage': 21.5, 'current': 1.2, 'power': 25.8},
          'SHT31': {'temperature': 30.0, 'humidity': 50.0},
        },
      );
      expect(initial.hasObservedLiveChange, isFalse);

      // Identical repeat does NOT mark live change.
      final repeat = adapter.applyEvent(
        path: '/DS18B20/temperature',
        data: 38.0,
      );
      expect(repeat.valueChanged, isFalse);
      expect(repeat.hasObservedLiveChange, isFalse);

      // Actual value change marks live change and keeps siblings intact.
      final updated = adapter.applyEvent(
        path: '/DS18B20/temperature',
        data: 39.4,
      );
      expect(updated.isInitialSnapshot, isFalse);
      expect(updated.valueChanged, isTrue);
      expect(updated.hasObservedLiveChange, isTrue);
      expect(updated.reading!.panelTemperature, 39.4);
      expect(updated.reading!.ambientTemperature, 30.0);
      expect(updated.reading!.humidity, 50.0);
      expect(updated.reading!.panelVoltage, 21.5);
      expect(updated.reading!.panelCurrent, 1.2);
      expect(updated.reading!.rawPowerValue, 25.8);

      // Patch inside INA226 updates only current, preserving voltage & power.
      final patched = adapter.applyEvent(
        path: '/INA226',
        isPatch: true,
        data: {'current': -0.8},
      );
      expect(patched.reading!.panelVoltage, 21.5);
      expect(patched.reading!.panelCurrent, -0.8);
      expect(patched.reading!.rawPowerValue, 25.8);
    });

    test('rejects invalid types, NaN/Infinity, out-of-range values, and DS18B20 sentinels without ambient fallback', () {
      final adapter = SolarMonitoringAdapter();

      final bad = adapter.applyEvent(
        path: '/',
        isInitial: true,
        data: {
          'DS18B20': {'temperature': -127.0},
          'SHT31': {'temperature': true, 'humidity': 150.0},
          'INA226': {
            'voltage': 'bad',
            'current': double.nan,
            'power': double.infinity,
          },
        },
      );
      expect(bad.reading, isNull);

      final resetSentinel = adapter.applyEvent(
        path: '/',
        data: {
          'DS18B20': {'temperature': 85.0},
          'SHT31': {'temperature': 31.0, 'humidity': 62.0},
          'INA226': {'voltage': 20.0, 'current': -0.4, 'power': 8.0},
        },
      );
      expect(resetSentinel.reading, isNotNull);
      expect(resetSentinel.reading!.panelTemperature, isNull);
      expect(resetSentinel.reading!.ambientTemperature, 31.0);
      expect(resetSentinel.reading!.humidity, 62.0);
      expect(resetSentinel.reading!.panelCurrent, -0.4);
    });

    test('HttpFirebaseRealtimeService.parseSolarMonitoringTree handles full root payload cleanly', () {
      final service = HttpFirebaseRealtimeService();
      final events = service.parseSolarMonitoringTree(
        '/SolarMonitoring',
        {
          'DS18B20': {'temperature': 44.5},
          'INA226': {'voltage': 12.2, 'current': 3.1, 'power': 37.82},
          'SHT31': {'temperature': 28.4, 'humidity': 48.5},
        },
        isInitial: true,
      );
      expect(events, hasLength(1));
      final ev = events.single;
      expect(ev.deviceId, 'SOLAR_001');
      expect(ev.isSolarMonitoringSnapshot, isTrue);
      expect(ev.freshnessVerified, isFalse);
      expect(ev.reading!.panelTemperature, 44.5);
      expect(ev.reading!.ambientTemperature, 28.4);
      expect(ev.reading!.humidity, 48.5);
      expect(ev.reading!.rawPowerValue, 37.82);
      service.dispose();
    });
  });

  group('Esp32Provider + UI integration', () {
    Future<({
      Esp32Provider esp32,
      SettingsProvider settings,
      CustomerAuthProvider auth,
      CleaningServicesProvider cleaning,
    })> createProviders({
      required _FakeFirebaseRealtimeService firebase,
    }) async {
      final esp32 = Esp32Provider(
        transport: _NoopEsp32Transport(),
        firebaseService: firebase,
      );
      final settings = SettingsProvider();
      final auth = CustomerAuthProvider(service: _NoopCustomerAuthService());
      final cleaning = CleaningServicesProvider(
        repository: _NoopCleaningServicesRepository(),
        allowDevelopmentSamples: false,
      );
      await esp32.load();
      await settings.load();
      await auth.load(esp32.firebaseConfig);
      return (
        esp32: esp32,
        settings: settings,
        auth: auth,
        cleaning: cleaning,
      );
    }

    Widget wrapWithProviders({
      required Esp32Provider esp32,
      required SettingsProvider settings,
      required CustomerAuthProvider auth,
      required CleaningServicesProvider cleaning,
      required Widget child,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: esp32),
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider.value(value: auth),
          ChangeNotifierProvider.value(value: cleaning),
          ChangeNotifierProvider(create: (_) => WeatherProvider(autoFetch: false)),
          ChangeNotifierProvider(create: (_) => AirQualityProvider(autoFetch: false)),
        ],
        child: MaterialApp(
          theme: AppTheme.theme,
          home: Scaffold(body: child),
        ),
      );
    }

    testWidgets(
      'initial snapshot keeps device unverified/not-live, displays Unit verification pending & INSUFFICIENT DATA, and live update promotes to LIVE DATA',
      (tester) async {
        final firebase = _FakeFirebaseRealtimeService();
        final bundle = await createProviders(firebase: firebase);

        await bundle.esp32.ingestSolarMonitoringUpdate(
          '/',
          {
            'DS18B20': {'temperature': 42.3},
            'INA226': {'voltage': 24.1, 'current': -0.35, 'power': 8.4},
            'SHT31': {'temperature': 30.2, 'humidity': 55.0},
          },
          isInitial: true,
        );

        final session = bundle.esp32.selectedSession;
        expect(session.isConnected, isFalse);
        expect(session.isFreshnessUnverified, isTrue);
        expect(session.hasVerifiedLiveUpdates, isFalse);
        expect(session.lastUpdated, isNull);

        await tester.pumpWidget(
          wrapWithProviders(
            esp32: bundle.esp32,
            settings: bundle.settings,
            auth: bundle.auth,
            cleaning: bundle.cleaning,
            child: const ReadingsScreen(),
          ),
        );
        await tester.pump();

        expect(find.byKey(const Key('freshness_unverified_banner')), findsOneWidget);
        expect(find.text('Data available — freshness unverified'), findsWidgets);
        expect(find.byKey(const Key('live_data_indicator')), findsNothing);
        expect(find.byKey(const Key('electrical_unit_verification_banner')), findsOneWidget);
        expect(find.text('Unit verification pending'), findsWidgets);
        expect(find.text('ESP32 SHT31 Sensor'), findsOneWidget);
        expect(find.text('42.3 °C'), findsOneWidget);
        expect(find.text('30.2'), findsOneWidget);
        expect(find.text(' °C'), findsOneWidget);
        expect(find.text('55.0'), findsOneWidget);
        expect(find.text(' %'), findsOneWidget);
        expect(find.text('-0.35'), findsOneWidget);
        expect(find.text('Unavailable'), findsWidgets);

        // Overview shows INSUFFICIENT DATA and disabled voltage chart when unverified.
        await tester.pumpWidget(
          wrapWithProviders(
            esp32: bundle.esp32,
            settings: bundle.settings,
            auth: bundle.auth,
            cleaning: bundle.cleaning,
            child: const OverviewScreen(),
          ),
        );
        await tester.pump();

        expect(find.text('INSUFFICIENT DATA'), findsOneWidget);
        expect(find.byKey(const Key('voltage_chart_empty_state')), findsOneWidget);
        expect(
          find.textContaining('Unit verification pending'),
          findsWidgets,
        );
        expect(find.byKey(const Key('live_data_indicator')), findsNothing);

        // Now simulate a genuine value change from the live stream.
        await bundle.esp32.ingestSolarMonitoringUpdate(
          '/DS18B20/temperature',
          43.1,
        );
        await tester.pump();

        expect(bundle.esp32.isConnected, isTrue);
        expect(bundle.esp32.selectedSession.hasVerifiedLiveUpdates, isTrue);
        expect(find.byKey(const Key('live_data_indicator')), findsOneWidget);
        expect(find.text('LIVE DATA'), findsOneWidget);
        expect(find.byKey(const Key('freshness_unverified_banner')), findsNothing);
        // Even when live, unverified INA226 keeps cleaning evaluation INSUFFICIENT DATA.
        expect(find.text('INSUFFICIENT DATA'), findsOneWidget);

        bundle.esp32.dispose();
      },
    );

    testWidgets('surfaces SSE permission error in firebase_error_banner', (tester) async {
      final firebase = _FakeFirebaseRealtimeService()
        ..solarStartErrorCode = 'permission-denied'
        ..solarStartErrorMessage =
            'Firebase Security Rules denied read access to /SolarMonitoring.';
      final bundle = await createProviders(firebase: firebase);

      await bundle.esp32.startFirebaseLiveStream();

      await tester.pumpWidget(
        wrapWithProviders(
          esp32: bundle.esp32,
          settings: bundle.settings,
          auth: bundle.auth,
          cleaning: bundle.cleaning,
          child: const ReadingsScreen(),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('firebase_error_banner')), findsOneWidget);
      expect(
        find.text('Firebase Security Rules denied read access to /SolarMonitoring.'),
        findsOneWidget,
      );

      bundle.esp32.dispose();
    });

    testWidgets(
      'authenticated customer without SOLAR_001 ownership sees blocked notice and no telemetry',
      (tester) async {
        final firebase = _FakeFirebaseRealtimeService();
        final bundle = await createProviders(firebase: firebase);

        await bundle.esp32.updateFirebaseConfig(
          const FirebaseProjectConfig(
            mode: TelemetryConnectionMode.firebaseRealtimeDb,
          ),
        );

        // Bind an authenticated customer who owns no devices (no SOLAR_001).
        await bundle.esp32.bindAuthenticatedCustomer(
          session: FirebaseAuthSession(
            uid: 'cust_other',
            email: 'other@example.com',
            idToken: 'tok_other',
            refreshToken: 'ref_other',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
            emailVerified: true,
          ),
          ownedDevices: const [],
        );

        await bundle.esp32.startFirebaseLiveStream();
        await bundle.esp32.ingestSolarMonitoringUpdate(
          '/',
          {
            'DS18B20': {'temperature': 45.0},
            'SHT31': {'temperature': 30.0, 'humidity': 50.0},
          },
          isInitial: true,
        );

        expect(bundle.esp32.ownershipBlockedNotice, isNotNull);
        expect(bundle.esp32.currentReading, isNull);
        expect(firebase.startSolarCalls, 0);

        await tester.pumpWidget(
          wrapWithProviders(
            esp32: bundle.esp32,
            settings: bundle.settings,
            auth: bundle.auth,
            cleaning: bundle.cleaning,
            child: const ReadingsScreen(),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('ownership_blocked_banner')), findsOneWidget);

        await tester.pumpWidget(
          wrapWithProviders(
            esp32: bundle.esp32,
            settings: bundle.settings,
            auth: bundle.auth,
            cleaning: bundle.cleaning,
            child: const ProfileScreen(embedded: true),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const Key('profile_ownership_blocked_notice')),
          findsOneWidget,
        );

        bundle.esp32.dispose();
      },
    );

    test(
      'HttpFirebaseRealtimeService follows 307 SSE redirect with Accept: text/event-stream preserved',
      () async {
        await HttpOverrides.runWithHttpOverrides(() async {
          final targetServer =
              await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final redirectServer =
              await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          String? receivedAcceptHeader;

          var redirectHit = false;
          var targetHit = false;

          targetServer.listen((HttpRequest req) async {
            targetHit = true;
            receivedAcceptHeader = req.headers.value(HttpHeaders.acceptHeader);
            req.response.statusCode = HttpStatus.ok;
            req.response.bufferOutput = false;
            req.response.headers.contentType =
                ContentType('text', 'event-stream', charset: 'utf-8');
            req.response.write(
              'event: put\n'
              'data: ${jsonEncode({
                'path': '/',
                'data': {
                  'DS18B20': {'temperature': 26.1875},
                  'INA226': {'current': 0.04967, 'power': 0, 'voltage': 0},
                  'SHT31': {'humidity': 55.74, 'temperature': 26.19},
                },
              })}\n\n',
            );
            await req.response.flush();
          });

          redirectServer.listen((HttpRequest req) async {
            redirectHit = true;
            req.response.statusCode = HttpStatus.temporaryRedirect;
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${targetServer.port}/SolarMonitoring.json',
            );
            await req.response.close();
          });

          final service = HttpFirebaseRealtimeService();
          final events = <FirebaseDeviceEvent>[];
          final sub = service.deviceStream.listen(events.add);

          await service.debugStartSolarMonitoringStreamAtUri(
            Uri.parse(
              'http://127.0.0.1:${redirectServer.port}/SolarMonitoring.json',
            ),
          );

          expect(redirectHit, isTrue);
          expect(targetHit, isTrue);

          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (events.isEmpty && DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          expect(events, isNotEmpty);
          final event = events.first;
          expect(receivedAcceptHeader, contains('text/event-stream'));
          expect(event.deviceId, 'SOLAR_001');
          expect(event.isSolarMonitoringSnapshot, isTrue);
          expect(event.reading!.panelTemperature, 26.1875);
          expect(event.reading!.ambientTemperature, 26.19);
          expect(event.reading!.humidity, 55.74);
          expect(event.reading!.panelCurrent, 0.04967);
          expect(event.reading!.panelVoltage, 0);
          expect(event.reading!.rawPowerValue, 0);

          await sub.cancel();
          await service.stopSolarMonitoringStream();
          service.dispose();
          await redirectServer.close(force: true);
          await targetServer.close(force: true);
        }, _PassthroughHttpOverrides());
      },
    );

    test(
      'refresh() in firebaseRealtimeDb mode reconnects Firebase stream and autoStartStream starts on save',
      () async {
        final firebase = _FakeFirebaseRealtimeService()
          ..solarStartErrorCode = 'permission-denied'
          ..solarStartErrorMessage = 'Permission denied';
        final bundle = await createProviders(firebase: firebase);

        await bundle.esp32.updateFirebaseConfig(
          const FirebaseProjectConfig(
            mode: TelemetryConnectionMode.firebaseRealtimeDb,
          ),
          autoStartStream: true,
        );
        // Allow unawaited startFirebaseLiveStream() microtask to complete.
        await Future<void>.delayed(Duration.zero);
        expect(firebase.startSolarCalls, 1);
        expect(bundle.esp32.lastError, 'Permission denied');

        // Simulate clearing the external blocker and hitting Refresh in Firebase mode.
        firebase.solarStartErrorMessage = null;
        await bundle.esp32.refresh();
        expect(firebase.startSolarCalls, 2);
        expect(firebase.isSolarMonitoringStreaming, isTrue);
        expect(bundle.esp32.lastError, isNull);

        bundle.esp32.dispose();
      },
    );
  });
}
