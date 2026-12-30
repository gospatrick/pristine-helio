import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/app_providers.dart';
import 'package:pristine_helio/core/theme.dart';
import 'package:pristine_helio/main.dart';
import 'package:pristine_helio/models/cleaning_service_provider.dart';
import 'package:pristine_helio/models/customer_profile.dart';
import 'package:pristine_helio/models/daily_readings.dart';
import 'package:pristine_helio/models/dashboard_options.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/models/weekly_metric.dart';
import 'package:pristine_helio/providers/cleaning_services_provider.dart';
import 'package:pristine_helio/providers/dashboard_config_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/providers/settings_provider.dart';
import 'package:pristine_helio/screens/analytics_screen.dart';
import 'package:pristine_helio/screens/customer_login_screen.dart';
import 'package:pristine_helio/services/cleaning_services_repository.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:pristine_helio/widgets/cleaning_recommendation_card.dart';
import 'package:pristine_helio/widgets/pristine_brand_mark.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEsp32Transport implements Esp32Transport {
  SensorReading? nextReading;
  Esp32Exception? nextError;
  final Map<String, SensorReading> readingsByHost = <String, SensorReading>{};
  final Map<String, Esp32Exception> errorsByHost = <String, Esp32Exception>{};
  Completer<SensorReading>? pendingCompleter;
  int calls = 0;

  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    calls += 1;
    if (pendingCompleter != null) {
      return pendingCompleter!.future;
    }
    final host = config.ipAddress.trim();
    if (errorsByHost.containsKey(host)) {
      throw errorsByHost[host]!;
    }
    if (readingsByHost.containsKey(host)) {
      return readingsByHost[host]!;
    }
    if (nextError != null) {
      throw nextError!;
    }
    final reading = nextReading;
    if (reading == null) {
      throw const Esp32Exception(
        Esp32ErrorType.network,
        'Fake transport: ESP32 unreachable.',
      );
    }
    return reading;
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    final testedAt = DateTime.now();
    try {
      final reading = await fetchReading(config);
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.success,
        isSuccess: true,
        title: 'Connection Successful',
        message: 'Mock ESP32 connection verified.',
        latency: const Duration(milliseconds: 15),
        reading: reading,
        endpoint: config.buildUri(),
        testedAt: testedAt,
      );
    } on Esp32Exception catch (e) {
      return ConnectionTestResult(
        status: e.type == Esp32ErrorType.noRouteToHost
            ? ConnectionDiagnosticStatus.noRouteToHost
            : (e.type == Esp32ErrorType.timeout
                ? ConnectionDiagnosticStatus.timeout
                : ConnectionDiagnosticStatus.unknownError),
        isSuccess: false,
        title: 'Test Failed',
        message: e.message,
        suggestion: e.suggestion,
        endpoint: config.buildUri(),
        testedAt: testedAt,
      );
    }
  }

  @override
  void close() {}
}

Widget _testApp({
  _FakeEsp32Transport? transport,
  Duration? pollInterval,
  CleaningServicesRepository? cleaningServicesRepository,
  bool? allowSampleCleaningProviders,
}) =>
    AppProviders(
      esp32Transport: transport ?? _FakeEsp32Transport(),
      cleaningServicesRepository: cleaningServicesRepository,
      allowSampleCleaningProviders: allowSampleCleaningProviders,
      esp32PollInterval: pollInterval,
      autoLoadAuth: false,
      autoFetchEnvironmental: false,
      child: const PristineHelioApp(requireAuthGate: false),
    );

Future<void> _pumpAnimated(
  WidgetTester tester, [
  Duration duration = const Duration(milliseconds: 500),
]) async {
  await tester.pump();
  const step = Duration(milliseconds: 100);
  var remaining = duration;
  while (remaining > Duration.zero) {
    final delta = remaining > step ? step : remaining;
    await tester.pump(delta);
    remaining -= delta;
  }
}

Future<void> _pumpPastSplash(WidgetTester tester) async {
  // Completes the 5000ms continuous sunrise sequence + 500ms freeze +
  // 700ms unified slide-down exit = 6200ms total.
  await _pumpAnimated(tester, const Duration(milliseconds: 6600));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('AppTheme defines the approved blue, sky, yellow, white, and sage palette', () {
    expect(AppTheme.primaryDarkBlue, const Color(0xFF102A43));
    expect(AppTheme.secondaryBlue, const Color(0xFF34516D));
    expect(AppTheme.daylightBlue, const Color(0xFF87CEEB));
    expect(AppTheme.lightSkyBlue, const Color(0xFFB8E3F5));
    expect(AppTheme.veryLightSky, const Color(0xFFEAF7FF));
    expect(AppTheme.sunriseYellow, const Color(0xFFFFD43B));
    expect(AppTheme.pureWhite, const Color(0xFFFFFFFF));
    expect(AppTheme.sageGrey, const Color(0xFFA5A79B));
    expect(AppTheme.bgDeep, const Color(0xFFEAF7FF));
    expect(AppTheme.bgCard, const Color(0xFFFFFFFF));
    expect(AppTheme.textPrimary, const Color(0xFF102A43));
    expect(AppTheme.textSecond, const Color(0xFF34516D));
    expect(AppTheme.divider, const Color(0xFFC5E1F2));
    expect(AppTheme.accentSolar, AppTheme.sunriseYellow);
    expect(AppTheme.accentAmber, AppTheme.secondaryBlue);
    expect(AppTheme.accentOrange, AppTheme.secondaryBlue);
    expect(AppTheme.accentRed, isNot(const Color(0xFF590907)));
  });

  testWidgets(
    'Overview, Readings, Profile, and Services 4-tab navigation renders offline/unavailable states cleanly with zero demo data',
    (WidgetTester tester) async {
      await tester.pumpWidget(_testApp());
      await _pumpPastSplash(tester);

      expect(find.text('Pristine'), findsOneWidget);
      expect(find.byKey(const Key('header_date_time')), findsOneWidget);
      expect(find.byKey(const Key('cleaning_status_card')), findsOneWidget);
      expect(find.text('INSUFFICIENT DATA'), findsOneWidget);
      expect(find.byKey(const Key('solar_voltage_chart_card')), findsOneWidget);
      expect(find.byKey(const Key('voltage_chart_empty_state')), findsOneWidget);

      // Demo Mode banners, badges, and fabricated demo readings must never appear
      expect(find.text('DEMO'), findsNothing);
      expect(find.textContaining('DEMO DATA'), findsNothing);
      expect(find.text('3.47'), findsNothing);
      expect(find.text('51.8 V'), findsNothing);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      expect(navBar, findsOneWidget);
      for (final label in const ['Overview', 'Readings', 'Air Quality', 'Profile', 'Services']) {
        expect(find.descendant(of: navBar, matching: find.text(label)), findsOneWidget);
      }
      for (final removed in const ['Dashboard', 'Battery', 'Analytics', 'Maintenance', 'Devices', 'More']) {
        expect(find.descendant(of: navBar, matching: find.text(removed)), findsNothing);
      }

      // Navigate to Services directly and verify marketplace header & development sample disclaimer
      await tester.tap(find.descendant(of: navBar, matching: find.text('Services')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Solar Cleaning Services'), findsOneWidget);
      expect(find.text('Find professional solar panel cleaning providers.'), findsOneWidget);
      expect(find.byKey(const Key('services_sample_mode_banner')), findsOneWidget);

      // Navigate to Readings and verify Weather, Solar Electrical, and Panel Temperature cards
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('weather_monitoring_card')), findsOneWidget);
      expect(find.byKey(const Key('solar_efficiency_card')), findsOneWidget);
      expect(find.byKey(const Key('panel_temperature_card')), findsOneWidget);
      expect(find.text('Unavailable'), findsWidgets);

      // Navigate to Profile and open Manage Devices -> Devices screen
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('profile_account_card')), findsOneWidget);
      expect(find.byKey(const Key('profile_devices_section')), findsOneWidget);

      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);
      expect(find.text('ESP32 WI-FI CONNECTION'), findsOneWidget);
      expect(find.text('http://10.49.238.173:80/api/sensors'), findsOneWidget);
      expect(find.byKey(const Key('configure_esp32_button')), findsOneWidget);

      await tester.pageBack();
      await _pumpAnimated(tester);

      // Return to Overview and verify header menu shows Sign In + Settings when signed out
      await tester.tap(find.descendant(of: navBar, matching: find.text('Overview')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('header_account_menu')));
      await _pumpAnimated(tester);
      expect(find.text('Sign In'), findsOneWidget);
      expect(find.text('Log Out'), findsNothing);
      expect(find.text('Settings'), findsOneWidget);
      await tester.tap(find.text('Settings'));
      await _pumpAnimated(tester);
      expect(find.text('Widget Visibility Preferences'), findsOneWidget);
    },
  );

  testWidgets(
    'App survives a zero-size initial layout frame without throwing',
    (WidgetTester tester) async {
      await tester.pumpWidget(SizedBox.shrink(child: _testApp()));
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Profile tab opens directly and site Profile edits persist',
    (WidgetTester tester) async {
      await tester.pumpWidget(_testApp());
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);

      expect(find.byKey(const Key('profile_account_card')), findsOneWidget);

      await tester.tap(find.byKey(const Key('edit_profile_button')));
      await _pumpAnimated(tester);

      await tester.enterText(find.byKey(const Key('profile_name_field')), 'Kiran Rao');
      await tester.enterText(find.byKey(const Key('profile_location_field')), 'Mysuru, KA');
      await tester.tap(find.byKey(const Key('save_profile_button')));
      await _pumpAnimated(tester);

      expect(find.text('Kiran Rao'), findsWidgets);
      expect(find.text('Mysuru, KA'), findsOneWidget);
    },
  );

  testWidgets(
    'Compact phone viewport (390x844) renders 4-tab bottom bar cleanly with live local date/time',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_testApp());
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      expect(navBar, findsOneWidget);
      expect(find.byKey(const Key('pristine_nav_rail')), findsNothing);
      for (final label in const ['Overview', 'Readings', 'Air Quality', 'Profile', 'Services']) {
        expect(find.descendant(of: navBar, matching: find.text(label)), findsOneWidget);
      }

      // Advance 2 seconds to verify live header clock updates without errors
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const Key('header_date_time')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test('DashboardConfigProvider toggles, reorders, persists, and restores defaults', () async {
    final config = DashboardConfigProvider();
    await config.load();

    expect(config.visibleWidgets, DashboardWidgetType.values);
    expect(config.enabledMetrics, LiveMetric.values);

    await config.setWidgetEnabled(DashboardWidgetType.cleaning, false);
    await config.setMetricEnabled(LiveMetric.humidity, false);
    await config.reorder(0, 3);

    expect(config.isWidgetEnabled(DashboardWidgetType.cleaning), isFalse);
    expect(config.isMetricEnabled(LiveMetric.humidity), isFalse);
    expect(config.order[2], DashboardWidgetType.systemOverview);

    final reloaded = DashboardConfigProvider();
    await reloaded.load();
    expect(reloaded.isWidgetEnabled(DashboardWidgetType.cleaning), isFalse);
    expect(reloaded.isMetricEnabled(LiveMetric.humidity), isFalse);
    expect(reloaded.order[2], DashboardWidgetType.systemOverview);

    await reloaded.restoreDefaults();
    expect(reloaded.visibleWidgets, DashboardWidgetType.values);
    expect(reloaded.enabledMetrics, LiveMetric.values);
  });

  test('DailyReadings computes averages while excluding null missing samples', () {
    final day1 = DailyReadings(
      date: DateTime(2026, 11, 24),
      samples: {
        WeeklyMetric.voltage: [380.0, null, 390.0],
        WeeklyMetric.humidity: [null, null],
      },
    );
    final day2 = DailyReadings(
      date: DateTime(2026, 11, 25),
      samples: {
        WeeklyMetric.voltage: [375.0],
        WeeklyMetric.humidity: [null],
      },
    );

    expect(day1.average(WeeklyMetric.voltage), closeTo(385.0, 0.001));
    expect(day1.sampleCount(WeeklyMetric.voltage), 2);
    expect(day1.average(WeeklyMetric.humidity), isNull);

    expect(
      DailyReadings.periodAverage([day1, day2], WeeklyMetric.voltage),
      closeTo(380.0, 0.001),
    );
    expect(
      DailyReadings.periodAverage([day1, day2], WeeklyMetric.humidity),
      isNull,
    );
  });

  test('SensorReading.fromJson supports partial ESP32 DHT11 JSON, unit conversion, and validation', () {
    final dht = SensorReading.fromJson({'temperature': 28.2, 'humidity': 63.0});
    expect(dht.ambientTemperature, 28.2);
    expect(dht.humidity, 63.0);
    expect(dht.panelVoltage, isNull);
    expect(dht.panelCurrent, isNull);
    expect(dht.panelPower, isNull);
    expect(dht.dailyEnergy, isNull);
    expect(dht.batteryVoltage, isNull);
    expect(dht.batteryPercentage, isNull);
    expect(dht.activeChannelCount, 2);

    final converted = SensorReading.fromJson({
      'panel_voltage': 385.0,
      'panel_current': 9.0,
      'panel_power': 3470,
      'power_unit': 'W',
      'daily_energy': 18240,
      'energy_unit': 'Wh',
      'temperature': 29.0,
      'humidity': 60,
    });
    expect(converted.panelPower, closeTo(3.47, 0.0001));
    expect(converted.dailyEnergy, closeTo(18.24, 0.0001));

    expect(() => SensorReading.fromJson({}), throwsFormatException);
    expect(
      () => SensorReading.fromJson({'temperature': 'hot'}),
      throwsFormatException,
    );
    expect(
      () => SensorReading.fromJson({'humidity': 130}),
      throwsFormatException,
    );
  });

  test('Hourly chart label helpers pick readable intervals and compact labels', () {
    expect(hourlyChartLabelStep(360), 3);
    expect(hourlyChartLabelStep(300), 4);
    expect(hourlyChartLabelStep(240), 6);
    expect(formatHourlyChartLabel(0), '00:00');
    expect(formatHourlyChartLabel(3), '03:00');
    expect(formatHourlyChartLabel(21), '21:00');
  });

  test('SettingsProvider persists preferences, profile, and maintenance history', () async {
    final settings = SettingsProvider();
    await settings.load();
    expect(settings.notificationsEnabled, isTrue);
    expect(settings.useMetricUnits, isTrue);
    expect(settings.maintenanceRecords, isEmpty);

    await settings.toggleNotifications();
    await settings.toggleUnits();
    await settings.updateProfile(
      const CustomerProfile(
        name: 'Asha Nair',
        phone: '+91 90000 11111',
        email: 'asha@example.com',
        location: 'Kochi, KL',
        capacityKwp: 6.5,
        panelCount: 18,
        installDate: '12 Mar 2026',
      ),
    );
    await settings.logMaintenance(
      action: 'Panel Cleaning',
      notes: 'Cleaned morning dew and dust',
      timestamp: DateTime(2026, 11, 20, 8, 30),
    );

    final reloaded = SettingsProvider();
    await reloaded.load();
    expect(reloaded.notificationsEnabled, isFalse);
    expect(reloaded.useMetricUnits, isFalse);
    expect(reloaded.profile.name, 'Asha Nair');
    expect(reloaded.capacityKwp, 6.5);
    expect(reloaded.maintenanceRecords.length, 1);
    expect(reloaded.latestMaintenanceRecord?.action, 'Panel Cleaning');
    expect(
      reloaded.daysSinceLastCleaning(now: DateTime(2026, 11, 27, 10, 0)),
      7,
    );
  });

  test('Esp32Provider persists historical readings, handles failure/reconnection, and clears history', () async {
    final transport = _FakeEsp32Transport();
    final provider = Esp32Provider(
      transport: transport,
      pollInterval: const Duration(milliseconds: 60),
      baseReconnectDelay: const Duration(milliseconds: 30),
    );
    addTearDown(provider.dispose);

    await provider.load();
    expect(provider.selectedDevice.endpointUrl, 'http://10.49.238.173:80/api/sensors');
    expect(provider.hasLiveReading, isFalse);
    expect(provider.history, isEmpty);

    // Initial failure schedules reconnect without inventing readings
    transport.nextError = const Esp32Exception(
      Esp32ErrorType.timeout,
      'Timed out connecting to 10.49.238.173:80.',
    );
    await provider.connect();
    expect(provider.status, Esp32ConnectionStatus.reconnecting);
    expect(provider.currentReading, isNull);

    // Reconnection succeeds and persists reading to history
    transport.nextError = null;
    transport.nextReading = SensorReading.fromJson(
      {'temperature': 28.2, 'humidity': 63.0},
      receivedAt: DateTime(2026, 11, 27, 11, 0, 0),
    );
    await Future<void>.delayed(const Duration(milliseconds: 90));

    expect(provider.isConnected, isTrue);
    expect(provider.currentReading?.ambientTemperature, 28.2);
    expect(provider.history.isNotEmpty, isTrue);

    // Verify persisted history reloads into a fresh provider instance
    final reloaded = Esp32Provider(transport: _FakeEsp32Transport());
    addTearDown(reloaded.dispose);
    await reloaded.load();
    expect(reloaded.history.isNotEmpty, isTrue);
    expect(reloaded.history.first.ambientTemperature, 28.2);

    await reloaded.clearHistory();
    expect(reloaded.history, isEmpty);
  });

  testWidgets(
    'Live ESP32 polling, manual Refresh loading indicator, preserved readings on error, and Disconnect',
    (WidgetTester tester) async {
      final t1 = DateTime(2026, 11, 27, 11, 10, 0);
      final t2 = DateTime(2026, 11, 27, 11, 10, 4);
      final t3 = DateTime(2026, 11, 27, 11, 10, 8);

      final transport = _FakeEsp32Transport()
        ..nextReading = SensorReading.fromJson(
          jsonDecode('{"temperature":28.2,"humidity":63.0}')
              as Map<String, dynamic>,
          receivedAt: t1,
        );

      await tester.pumpWidget(
        _testApp(
          transport: transport,
          pollInterval: const Duration(seconds: 4),
        ),
      );
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));

      // 1. Navigate to Profile -> Manage Devices, connect and verify live reading on Readings
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);
      await tester.ensureVisible(
        find.byKey(const Key('toggle_esp32_connection_button')),
      );
      await tester.tap(find.byKey(const Key('toggle_esp32_connection_button')));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.pageBack();
      await _pumpAnimated(tester);
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await _pumpAnimated(tester);

      expect(find.text('Live'), findsWidgets);
      expect(find.text('28.2'), findsWidgets);
      expect(find.text('63.0'), findsWidgets);
      expect(find.textContaining('11:10:00'), findsWidgets);
      expect(find.text('Unavailable'), findsWidgets);

      // 2. Automatic 4s poll updates reading
      transport.nextReading = SensorReading.fromJson(
        jsonDecode('{"temperature":29.1,"humidity":61.5}')
            as Map<String, dynamic>,
        receivedAt: t2,
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('29.1'), findsWidgets);
      expect(find.text('61.5'), findsWidgets);
      expect(find.text('28.2'), findsNothing);
      expect(find.textContaining('11:10:04'), findsWidgets);

      // 3. Manual Refresh on Devices shows loading spinner and updates reading
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      final completer = Completer<SensorReading>();
      transport.pendingCompleter = completer;
      await tester.ensureVisible(
        find.byKey(const Key('manual_refresh_esp32_button')),
      );
      await tester.tap(find.byKey(const Key('manual_refresh_esp32_button')));
      await tester.pump();
      expect(find.byKey(const Key('devices_refresh_loading')), findsOneWidget);

      transport.pendingCompleter = null;
      completer.complete(
        SensorReading.fromJson(
          {'temperature': 30.4, 'humidity': 58.2},
          receivedAt: t3,
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('30.4 °C'), findsWidgets);
      expect(find.text('58.2 %'), findsWidgets);

      // 4. Failed refresh on Overview preserves last reading & timestamp
      await tester.pageBack();
      await _pumpAnimated(tester);
      await tester.tap(find.descendant(of: navBar, matching: find.text('Overview')));
      await _pumpAnimated(tester);

      transport.nextError = const Esp32Exception(
        Esp32ErrorType.timeout,
        'Timed out connecting to 10.49.238.173:80.',
      );
      await tester.tap(find.byKey(const Key('overview_refresh_button')));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await _pumpAnimated(tester);
      expect(find.text('30.4'), findsWidgets);
      expect(find.text('58.2'), findsWidgets);
      expect(find.textContaining('11:10:08'), findsWidgets);

      // 5. Disconnect cancels polling cleanly
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      final callsBeforeDisconnect = transport.calls;
      await tester.ensureVisible(
        find.byKey(const Key('toggle_esp32_connection_button')),
      );
      await tester.tap(find.byKey(const Key('toggle_esp32_connection_button')));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Offline'), findsWidgets);
      await tester.pump(const Duration(seconds: 12));
      expect(transport.calls, callsBeforeDisconnect);
    },
  );

  testWidgets(
    'Windows desktop viewport (1280x800) renders 4-tab NavigationRail and F5 keyboard refresh',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final transport = _FakeEsp32Transport()
        ..nextReading = SensorReading.fromJson(
          {'temperature': 27.5, 'humidity': 62.0},
          receivedAt: DateTime(2026, 11, 27, 12, 30, 0),
        );

      await tester.pumpWidget(
        _testApp(
          transport: transport,
          pollInterval: const Duration(seconds: 60),
        ),
      );
      await _pumpPastSplash(tester);

      final navRail = find.byKey(const Key('pristine_nav_rail'));
      expect(navRail, findsOneWidget);
      expect(find.byKey(const Key('pristine_nav_bar')), findsNothing);
      for (final label in const ['Overview', 'Readings', 'Air Quality', 'Profile', 'Services']) {
        expect(find.descendant(of: navRail, matching: find.text(label)), findsOneWidget);
      }

      // Press F5 shortcut on desktop to connect / refresh ESP32 telemetry
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump(const Duration(milliseconds: 100));
      expect(transport.calls, 1);

      await tester.tap(find.descendant(of: navRail, matching: find.text('Readings')));
      await _pumpAnimated(tester);
      expect(find.text('Live'), findsWidgets);
      expect(find.text('27.5'), findsWidgets);
      expect(find.text('62.0'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Product branding presents Pristine animated solar splash screen, header menu Settings, privacy notice, and zero Flutter/debug strings',
    (WidgetTester tester) async {
      double titleOpacity() {
        final title = find.byKey(const Key('splash_brand_title'));
        final opacity = find.ancestor(of: title, matching: find.byType(Opacity)).first;
        return tester.widget<Opacity>(opacity).opacity;
      }

      double subtitleOpacity() {
        final sub = find.byKey(const Key('splash_brand_subtitle'));
        final opacity = find.ancestor(of: sub, matching: find.byType(Opacity)).first;
        return tester.widget<Opacity>(opacity).opacity;
      }

      double loaderOpacity() {
        final loader = find.byKey(const Key('splash_loading_indicator'));
        final opacity = find.ancestor(of: loader, matching: find.byType(Opacity)).first;
        return tester.widget<Opacity>(opacity).opacity;
      }

      await tester.pumpWidget(_testApp());

      // t = 0ms: splash visible, solar illustration mounted, branding hidden before panel completes
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(find.byKey(const Key('solar_splash_illustration')), findsOneWidget);
      expect(titleOpacity(), 0.0);
      expect(subtitleOpacity(), 0.0);
      expect(loaderOpacity(), 0.0);

      // t = 1000ms: sunrise phase active, branding still hidden
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(titleOpacity(), 0.0);

      // t = 2400ms: mid staggered solar cell pop-up phase, branding still hidden
      await tester.pump(const Duration(milliseconds: 1400));
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(titleOpacity(), 0.0);

      // t = 5000ms: 5s sequence complete, Pristine title, subtitle, and loading bar visible
      await _pumpAnimated(tester, const Duration(milliseconds: 2600));
      expect(titleOpacity(), closeTo(1.0, 0.01));
      expect(subtitleOpacity(), closeTo(1.0, 0.01));
      expect(loaderOpacity(), closeTo(1.0, 0.01));
      expect(find.byKey(const Key('splash_brand_title')), findsOneWidget);
      expect(find.text('Solar Monitoring & Maintenance'), findsOneWidget);

      // t = 5300ms: mid freeze state with unified colourful logo group still visible
      await _pumpAnimated(tester, const Duration(milliseconds: 300));
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(find.byKey(const Key('splash_unified_logo_group')), findsOneWidget);

      // t = 6600ms: unified slide-down + fade-out (700ms) complete and splash unmounts cleanly
      await _pumpAnimated(tester, const Duration(milliseconds: 1300));
      expect(find.byKey(const Key('startup_solar_splash')), findsNothing);
      expect(find.byType(PristineBrandMark), findsWidgets);
      expect(find.text('Pristine'), findsOneWidget);

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.debugShowCheckedModeBanner, isFalse);
      expect(materialApp.title, 'Pristine');

      // Open Settings via minimal header account menu
      await tester.tap(find.byKey(const Key('header_account_menu')));
      await _pumpAnimated(tester);
      await tester.tap(find.text('Settings'));
      await _pumpAnimated(tester);

      expect(find.textContaining('Flutter'), findsNothing);
      expect(find.textContaining('pristine_helio'), findsNothing);

      final privacyTile = find.byKey(const Key('privacy_notice_tile'));
      await tester.scrollUntilVisible(privacyTile, 300);
      await tester.pump();
      await tester.tap(privacyTile);
      await _pumpAnimated(tester);
      expect(find.text('Privacy & Security'), findsOneWidget);
      await tester.tap(find.text('Close'));
      await _pumpAnimated(tester);

      await tester.scrollUntilVisible(find.text('1.0.0'), 300);
      expect(find.text('1.0.0'), findsOneWidget);
    },
  );

  testWidgets(
    'Animated solar splash screen renders responsively on desktop, mobile, and respects auth gate',
    (WidgetTester tester) async {
      // Desktop viewport (1280x800)
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        AppProviders(
          esp32Transport: _FakeEsp32Transport(),
          autoLoadAuth: true,
          autoFetchEnvironmental: false,
          child: const PristineHelioApp(requireAuthGate: true),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Mobile viewport (390x844) while splash is mid-animation
      tester.view.physicalSize = const Size(390, 844);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.byKey(const Key('startup_solar_splash')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // After animation + auth initialization completes, CustomerLoginScreen is shown (auth not bypassed)
      await _pumpPastSplash(tester);
      expect(find.byKey(const Key('startup_solar_splash')), findsNothing);
      expect(find.byType(CustomerLoginScreen), findsOneWidget);
      expect(find.text('Pristine'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Devices screen Test Connection button performs diagnostic and shows result dialog',
    (WidgetTester tester) async {
      final transport = _FakeEsp32Transport()
        ..nextReading = SensorReading(
          ambientTemperature: 28.5,
          humidity: 61.2,
          receivedAt: DateTime(2026, 11, 27, 14, 30),
        );

      await tester.pumpWidget(_testApp(transport: transport));
      await _pumpPastSplash(tester);

      // Navigate to Devices screen via Profile
      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      expect(find.text('Devices'), findsWidgets);
      expect(find.byKey(const Key('test_esp32_connection_button')), findsOneWidget);

      // Tap Test Connection
      await tester.ensureVisible(
        find.byKey(const Key('test_esp32_connection_button')),
      );
      await tester.tap(find.byKey(const Key('test_esp32_connection_button')));
      await _pumpAnimated(tester);

      // Verify diagnostic dialog appears with success and actionable information
      expect(find.text('Connection Successful'), findsWidgets);
      expect(find.text('Mock ESP32 connection verified.'), findsOneWidget);

      // Close the dialog
      await tester.tap(find.byKey(const Key('close_test_result_dialog_button')));
      await _pumpAnimated(tester);
      expect(find.byKey(const Key('close_test_result_dialog_button')), findsNothing);
    },
  );

  test(
    'Phase 1 Multi-ESP32 Hotspot Profile Manager enforces single active hotspot connection, isolates histories, and tracks Saved/Connected/Offline/Connection Failed states',
    () async {
      final transport = _FakeEsp32Transport();
      transport.readingsByHost['10.49.238.173'] = SensorReading(
        ambientTemperature: 26.4,
        humidity: 60.0,
        receivedAt: DateTime(2026, 11, 27, 12, 0),
      );
      transport.readingsByHost['192.168.4.1'] = SensorReading(
        ambientTemperature: 31.8,
        humidity: 48.5,
        receivedAt: DateTime(2026, 11, 27, 12, 1),
      );

      final provider = Esp32Provider(
        transport: transport,
        pollInterval: const Duration(milliseconds: 80),
        baseReconnectDelay: const Duration(milliseconds: 50),
      );
      addTearDown(provider.dispose);
      await provider.load();

      // Add a second ESP32 hotspot profile with its own SSID and distinct gateway IP
      final unit2 = await provider.addDevice(
        name: 'Roof Array B',
        hotspotSsid: 'ESP32-Roof-Array-B',
        ipAddress: '192.168.4.1',
        port: 80,
        endpointPath: '/api/sensors',
        selectAfterAdd: false,
      );
      expect(provider.devices.length, 2);
      expect(
        provider.sessionFor(unit2.id)?.device.hotspotSsid,
        'ESP32-Roof-Array-B',
      );
      expect(provider.sessionFor(unit2.id)?.profileStateLabel, 'Offline');

      // 1. Connect to Solar Unit 01 hotspot profile
      await provider.connectDevice(Esp32Provider.primaryDefaultDeviceId);
      expect(provider.connectedDeviceCount, 1);
      expect(
        provider.sessionFor(Esp32Provider.primaryDefaultDeviceId)?.profileStateLabel,
        'Connected',
      );
      expect(
        provider.sessionFor(Esp32Provider.primaryDefaultDeviceId)?.liveReading?.ambientTemperature,
        26.4,
      );

      // 2. Switching to Roof Array B hotspot profile automatically disconnects Unit 01
      //    so only one independent Wi-Fi hotspot is monitored at a time
      await provider.connectDevice(unit2.id);
      expect(provider.connectedDeviceCount, 1);
      expect(
        provider.sessionFor(Esp32Provider.primaryDefaultDeviceId)?.isConnected,
        isFalse,
      );
      expect(
        provider.sessionFor(Esp32Provider.primaryDefaultDeviceId)?.profileStateLabel,
        'Offline',
      );
      expect(provider.sessionFor(unit2.id)?.isConnected, isTrue);
      expect(provider.sessionFor(unit2.id)?.profileStateLabel, 'Connected');
      expect(
        provider.sessionFor(unit2.id)?.liveReading?.ambientTemperature,
        31.8,
      );

      // 3. Verify sensor histories are strictly isolated per unique device profile ID
      expect(
        provider.historyForDevice(Esp32Provider.primaryDefaultDeviceId).map((r) => r.ambientTemperature),
        contains(26.4),
      );
      expect(
        provider.historyForDevice(Esp32Provider.primaryDefaultDeviceId).map((r) => r.ambientTemperature),
        isNot(contains(31.8)),
      );
      expect(
        provider.historyForDevice(unit2.id).map((r) => r.ambientTemperature),
        contains(31.8),
      );

      // 4. Connection failure sets profileStateLabel to 'Connection Failed'
      transport.readingsByHost.remove('192.168.4.1');
      transport.errorsByHost['192.168.4.1'] = const Esp32Exception(
        Esp32ErrorType.noRouteToHost,
        'Cannot reach 192.168.4.1:80 (No route to host).',
      );
      await provider.refreshDevice(unit2.id);
      expect(
        provider.sessionFor(unit2.id)?.profileStateLabel,
        'Connection Failed',
      );

      // 5. Editing hotspot SSID & IP preserves unique profile ID and isolated history
      transport.readingsByHost['10.120.210.1'] = SensorReading(
        ambientTemperature: 32.1,
        humidity: 47.0,
        receivedAt: DateTime(2026, 11, 27, 12, 5),
      );
      await provider.updateDevice(
        unit2.id,
        name: 'Roof Array B Updated',
        hotspotSsid: 'Helio-Hotspot-B2',
        ipAddress: '10.120.210.1',
      );
      await provider.testDeviceConnection(unit2.id);

      expect(provider.sessionFor(unit2.id)?.device.id, unit2.id);
      expect(
        provider.sessionFor(unit2.id)?.device.hotspotSsid,
        'Helio-Hotspot-B2',
      );
      expect(provider.sessionFor(unit2.id)?.device.ipAddress, '10.120.210.1');
      expect(provider.sessionFor(unit2.id)?.profileStateLabel, 'Connected');
      expect(provider.historyForDevice(unit2.id).length, greaterThanOrEqualTo(2));
    },
  );

  testWidgets(
    'Devices screen supports manual Add Profile with Hotspot SSID, Wi-Fi connection guide, Test Connection, and Readings update',
    (WidgetTester tester) async {
      final transport = _FakeEsp32Transport();
      transport.readingsByHost['10.49.238.173'] = SensorReading(
        ambientTemperature: 27.0,
        humidity: 61.0,
        receivedAt: DateTime(2026, 11, 27, 13, 0),
      );
      transport.readingsByHost['192.168.4.1'] = SensorReading(
        ambientTemperature: 33.4,
        humidity: 49.2,
        receivedAt: DateTime(2026, 11, 27, 13, 2),
      );

      await tester.pumpWidget(_testApp(transport: transport));
      await _pumpPastSplash(tester);

      // Navigate to Devices screen via Profile
      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      // Tap Add Profile and enter name, hotspot SSID, IP, port, and endpoint
      await tester.tap(find.byKey(const Key('add_esp32_device_button')));
      await _pumpAnimated(tester);

      await tester.enterText(find.byKey(const Key('esp32_name_field')), 'East Wing Node');
      await tester.enterText(find.byKey(const Key('esp32_ssid_field')), 'ESP32-EastWing-AP');
      await tester.enterText(find.byKey(const Key('esp32_ip_field')), '192.168.4.1');
      await tester.tap(find.byKey(const Key('save_esp32_config_button')));
      await _pumpAnimated(tester);

      expect(find.text('East Wing Node'), findsWidgets);
      expect(find.textContaining('ESP32-EastWing-AP'), findsWidgets);

      // Open the Wi-Fi Hotspot Connection Guide and run Test Connection inside it
      await tester.tap(find.byKey(const Key('wifi_hotspot_guide_button')));
      await _pumpAnimated(tester);
      expect(find.textContaining('Step 1 — Join the ESP32 Wi-Fi Hotspot'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const Key('guide_test_connection_button')),
      );
      await tester.tap(find.byKey(const Key('guide_test_connection_button')));
      await _pumpAnimated(tester);
      expect(find.textContaining('Connection Successful'), findsWidgets);

      await tester.tap(find.text('Close'));
      await _pumpAnimated(tester);

      // Return to Readings and verify East Wing Node shows 33.4 °C
      await tester.pageBack();
      await _pumpAnimated(tester);
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await _pumpAnimated(tester);

      expect(find.textContaining('33.4'), findsWidgets);
    },
  );

  test(
    'Firebase Realtime Database multi-ESP32 stream ingests SOLAR_001, SOLAR_002, SOLAR_003 telemetry, isolates device histories, and tracks online/stale/offline states',
    () async {
      final provider = Esp32Provider(
        transport: _FakeEsp32Transport(),
      );
      addTearDown(provider.dispose);
      await provider.load();

      await provider.updateFirebaseConfig(
        const FirebaseProjectConfig(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
          projectId: 'pristine-helio-solar',
          apiKey: 'AIzaSyTestKeyForUnitTestsOnly',
          databaseUrl:
              'https://pristine-helio-solar-default-rtdb.firebaseio.com',
          staleThresholdSeconds: 15,
          offlineThresholdSeconds: 30,
        ),
      );

      final baseTime = DateTime(2026, 11, 27, 15, 0, 0);

      // Ingest initial Firebase Realtime Database /devices snapshot for SOLAR_001, SOLAR_002, SOLAR_003
      await provider.ingestFirebaseTree(
        '/',
        <String, dynamic>{
          'SOLAR_001': <String, dynamic>{
            'metadata': <String, dynamic>{
              'device_id': 'SOLAR_001',
              'display_name': 'Solar Unit 01',
              'array_zone': 'North Array',
              'ip_address': '10.49.238.173',
            },
            'telemetry': <String, dynamic>{
              'temperature': 27.4,
              'humidity': 61.0,
              'timestamp': baseTime.toIso8601String(),
            },
            'status': <String, dynamic>{
              'state': 'online',
              'last_seen': baseTime.toIso8601String(),
            },
          },
          'SOLAR_002': <String, dynamic>{
            'metadata': <String, dynamic>{
              'device_id': 'SOLAR_002',
              'display_name': 'Solar Unit 02',
              'array_zone': 'South Array',
              'ip_address': '10.49.238.174',
            },
            'telemetry': <String, dynamic>{
              'temperature': 29.8,
              'humidity': 55.2,
              'timestamp': baseTime.toIso8601String(),
            },
            'status': <String, dynamic>{
              'state': 'online',
              'last_seen': baseTime.toIso8601String(),
            },
          },
          'SOLAR_003': <String, dynamic>{
            'metadata': <String, dynamic>{
              'device_id': 'SOLAR_003',
              'display_name': 'Solar Unit 03',
              'array_zone': 'East Array',
              'ip_address': '10.49.238.175',
            },
            'telemetry': <String, dynamic>{
              'temperature': 31.1,
              'humidity': 49.0,
              'timestamp': baseTime.toIso8601String(),
            },
            'status': <String, dynamic>{
              'state': 'online',
              'last_seen': baseTime.toIso8601String(),
            },
          },
        },
        receivedAt: baseTime,
      );

      // All 3 units are registered and simultaneously Connected
      expect(provider.connectedDeviceCount, 3);
      expect(
        provider.historyForDevice('SOLAR_001').single.ambientTemperature,
        27.4,
      );
      expect(
        provider.historyForDevice('SOLAR_002').single.ambientTemperature,
        29.8,
      );
      expect(
        provider.historyForDevice('SOLAR_003').single.ambientTemperature,
        31.1,
      );

      // SOLAR_002 changes IP via DHCP on Wi-Fi router — identity and history remain attached to SOLAR_002
      await provider.ingestFirebaseEvent(
        FirebaseDeviceEvent(
          deviceId: 'SOLAR_002',
          status: 'online',
          localIp: '10.49.238.250',
          lastSeen: baseTime.add(const Duration(seconds: 5)),
          receivedAt: baseTime.add(const Duration(seconds: 5)),
        ),
      );
      expect(
        provider.sessionFor('SOLAR_002')?.device.ipAddress,
        '10.49.238.250',
      );
      expect(provider.historyForDevice('SOLAR_002').length, 1);

      // SOLAR_003 reports offline in /devices/SOLAR_003/status
      await provider.ingestFirebaseEvent(
        FirebaseDeviceEvent(
          deviceId: 'SOLAR_003',
          status: 'offline',
          lastSeen: baseTime.add(const Duration(seconds: 6)),
          receivedAt: baseTime.add(const Duration(seconds: 6)),
        ),
      );
      expect(
        provider.sessionFor('SOLAR_003')?.profileStateLabel,
        'Offline',
      );
      expect(
        provider.sessionFor('SOLAR_003')?.lastReceivedReading?.ambientTemperature,
        31.1,
      );
      expect(provider.connectedDeviceCount, 2);

      // Staleness check at +18s marks SOLAR_001 (last seen at baseTime) as 'Stale'
      provider.checkFleetStaleness(
        now: baseTime.add(const Duration(seconds: 18)),
      );
      expect(
        provider.sessionFor('SOLAR_001')?.profileStateLabel,
        'Stale',
      );

      // Offline timeout check at +35s marks silent units as 'Offline'
      provider.checkFleetStaleness(
        now: baseTime.add(const Duration(seconds: 35)),
      );
      expect(
        provider.sessionFor('SOLAR_001')?.profileStateLabel,
        'Offline',
      );
    },
  );

  testWidgets(
    'FirebaseAuthScreen configures Firebase Realtime Database, displays /devices/SOLAR_001 paths, and preserves Local HTTP fallback',
    (WidgetTester tester) async {
      await tester.pumpWidget(_testApp());
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      // Open Firebase Cloud & Authentication screen
      await tester.tap(find.byKey(const Key('open_firebase_config_button')));
      await _pumpAnimated(tester);

      expect(find.text('Firebase Cloud & Authentication'), findsOneWidget);
      expect(
        find.textContaining('/devices/SOLAR_001'),
        findsWidgets,
      );

      // Enter Firebase Project configuration and save
      await tester.enterText(
        find.byKey(const Key('firebase_project_id_field')),
        'pristine-helio-solar',
      );
      await tester.enterText(
        find.byKey(const Key('firebase_api_key_field')),
        'AIzaSyExampleWebApiKey',
      );
      await tester.enterText(
        find.byKey(const Key('firebase_database_url_field')),
        'https://pristine-helio-solar-default-rtdb.firebaseio.com',
      );
      await tester.ensureVisible(
        find.byKey(const Key('save_firebase_config_button')),
      );
      await tester.tap(find.byKey(const Key('save_firebase_config_button')));
      await _pumpAnimated(tester);

      expect(
        find.textContaining('Saved Firebase configuration'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Firebase Realtime Database /solar_system/live_data stream maps voltage_v (V), current_a (A), power_w (W), and status to Readings cards and handles nulls/errors safely',
    (WidgetTester tester) async {
      await tester.pumpWidget(_testApp());
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await _pumpAnimated(tester);

      final context = tester.element(find.byKey(const Key('weather_monitoring_card')));
      final esp32 = context.read<Esp32Provider>();

      // 1. Stream initial /solar_system/live_data snapshot from Firebase
      await esp32.ingestFirebaseLiveData(
        <String, dynamic>{
          'voltage_v': 24.8,
          'current_a': 5.25,
          'power_w': 130.2,
          'status': 'Optimal',
        },
        receivedAt: DateTime(2026, 11, 30, 11, 20, 0),
      );
      await tester.pump();

      // Verify Readings Solar card displays mapped values and units
      final solarCard = find.byKey(const Key('solar_efficiency_card'));
      expect(find.descendant(of: solarCard, matching: find.text('24.8')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text(' V')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text('5.25')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text(' A')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text('130.2')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text(' W')), findsWidgets);
      expect(esp32.currentReading?.systemStatus, 'Optimal');

      // 2. Single-field Firebase stream updates automatically update Readings
      await esp32.ingestFirebaseTree(
        '/solar_system/live_data/power_w',
        215.5,
        receivedAt: DateTime(2026, 11, 30, 11, 20, 4),
      );
      await esp32.ingestFirebaseTree(
        '/solar_system/live_data/status',
        'Charging',
        receivedAt: DateTime(2026, 11, 30, 11, 20, 4),
      );
      await tester.pump();

      expect(find.descendant(of: solarCard, matching: find.text('215.5')), findsWidgets);
      expect(esp32.currentReading?.systemStatus, 'Charging');
      expect(find.descendant(of: solarCard, matching: find.text('24.8')), findsWidgets);
      expect(find.descendant(of: solarCard, matching: find.text('5.25')), findsWidgets);

      // 3. Null values in Firebase live_data are handled safely as Unavailable
      await esp32.ingestFirebaseLiveData(
        <String, dynamic>{
          'voltage_v': null,
          'current_a': 1.50,
          'power_w': null,
          'status': 'Standby',
        },
        receivedAt: DateTime(2026, 11, 30, 11, 20, 8),
      );
      await tester.pump();

      expect(find.descendant(of: solarCard, matching: find.text('1.50')), findsWidgets);
      expect(esp32.currentReading?.systemStatus, 'Standby');
      expect(find.text('Unavailable'), findsWidgets);

      // 4. Connection error event updates state without crashing
      await esp32.ingestFirebaseEvent(
        FirebaseDeviceEvent(
          deviceId: 'SOLAR_001',
          isLiveDataSnapshot: true,
          connectionError: 'Firebase Realtime Database stream interrupted',
          receivedAt: DateTime(2026, 11, 30, 11, 20, 12),
        ),
      );
      await tester.pump();
      expect(esp32.lastError, contains('Firebase Realtime Database stream interrupted'));
    },
  );

  testWidgets(
    'Phase 1 Device Manager supports adding multiple distinct IPs/SSIDs, editing, selecting, Wi-Fi guide, Connection Failed state, and removing a profile',
    (WidgetTester tester) async {
      final transport = _FakeEsp32Transport();
      transport.readingsByHost['192.168.4.1'] = SensorReading(
        ambientTemperature: 28.4,
        humidity: 57.0,
        receivedAt: DateTime(2026, 11, 30, 12, 0),
      );
      transport.errorsByHost['192.168.10.1'] = const Esp32Exception(
        Esp32ErrorType.noRouteToHost,
        'Cannot reach 192.168.10.1:80 (No route to host).',
      );

      await tester.pumpWidget(_testApp(transport: transport));
      await _pumpPastSplash(tester);

      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Profile')));
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('profile_manage_devices_button')));
      await _pumpAnimated(tester);

      // 1. Add Solar Unit 02 with its own SSID and IP (192.168.4.1)
      await tester.tap(find.byKey(const Key('add_esp32_device_button')));
      await _pumpAnimated(tester);
      expect(
        find.textContaining(
          'Each ESP32 hotspot can use its own Wi-Fi SSID and IP address.',
        ),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const Key('esp32_name_field')), 'Array West');
      await tester.enterText(find.byKey(const Key('esp32_ssid_field')), 'ESP32-West-AP');
      await tester.enterText(find.byKey(const Key('esp32_ip_field')), '192.168.4.1');
      await tester.enterText(find.byKey(const Key('esp32_port_field')), '80');
      await tester.enterText(find.byKey(const Key('esp32_path_field')), '/api/sensors');
      await tester.tap(find.byKey(const Key('save_esp32_config_button')));
      await _pumpAnimated(tester);

      // 2. Add Solar Unit 03 with a different IP (192.168.10.1)
      await tester.tap(find.byKey(const Key('add_esp32_device_button')));
      await _pumpAnimated(tester);
      await tester.enterText(find.byKey(const Key('esp32_name_field')), 'Array Roof');
      await tester.enterText(find.byKey(const Key('esp32_ssid_field')), 'ESP32-Roof-AP');
      await tester.enterText(find.byKey(const Key('esp32_ip_field')), '192.168.10.1');
      await tester.tap(find.byKey(const Key('save_esp32_config_button')));
      await _pumpAnimated(tester);

      // Verify Saved, Offline, and Connection Failed states + Wi-Fi guide single-hotspot note
      expect(find.text('Saved'), findsWidgets);
      expect(find.text('Offline'), findsWidgets);

      final testRoofBtn = find.byKey(const Key('test_device_connection_SOLAR_003'));
      await tester.ensureVisible(testRoofBtn);
      await tester.tap(testRoofBtn);
      await _pumpAnimated(tester);
      expect(find.textContaining('No route to host'), findsWidgets);
      await tester.tap(find.byKey(const Key('close_test_result_dialog_button')));
      await _pumpAnimated(tester);
      expect(find.text('Connection Failed'), findsWidgets);

      // Connect Array West (SOLAR_002) and verify Connected state & Wi-Fi guide
      final selectWestBtn = find.byKey(const Key('select_device_SOLAR_002'));
      await tester.ensureVisible(selectWestBtn);
      await tester.tap(selectWestBtn);
      await _pumpAnimated(tester);

      final guideBtn = find.byKey(const Key('wifi_hotspot_guide_button'));
      await tester.ensureVisible(guideBtn);
      await tester.tap(guideBtn);
      await _pumpAnimated(tester);
      expect(find.textContaining('ESP32-West-AP'), findsWidgets);
      expect(find.textContaining('only one ESP32 hotspot at a time'), findsWidgets);
      await tester.tap(find.byKey(const Key('guide_connect_monitor_button')));
      await _pumpAnimated(tester);
      expect(find.text('Connected'), findsWidgets);

      // Edit Array Roof (SOLAR_003) and then remove it cleanly
      final editRoofBtn = find.byKey(const Key('edit_device_SOLAR_003'));
      await tester.ensureVisible(editRoofBtn);
      await tester.tap(editRoofBtn);
      await _pumpAnimated(tester);
      await tester.enterText(find.byKey(const Key('esp32_ssid_field')), 'ESP32-Roof-AP-V2');
      await tester.tap(find.byKey(const Key('save_esp32_config_button')));
      await _pumpAnimated(tester);
      expect(find.textContaining('ESP32-Roof-AP-V2'), findsWidgets);

      final removeRoofBtn = find.byKey(const Key('remove_device_SOLAR_003'));
      await tester.ensureVisible(removeRoofBtn);
      await tester.tap(removeRoofBtn);
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('confirm_remove_device_button')));
      await _pumpAnimated(tester);
      expect(find.byKey(const Key('saved_device_card_SOLAR_003')), findsNothing);
    },
  );

  test('Power (P = V × I), irradiance-gated efficiency, and timestamped energy integration', () {
    // 1. P = V * I computed when power_w is absent
    final viOnly = SensorReading.fromJson({
      'voltage_v': 24.0,
      'current_a': 5.0,
    }, receivedAt: DateTime(2026, 12, 1, 12, 0, 0));
    expect(viOnly.effectivePowerWatts, closeTo(120.0, 0.001));
    expect(viOnly.effectivePowerKw, closeTo(0.12, 0.0001));
    expect(viOnly.isPowerDerivedFromVi, isTrue);
    expect(viOnly.calculateConversionEfficiencyPct(), isNull);

    // 2. Missing V or I leaves P = null (never fabricated)
    final missingCurrent = SensorReading(
      panelVoltage: 24.0,
      receivedAt: DateTime(2026, 12, 1, 12, 0, 10),
    );
    expect(missingCurrent.effectivePowerWatts, isNull);
    expect(missingCurrent.isPowerDerivedFromVi, isFalse);

    // 3. Conversion efficiency requires BOTH irradiance & calibrated panel area
    final missingIrradiance = SensorReading(
      panelVoltage: 25.0,
      panelCurrent: 4.0,
      panelAreaM2: 1.0,
      receivedAt: DateTime(2026, 12, 1, 12, 0, 20),
    );
    expect(missingIrradiance.calculateConversionEfficiencyPct(), isNull);

    final withIrradiance = SensorReading(
      panelVoltage: 25.0,
      panelCurrent: 4.0, // P = 100 W
      solarIrradianceWm2: 500.0,
      panelAreaM2: 1.0, // Input = 500 W -> 20%
      receivedAt: DateTime(2026, 12, 1, 12, 0, 30),
    );
    expect(withIrradiance.calculateConversionEfficiencyPct(), closeTo(20.0, 0.001));

    // 4. Generated energy requires >= 2 valid timestamped power samples
    expect(SensorReading.computeGeneratedEnergy([viOnly]), isNull);
    final eSummary = SensorReading.computeGeneratedEnergy([
      viOnly, // 120 W at t=0
      SensorReading(
        panelVoltage: 24.0,
        panelCurrent: 5.0, // 120 W at t=360s -> 12.0 Wh
        receivedAt: DateTime(2026, 12, 1, 12, 6, 0),
      ),
    ]);
    expect(eSummary, isNotNull);
    expect(eSummary!.energyWh, closeTo(12.0, 0.01));
  });

  test('CleaningRecommendationCard evaluates all 4 statuses deterministically', () {
    expect(
      CleaningRecommendationCard.evaluate(
        panelPowerKw: null,
        ratedCapacityKwp: 3.0,
        daysSinceCleaned: null,
        isEsp32Connected: false,
        activeChannels: 0,
      ).label,
      'INSUFFICIENT DATA',
    );

    expect(
      CleaningRecommendationCard.evaluate(
        panelPowerKw: null,
        ratedCapacityKwp: 3.0,
        daysSinceCleaned: 2,
        isEsp32Connected: true,
        activeChannels: 2, // DHT11 only, no electrical/irradiance
      ).label,
      'INSUFFICIENT DATA',
    );

    expect(
      CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.4,
        ratedCapacityKwp: 3.0,
        daysSinceCleaned: 3,
        isEsp32Connected: true,
        activeChannels: 3,
        irradianceWm2: 100.0,
      ).label,
      'MONITORING',
    );

    expect(
      CleaningRecommendationCard.evaluate(
        panelPowerKw: 2.2,
        ratedCapacityKwp: 3.0,
        daysSinceCleaned: 4,
        isEsp32Connected: true,
        activeChannels: 4,
        irradianceWm2: 800.0,
      ).label,
      'CLEANING NOT REQUIRED',
    );

    expect(
      CleaningRecommendationCard.evaluate(
        panelPowerKw: 0.8,
        ratedCapacityKwp: 3.0,
        daysSinceCleaned: 16,
        isEsp32Connected: true,
        activeChannels: 4,
        irradianceWm2: 850.0,
      ).label,
      'CLEANING REQUIRED',
    );
  });

  testWidgets(
    'Overview Voltage graph switches Daily/Weekly/Monthly and Readings keeps Panel Temp separate from Ambient Temp',
    (WidgetTester tester) async {
      // 1. Mobile viewport (390x844)
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      final samples = [
        SensorReading(
          ambientTemperature: 26.0,
          humidity: 64.0,
          panelVoltage: 22.0,
          panelCurrent: 3.0,
          receivedAt: now.subtract(const Duration(days: 5)),
        ),
        SensorReading(
          ambientTemperature: 28.0,
          humidity: 58.0,
          panelVoltage: 24.0,
          panelCurrent: 4.0,
          receivedAt: now.subtract(const Duration(hours: 2)),
        ),
        SensorReading(
          ambientTemperature: 29.5,
          humidity: 55.0,
          panelVoltage: 24.8,
          panelCurrent: 4.2,
          receivedAt: now.subtract(const Duration(minutes: 10)),
        ),
      ];

      final transport = _FakeEsp32Transport()
        ..nextReading = SensorReading(
          ambientTemperature: 29.5,
          humidity: 58.0,
          panelVoltage: 24.0,
          panelCurrent: 4.0, // P = 96.0 W calculated via P = V * I
          solarIrradianceWm2: null,
          panelTemperature: null, // Explicitly absent!
          receivedAt: now.subtract(const Duration(minutes: 1)),
        );

      await tester.pumpWidget(_testApp(transport: transport));
      await _pumpPastSplash(tester);

      final ctx = tester.element(find.byKey(const Key('cleaning_status_card')));
      final esp32 = ctx.read<Esp32Provider>();
      await esp32.ready;
      await esp32.mergeDeviceCloudHistory(
        deviceId: esp32.selectedDeviceId,
        readings: samples,
      );
      await esp32.connect();
      await tester.pump(const Duration(milliseconds: 150));

      // Overview renders Cleaning card + Voltage chart with Daily/Weekly/Monthly switchers
      expect(find.byKey(const Key('cleaning_status_card')), findsOneWidget);
      expect(find.byKey(const Key('solar_voltage_chart_card')), findsOneWidget);
      expect(find.text('Array Output Voltage (V)'), findsOneWidget);
      expect(find.text('Daily'), findsOneWidget);
      expect(find.text('Weekly'), findsOneWidget);
      expect(find.text('Monthly'), findsOneWidget);
      expect(find.text('Min Voltage'), findsOneWidget);
      expect(find.text('Avg Voltage'), findsOneWidget);
      expect(find.text('Max Voltage'), findsOneWidget);
      expect(find.text('3'), findsWidgets); // 2h ago, 10m ago, 1m ago in Daily window

      await tester.ensureVisible(find.byKey(const Key('voltage_period_weekly')));
      await tester.tap(find.byKey(const Key('voltage_period_weekly')));
      await _pumpAnimated(tester);
      expect(find.text('4'), findsWidgets); // + 5d ago sample included in Weekly window

      // Switch to Readings tab and verify all 3 sections
      final navBar = find.byKey(const Key('pristine_nav_bar'));
      await tester.tap(find.descendant(of: navBar, matching: find.text('Readings')));
      await _pumpAnimated(tester);

      final weatherCard = find.byKey(const Key('weather_monitoring_card'));
      final solarCard = find.byKey(const Key('solar_efficiency_card'));
      final panelTempCard = find.byKey(const Key('panel_temperature_card'));

      expect(weatherCard, findsOneWidget);
      expect(solarCard, findsOneWidget);
      expect(panelTempCard, findsOneWidget);

      expect(find.descendant(of: weatherCard, matching: find.text('29.5')), findsOneWidget);
      expect(find.descendant(of: weatherCard, matching: find.text('58.0')), findsOneWidget);
      expect(find.descendant(of: solarCard, matching: find.text('24.0')), findsOneWidget);
      expect(find.descendant(of: solarCard, matching: find.text('4.00')), findsOneWidget);
      expect(find.descendant(of: solarCard, matching: find.text('96.0')), findsOneWidget);
      expect(find.descendant(of: solarCard, matching: find.text('P = V × I')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('conversion_efficiency_banner')),
          matching: find.text('Unavailable'),
        ),
        findsOneWidget,
      );

      // CRITICAL: Panel Temperature card must show Unavailable when panelTemperature == null
      // even though ambientTemperature is 29.5 C!
      expect(
        find.descendant(
          of: panelTempCard,
          matching: find.byKey(const Key('panel_temperature_value')),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panelTempCard, matching: find.text('Unavailable')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: panelTempCard, matching: find.textContaining('29.5')),
        findsNothing,
      );

      // When hardware supplies panelTemperature, dedicated Panel Temp card shows it
      transport.nextReading = SensorReading(
        ambientTemperature: 29.5,
        humidity: 58.0,
        panelVoltage: 24.0,
        panelCurrent: 4.0,
        panelTemperature: 44.2,
        receivedAt: now,
      );
      await esp32.refresh();
      await tester.pump();
      expect(
        find.descendant(of: panelTempCard, matching: find.text('44.2 °C')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Standalone AnalyticsScreen filters stored timestamped readings across 1h, 24h, 7d, 30d and displays all 6 sensor charts',
    (WidgetTester tester) async {
      final now = DateTime.now();
      final samples = [
        SensorReading(
          ambientTemperature: 26.0,
          humidity: 64.0,
          panelVoltage: 22.0,
          panelCurrent: 3.0,
          receivedAt: now.subtract(const Duration(days: 5)),
        ),
        SensorReading(
          ambientTemperature: 28.0,
          humidity: 58.0,
          panelVoltage: 24.0,
          panelCurrent: 4.0,
          receivedAt: now.subtract(const Duration(minutes: 20)),
        ),
        SensorReading(
          ambientTemperature: 29.0,
          humidity: 55.0,
          panelVoltage: 24.5,
          panelCurrent: 4.2,
          receivedAt: now.subtract(const Duration(minutes: 10)),
        ),
      ];

      expect(
        filterReadingsByTimeRange(samples, AnalyticsTimeRange.oneHour, referenceNow: now).length,
        2,
      );
      expect(
        filterReadingsByTimeRange(samples, AnalyticsTimeRange.sevenDays, referenceNow: now).length,
        3,
      );

      final transport = _FakeEsp32Transport()..nextReading = samples.last;
      await tester.pumpWidget(
        AppProviders(
          esp32Transport: transport,
          autoLoadAuth: false,
          child: MaterialApp(
            theme: AppTheme.theme,
            home: const Scaffold(body: AnalyticsScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      final ctx = tester.element(find.byType(AnalyticsScreen));
      final esp32 = ctx.read<Esp32Provider>();
      await esp32.ready;
      await esp32.mergeDeviceCloudHistory(
        deviceId: esp32.selectedDeviceId,
        readings: samples,
      );
      await tester.pump();

      expect(find.text('Temperature History (°C)'), findsOneWidget);
      expect(find.text('Humidity History (%)'), findsOneWidget);
      expect(find.text('Voltage History (V)'), findsOneWidget);
      expect(find.text('Current History (A)'), findsOneWidget);
      expect(find.text('Power History (P = V × I) (W)'), findsOneWidget);
      expect(find.text('Energy Generation History (Wh)'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('analytics_stored_samples_tile')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );

      await tester.ensureVisible(find.byKey(const Key('analytics_filter_oneHour')));
      await tester.tap(find.byKey(const Key('analytics_filter_oneHour')));
      await _pumpAnimated(tester);
      expect(
        find.descendant(
          of: find.byKey(const Key('analytics_stored_samples_tile')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
    },
  );

  test(
    'CleaningServiceProvider enforces verified-only ratings/phone and dynamic backend catalog without code changes',
    () async {
      // Unverified sample JSON must strip contact number and rating cleanly
      final unverified = CleaningServiceProvider.fromJson('u1', {
        'company_name': 'Unverified Co',
        'short_description': 'Pending',
        'service_location': 'Region X',
        'offered_services': ['solarPanelCleaning'],
        'verified_rating': 4.9,
        'verified_contact_number': '+1-555-0100',
        'is_verified': false,
      });
      expect(unverified, isNotNull);
      expect(unverified!.showVerifiedRating, isFalse);
      expect(unverified.showVerifiedContactNumber, isFalse);
      expect(unverified.offeredServices, [CleaningServiceCategory.solarPanelCleaning]);

      // Verified backend repository dynamically adds/removes entries
      final repo = _FakeCleaningServicesRepository(
        providers: const [
          CleaningServiceProvider(
            id: 'ver_01',
            companyName: 'Verified Array Wash Ltd',
            shortDescription: 'Commercial & residential panel washing.',
            serviceLocation: 'North District',
            offeredServices: [
              CleaningServiceCategory.solarPanelCleaning,
              CleaningServiceCategory.solarPanelInspection,
            ],
            verifiedRating: 4.8,
            verifiedReviewCount: 34,
            verifiedContactNumber: '+1-555-0199',
            availabilityInfo: 'Mon–Sat',
            isVerified: true,
            isSampleData: false,
            active: true,
          ),
          CleaningServiceProvider(
            id: 'inactive_02',
            companyName: 'Disabled Co',
            shortDescription: 'Disabled',
            serviceLocation: 'South',
            offeredServices: [CleaningServiceCategory.solarPanelCleaning],
            isVerified: true,
            isSampleData: false,
            active: false,
          ),
        ],
      );

      final provider = CleaningServicesProvider(repository: repo);
      addTearDown(provider.dispose);

      // Configured Firebase backend loads ONLY active verified providers (no sample providers)
      await provider.loadProviders(
        const FirebaseProjectConfig(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
          databaseUrl: 'https://demo-helio-default-rtdb.firebaseio.com',
        ),
      );

      expect(provider.isShowingSampleDirectory, isFalse);
      expect(provider.filteredProviders.length, 1);
      expect(provider.filteredProviders.single.companyName, 'Verified Array Wash Ltd');
      expect(provider.filteredProviders.single.showVerifiedRating, isTrue);
      expect(provider.filteredProviders.single.showVerifiedContactNumber, isTrue);

      // Category filtering shows only providers confirming that service
      provider.setCategoryFilter(CleaningServiceCategory.preventiveMaintenance);
      expect(provider.filteredProviders, isEmpty);
      provider.setCategoryFilter(CleaningServiceCategory.solarPanelInspection);
      expect(provider.filteredProviders.length, 1);
    },
  );

  testWidgets(
    'CLEANING REQUIRED links to Services tab, enforces Contact confirmation (no auto-booking), submits Quote, and adapts Windows vs Android layout',
    (WidgetTester tester) async {
      final repo = _FakeCleaningServicesRepository(
        providers: const [
          CleaningServiceProvider(
            id: 'ver_wash_1',
            companyName: 'Verified Solar Wash Partner',
            shortDescription: 'Deionized water module washing & inspection.',
            serviceLocation: 'Zone A',
            offeredServices: [
              CleaningServiceCategory.solarPanelCleaning,
              CleaningServiceCategory.professionalPanelWashing,
            ],
            verifiedRating: 4.9,
            verifiedReviewCount: 18,
            verifiedContactNumber: '+1-555-0142',
            verifiedContactEmail: 'dispatch@verifiedwash.example',
            availabilityInfo: 'Available weekdays',
            isVerified: true,
            isSampleData: false,
            active: true,
          ),
          CleaningServiceProvider(
            id: 'ver_insp_2',
            companyName: 'Verified Inspection Team',
            shortDescription: 'Preventive inspection and dust removal.',
            serviceLocation: 'Zone B',
            offeredServices: [
              CleaningServiceCategory.dustAndSoilingRemoval,
              CleaningServiceCategory.solarPanelInspection,
            ],
            verifiedRating: 4.7,
            verifiedContactNumber: '+1-555-0188',
            isVerified: true,
            isSampleData: false,
            active: true,
          ),
        ],
      );

      // Telemetry with high irradiance (850 W/m²) and degraded PV output (0.8 kW vs 3.0 kWp)
      // deterministically evaluates to CLEANING REQUIRED
      final transport = _FakeEsp32Transport()
        ..nextReading = SensorReading(
          ambientTemperature: 31.0,
          humidity: 52.0,
          panelVoltage: 20.0,
          panelCurrent: 40.0, // 800 W = 0.8 kW
          solarIrradianceWm2: 850.0,
          receivedAt: DateTime.now(),
        );

      // 1. Mobile viewport (390x844)
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        _testApp(
          transport: transport,
          cleaningServicesRepository: repo,
        ),
      );
      await _pumpPastSplash(tester);

      final ctx = tester.element(find.byKey(const Key('cleaning_status_card')));
      final esp32 = ctx.read<Esp32Provider>();
      final services = ctx.read<CleaningServicesProvider>();
      await esp32.ready;
      await esp32.connect();
      await services.loadProviders(
        const FirebaseProjectConfig(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
          databaseUrl: 'https://demo-helio-default-rtdb.firebaseio.com',
        ),
      );
      await tester.pump();

      // Overview shows CLEANING REQUIRED + callout + View Cleaning Services button
      expect(find.text('CLEANING REQUIRED'), findsOneWidget);
      expect(find.byKey(const Key('cleaning_services_callout')), findsOneWidget);
      expect(find.byKey(const Key('view_cleaning_services_button')), findsOneWidget);
      expect(services.quoteRequests, isEmpty); // Must NEVER auto-book or auto-contact

      // Tapping View Cleaning Services opens the 4th Services screen
      await tester.ensureVisible(
        find.byKey(const Key('view_cleaning_services_button')),
      );
      await tester.tap(find.byKey(const Key('view_cleaning_services_button')));
      await _pumpAnimated(tester);

      expect(find.text('Solar Cleaning Services'), findsOneWidget);
      expect(find.byKey(const Key('services_cleaning_required_alert')), findsOneWidget);
      expect(find.byKey(const Key('services_mobile_list')), findsOneWidget);
      expect(find.byKey(const Key('service_provider_card_ver_wash_1')), findsOneWidget);
      expect(find.text('+1-555-0142'), findsOneWidget);
      expect(find.textContaining('4.9'), findsOneWidget);

      // Contact Company requires confirmation and records Contact Opened (not Confirmed Booking)
      await tester.ensureVisible(find.byKey(const Key('contact_provider_ver_wash_1')));
      await tester.tap(find.byKey(const Key('contact_provider_ver_wash_1')));
      await _pumpAnimated(tester);
      expect(find.byKey(const Key('contact_confirmation_dialog')), findsOneWidget);
      expect(
        find.textContaining('does NOT confirm a cleaning booking'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('confirm_external_contact_button')));
      await _pumpAnimated(tester);
      expect(find.byKey(const Key('contact_confirmation_dialog')), findsNothing);

      expect(find.byKey(const Key('service_requests_tracker')), findsOneWidget);
      expect(
        find.text('Contact Opened — Booking Not Confirmed'),
        findsOneWidget,
      );

      // Request a Quote workflow validates & tracks Quote Request Sent
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('quote_provider_ver_wash_1'))),
        alignment: 0.5,
      );
      await _pumpAnimated(tester);
      await tester.tap(find.byKey(const Key('quote_provider_ver_wash_1')));
      await _pumpAnimated(tester);
      expect(find.byKey(const Key('quote_request_dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('quote_customer_email_field')),
        'owner@example.com',
      );
      await tester.enterText(
        find.byKey(const Key('quote_notes_field')),
        'Morning access preferred.',
      );
      await tester.tap(find.byKey(const Key('submit_quote_request_button')));
      await _pumpAnimated(tester);
      expect(find.text('Quote Request Sent'), findsWidgets);

      // 2. Windows desktop viewport (1280x800): renders 2-column desktop grid + NavRail
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      expect(find.byKey(const Key('pristine_nav_rail')), findsOneWidget);
      expect(find.byKey(const Key('services_desktop_grid')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FakeCleaningServicesRepository implements CleaningServicesRepository {
  final List<CleaningServiceProvider> providers;
  final List<ServiceQuoteRequest> submittedQuotes = [];

  _FakeCleaningServicesRepository({required this.providers});

  @override
  Future<List<CleaningServiceProvider>> fetchVerifiedProviders(
    FirebaseProjectConfig config, {
    String? idToken,
  }) async =>
      providers;

  @override
  Future<ServiceQuoteStatus> submitQuoteRequest(
    FirebaseProjectConfig config,
    ServiceQuoteRequest request, {
    String? idToken,
  }) async {
    submittedQuotes.add(request);
    return ServiceQuoteStatus.submittedToBackend;
  }

  @override
  void close() {}
}
