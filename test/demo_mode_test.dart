import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/app_providers.dart';
import 'package:pristine_helio/main.dart';
import 'package:pristine_helio/models/data_source_mode.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/demo_data_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/services/demo_data_generator.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:pristine_helio/services/sensor_history_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopTransport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Offline in Demo Mode test.',
    );
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    return ConnectionTestResult(
      status: ConnectionDiagnosticStatus.unknownError,
      isSuccess: false,
      title: 'Offline',
      message: 'Offline in test.',
      testedAt: DateTime.now(),
    );
  }

  @override
  void close() {}
}

class _CountingFirebaseService implements FirebaseRealtimeService {
  int startCalls = 0;
  int upsertCalls = 0;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => const Stream.empty();

  @override
  bool get isStreaming => false;

  @override
  bool get isSolarMonitoringStreaming => false;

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

  @override
  Future<List<FirebaseDeviceEvent>> fetchAllDevices({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async =>
      const [];

  @override
  Future<List<SensorReading>> fetchDeviceHistory({
    required FirebaseProjectConfig config,
    required String idToken,
    required String deviceId,
    int limitToLast = 500,
  }) async =>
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
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startCalls++;
  }

  @override
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startCalls++;
  }

  @override
  Future<void> stopRealtimeStream() async {}

  @override
  Future<void> stopSolarMonitoringStream() async {}

  @override
  Future<void> upsertDeviceMetadata({
    required FirebaseProjectConfig config,
    required String idToken,
    required Esp32Device device,
  }) async {
    upsertCalls++;
  }

  @override
  void dispose() {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Phase 1 — DataSourceMode & DemoDataProvider isolation', () {
    test('DemoDataGenerator is deterministic and marks every reading simulated', () {
      const gen = DemoDataGenerator(ratedCapacityKwp: 5.0);
      final midday = DateTime(2026, 6, 15, 12, 30);
      final midnight = DateTime(2026, 6, 15, 0, 30);

      final r1 = gen.generate(midday, now: midday);
      final r2 = gen.generate(midday, now: midday);
      expect(r1.isSimulated, isTrue);
      expect(r1.panelVoltage, r2.panelVoltage);
      expect(r1.effectivePowerWatts, greaterThan(1000));
      expect(r1.solarIrradianceWm2, greaterThan(500));
      expect(r1.batteryVoltage, isNotNull);
      expect(r1.batteryPercentage, isNotNull);

      final night = gen.generate(midnight, now: midday);
      expect(night.isSimulated, isTrue);
      expect(night.solarIrradianceWm2, 0.0);
      expect(night.effectivePowerWatts, 0.0);
      expect(night.panelVoltage, 0.0);

      final history = gen.generateHistory(midday);
      expect(history.length, greaterThan(900));
      expect(history.every((r) => r.isSimulated), isTrue);
    });

    test('Persistent SensorHistoryStore rejects simulated readings', () async {
      final persistent = SensorHistoryStore(deviceId: 'SOLAR_001');
      final sim = DemoDataGenerator().generate(DateTime(2026, 6, 15, 12, 0));
      await persistent.append(sim);
      expect(persistent.records, isEmpty);

      final merged = await persistent.mergeCloudReadings([sim]);
      expect(merged, 0);
      expect(persistent.records, isEmpty);

      final memoryOnly = SensorHistoryStore(
        deviceId: Esp32Provider.demoDeviceId,
        persistent: false,
      );
      await memoryOnly.append(sim);
      expect(memoryOnly.records, hasLength(1));
    });

    test('Esp32Provider defaults to realHardware, switches safely to demo without Firebase writes, and restores real sessions', () async {
      final firebase = _CountingFirebaseService();
      var tickCount = 0;
      final demo = DemoDataProvider(
        tickInterval: const Duration(milliseconds: 50),
        clock: () => DateTime(2026, 6, 15, 12, 0, tickCount++),
      );
      final esp32 = Esp32Provider(
        transport: _NoopTransport(),
        firebaseService: firebase,
        demoDataProvider: demo,
      );
      await esp32.load();

      expect(esp32.dataSourceMode, DataSourceMode.realHardware);
      expect(esp32.isDemoMode, isFalse);
      expect(esp32.selectedDeviceId, Esp32Provider.primaryDefaultDeviceId);

      await esp32.setDataSourceMode(DataSourceMode.demo);
      expect(esp32.dataSourceMode, DataSourceMode.demo);
      expect(esp32.isDemoMode, isTrue);
      expect(esp32.selectedDeviceId, Esp32Provider.demoDeviceId);
      expect(esp32.currentReading?.isSimulated, isTrue);
      expect(esp32.selectedSession.hasVerifiedLiveUpdates, isFalse);
      expect(esp32.history, isNotEmpty);

      final firstTs = esp32.currentReading!.receivedAt;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(
        esp32.currentReading!.receivedAt.isAfter(firstTs),
        isTrue,
      );

      // Firebase writes/syncs must be blocked while Demo Mode is active.
      await expectLater(
        esp32.syncDevicesToFirebase(),
        throwsA(isA<FirebaseServiceException>()),
      );
      await expectLater(
        esp32.addDevice(name: 'Forbidden', ipAddress: '192.168.1.50'),
        throwsA(isA<Esp32Exception>()),
      );
      expect(firebase.upsertCalls, 0);
      expect(firebase.startCalls, 0);

      // Switching back restores realHardware mode and original SOLAR_001 session.
      await esp32.setDataSourceMode(DataSourceMode.realHardware);
      expect(esp32.isDemoMode, isFalse);
      expect(esp32.selectedDeviceId, Esp32Provider.primaryDefaultDeviceId);
      expect(esp32.currentReading, isNull);
      expect(esp32.history, isEmpty);

      esp32.dispose();
    });

    testWidgets('UI cleanly switches between HARDWARE and DEMO DATA with persistent badges and source tags', (tester) async {
      await tester.pumpWidget(
        AppProviders(
          esp32Transport: _NoopTransport(),
          autoLoadAuth: false,
          autoFetchEnvironmental: false,
          child: const PristineHelioApp(requireAuthGate: false),
        ),
      );
      for (var i = 0; i < 82; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Default mode is HARDWARE with zero DEMO banners.
      expect(find.byKey(const Key('data_source_chip')), findsOneWidget);
      expect(find.text('HARDWARE'), findsOneWidget);
      expect(find.byKey(const Key('demo_data_banner')), findsNothing);
      expect(find.text('Source: real hardware'), findsWidgets);

      // Switch to Demo data from the header chip.
      await tester.tap(find.byKey(const Key('data_source_chip')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('data_source_option_demo')));
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('DEMO DATA'), findsWidgets);
      expect(find.byKey(const Key('demo_data_banner')), findsOneWidget);
      expect(find.text('Source: DEMO (simulated)'), findsWidgets);
      expect(find.textContaining('Demo Device (simulated)'), findsOneWidget);

      // Readings screen also displays persistent DEMO DATA banner and tags.
      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('demo_data_banner')), findsOneWidget);
      expect(find.text('Source: DEMO (simulated)'), findsWidgets);

      // Return to real data from the banner action.
      await tester.tap(find.byKey(const Key('demo_banner_exit_button')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('HARDWARE'), findsOneWidget);
      expect(find.byKey(const Key('demo_data_banner')), findsNothing);
      expect(find.text('Source: real hardware'), findsWidgets);

      // Profile tab also exposes segmented Data Source selector.
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.ensureVisible(find.byKey(const Key('data_source_card')));
      await tester.pump();
      expect(find.byKey(const Key('data_source_card')), findsOneWidget);
      await tester.tap(find.text('Demo data'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('DEMO DATA'), findsOneWidget);

      final ctx = tester.element(find.byKey(const Key('data_source_card')));
      await ctx.read<Esp32Provider>().setDataSourceMode(DataSourceMode.realHardware);
      await tester.pump();
    });
  });
}
