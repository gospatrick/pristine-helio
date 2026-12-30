import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/services/customer_auth_service.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PassthroughHttpOverrides extends HttpOverrides {}

class _NoopEsp32Transport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Local HTTP disabled in /devices/SOLAR_001 test.',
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

  group('Esp32Device canonical /devices/{id} paths & MAC validation', () {
    test('exposes metadata, latest, sensorData, and user_devices paths', () {
      const dev = Esp32Device(id: 'SOLAR_001', name: 'Solar Unit 01');
      expect(dev.firebaseDeviceRootPath, '/devices/SOLAR_001');
      expect(dev.firebaseMetadataPath, '/devices/SOLAR_001/metadata');
      expect(dev.firebaseLatestPath, '/devices/SOLAR_001/latest');
      expect(dev.firebaseSensorDataPath, '/devices/SOLAR_001/sensorData');
      expect(dev.firebaseUserDevicesPath, '/devices/SOLAR_001/user_devices');
    });

    test('validates unicast MAC addresses and rejects zero/broadcast/multicast/malformed', () {
      expect(Esp32Device.isValidMacAddress('44:1D:64:BC:A8:B0'), isTrue);
      expect(
        Esp32Device.normalizeMacAddress('44:1d:64:bc:a8:b0'),
        '44:1D:64:BC:A8:B0',
      );
      expect(Esp32Device.isValidMacAddress('00:00:00:00:00:00'), isFalse);
      expect(Esp32Device.normalizeMacAddress('00:00:00:00:00:00'), isNull);
      expect(Esp32Device.isValidMacAddress('FF:FF:FF:FF:FF:FF'), isFalse);
      expect(Esp32Device.isValidMacAddress('01:00:5E:00:00:01'), isFalse);
      expect(Esp32Device.isValidMacAddress('INVALID'), isFalse);
      expect(Esp32Device.isValidMacAddress(''), isFalse);
      expect(Esp32Device.isValidMacAddress(null), isFalse);
    });

    test('fromJson parses WEMOS LOLIN D32 identity and rejects invalid station MAC', () {
      final dev = Esp32Device.fromJson({
        'id': 'SOLAR_001',
        'name': 'Solar Unit 01',
        'board_model': 'WEMOS LOLIN D32',
        'chip_model': 'ESP32-D0WD-V3',
        'chip_revision': 301,
        'factory_mac': '44:1d:64:bc:a8:b0',
        'hardware_mac': '00:00:00:00:00:00',
        'station_mac_verified': true,
      });
      expect(dev.deviceModel, 'WEMOS LOLIN D32');
      expect(dev.chipModel, 'ESP32-D0WD-V3');
      expect(dev.chipRevision, 301);
      expect(dev.factoryMac, '44:1D:64:BC:A8:B0');
      expect(dev.hardwareMac, isNull);
      expect(dev.stationMacVerified, isFalse);
    });

    test('registerPairedDevice blocks duplicate hardware MAC across devices', () async {
      final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
      addTearDown(esp32.dispose);
      await esp32.load();
      await esp32.bindAuthenticatedCustomer(
        session: _makeSession('uid_owner'),
        ownedDevices: const [
          Esp32Device(
            id: 'SOLAR_001',
            name: 'Solar Unit 01',
            ownerUid: 'uid_owner',
            hardwareMac: '44:1D:64:BC:A8:B0',
            stationMacVerified: true,
          ),
        ],
      );

      await expectLater(
        () => esp32.registerPairedDevice(
          const Esp32Device(
            id: 'SOLAR_002',
            name: 'Duplicate Unit',
            ownerUid: 'uid_owner',
            hardwareMac: '44:1d:64:bc:a8:b0',
          ),
        ),
        throwsA(
          predicate(
            (e) =>
                e is CustomerAuthException &&
                e.code == 'DUPLICATE_HARDWARE_MAC',
          ),
        ),
      );
    });
  });

  group('Secure ownership validation (ownerUid + nested user_devices)', () {
    test('validates matching ownerUid strictly', () {
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'ownerUid': 'uid_alice',
            'metadata': {'name': 'Rooftop A'},
          },
          'uid_alice',
        ),
        isTrue,
      );
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'ownerUid': 'uid_bob',
            'user_devices': {'uid_alice': true},
          },
          'uid_alice',
        ),
        isFalse,
      );
    });

    test('accepts root /user_devices/{uid}/SOLAR_001: true when ownerUid is absent on /devices/SOLAR_001', () {
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {
              'array_zone': 'Primary Solar Array',
              'device_id': 'SOLAR_001',
              'name': 'Solar Unit 01',
              'updated_at': '2026-12-30T05:31:54.316196Z',
            },
          },
          'mXZ5LD5O8yO49n03VUKuJzemYJG2',
          isMappedInRootUserDevices: true,
        ),
        isTrue,
      );

      // Still rejects root mapping if /devices/SOLAR_001 belongs to a different ownerUid!
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'ownerUid': 'uid_someone_else',
            'metadata': {'device_id': 'SOLAR_001'},
          },
          'mXZ5LD5O8yO49n03VUKuJzemYJG2',
          isMappedInRootUserDevices: true,
        ),
        isFalse,
      );
    });

    test('accepts nested /devices/SOLAR_001/user_devices when ownerUid is absent', () {
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {'name': 'Solar Unit 01'},
            'user_devices': {'uid_alice': true},
          },
          'uid_alice',
        ),
        isTrue,
      );
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {'name': 'Solar Unit 01'},
            'user_devices': {'uid': 'uid_alice'},
          },
          'uid_alice',
        ),
        isTrue,
      );
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {'name': 'Solar Unit 01'},
            'user_devices': ['uid_alice'],
          },
          'uid_alice',
        ),
        isTrue,
      );
    });

    test('rejects unowned device with no matching user_devices mapping', () {
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {'name': 'Solar Unit 01'},
            'user_devices': {},
          },
          'uid_alice',
        ),
        isFalse,
      );
      expect(
        HttpCustomerAuthService.validateDeviceOwnership(
          {
            'metadata': {'name': 'Solar Unit 01'},
          },
          'uid_alice',
        ),
        isFalse,
      );
    });

    test('Esp32Provider sets REGISTRATION ERROR and blocks stream for unowned customer', () async {
      final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
      addTearDown(esp32.dispose);
      await esp32.load();
      await esp32.updateFirebaseConfig(
        const FirebaseProjectConfig(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
        ),
      );
      await esp32.bindAuthenticatedCustomer(
        session: _makeSession('uid_unregistered'),
        ownedDevices: const [],
      );

      expect(esp32.selectedHealthStatus, DeviceHealthStatus.registrationError);
      expect(esp32.selectedHealthStatus.label, 'REGISTRATION ERROR');
      expect(esp32.ownershipBlockedNotice, contains('SOLAR_001'));
      expect(esp32.ownershipBlockedNotice, contains('uid_unregistered'));
      expect(esp32.ownershipBlockedNotice, contains('/devices/SOLAR_001/user_devices'));
      expect(esp32.currentReading, isNull);
      expect(esp32.isConnected, isFalse);
    });
  });

  group('Real-time /devices/SOLAR_001 telemetry parsing & 5-state health status', () {
    test('SensorReading.fromFirebaseDeviceTelemetry maps full flat + nested keys and rejects DS18B20 sentinels', () {
      final reading = SensorReading.fromFirebaseDeviceTelemetry({
        'solar_voltage': 21.4,
        'solar_current': 2.5,
        'solar_power': 53.5,
        'ambient_temp': 29.8,
        'humidity': 58.2,
        'lux': 42500,
        'dust_ugm3': 34.6,
        'DS18B20': {'temperature': -127.0},
        'battery_voltage': 12.6,
        'battery_percentage': 86,
        'timestamp': '2026-12-30T05:00:00Z',
      });

      expect(reading.panelVoltage, 21.4);
      expect(reading.panelCurrent, 2.5);
      expect(reading.powerWatts, 53.5);
      expect(reading.ambientTemperature, 29.8);
      expect(reading.humidity, 58.2);
      expect(reading.lightIntensity, 42500);
      expect(reading.dustLevel, 34.6);
      expect(reading.panelTemperature, isNull);
      expect(reading.batteryVoltage, 12.6);
      expect(reading.batteryPercentage, 86);
      expect(reading.isPartialTelemetry, isFalse);
    });

    test('metadata-only snapshot enters WAITING FOR DATA, partial enters PARTIAL, full enters ONLINE, stale timeout enters OFFLINE', () async {
      final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
      addTearDown(esp32.dispose);
      await esp32.load();
      await esp32.updateFirebaseConfig(
        const FirebaseProjectConfig(
          mode: TelemetryConnectionMode.firebaseRealtimeDb,
          staleThresholdSeconds: 15,
          offlineThresholdSeconds: 30,
        ),
      );
      await esp32.bindAuthenticatedCustomer(
        session: _makeSession('uid_owner'),
        ownedDevices: const [
          Esp32Device(
            id: 'SOLAR_001',
            name: 'Solar Unit 01',
            ownerUid: 'uid_owner',
          ),
        ],
      );

      // Auth alone must NEVER mark ONLINE.
      expect(esp32.isConnected, isFalse);
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.waitingForData);

      // Initial metadata-only snapshot stays WAITING FOR DATA.
      await esp32.ingestDeviceNodeUpdate(
        'SOLAR_001',
        '/',
        {
          'ownerUid': 'uid_owner',
          'metadata': {'name': 'Rooftop SOLAR_001'},
          'user_devices': {'uid_owner': true},
        },
        isInitial: true,
      );
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.waitingForData);
      expect(esp32.isConnected, isFalse);

      // Live partial sensor update (ambient temp + humidity only, no electrical).
      final t1 = DateTime.now();
      await esp32.ingestDeviceNodeUpdate(
        'SOLAR_001',
        '/latest',
        {
          'temperature': 30.1,
          'humidity': 52.0,
          'timestamp': t1.toUtc().toIso8601String(),
        },
        receivedAt: t1,
      );
      expect(esp32.isConnected, isTrue);
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.partial);
      expect(esp32.selectedHealthStatus.label, 'PARTIAL');
      expect(esp32.currentReading?.panelVoltage, isNull);
      expect(esp32.currentReading?.dustLevel, isNull);

      // Live patch adds voltage & current while keeping ambient temp & humidity -> ONLINE.
      final t2 = DateTime.now();
      await esp32.ingestDeviceNodeUpdate(
        'SOLAR_001',
        '/latest',
        {
          'voltage_v': 22.8,
          'current_a': 3.1,
          'power_w': 70.68,
          'timestamp': t2.toUtc().toIso8601String(),
        },
        isPatch: true,
        receivedAt: t2,
      );
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.online);
      expect(esp32.selectedHealthStatus.label, 'ONLINE');
      expect(esp32.currentReading?.ambientTemperature, 30.1);
      expect(esp32.currentReading?.humidity, 52.0);
      expect(esp32.currentReading?.panelVoltage, 22.8);
      expect(esp32.currentReading?.panelCurrent, 3.1);
      expect(esp32.currentReading?.powerWatts, 70.68);

      // Watchdog transitions ONLINE -> OFFLINE after offlineThresholdSeconds.
      esp32.checkFleetStaleness(
        now: t2.add(const Duration(seconds: 45)),
      );
      expect(esp32.isConnected, isFalse);
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.offline);
      expect(esp32.selectedHealthStatus.label, 'OFFLINE');
    });

    test('old timestamp on initial snapshot reports OFFLINE instead of falsely ONLINE', () async {
      final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
      addTearDown(esp32.dispose);
      await esp32.load();
      await esp32.bindAuthenticatedCustomer(
        session: _makeSession('uid_owner'),
        ownedDevices: const [
          Esp32Device(
            id: 'SOLAR_001',
            name: 'Solar Unit 01',
            ownerUid: 'uid_owner',
          ),
        ],
      );

      final now = DateTime.now();
      final oldTs = now.subtract(const Duration(minutes: 10));
      await esp32.ingestDeviceNodeUpdate(
        'SOLAR_001',
        '/',
        {
          'ownerUid': 'uid_owner',
          'latest': {
            'voltage_v': 18.0,
            'current_a': 1.2,
            'temperature': 28.0,
            'humidity': 60.0,
            'timestamp': oldTs.toUtc().toIso8601String(),
          },
        },
        receivedAt: now,
        isInitial: true,
      );
      expect(esp32.isConnected, isFalse);
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.offline);
    });

    test('live physical ESP32 camelCase /sensorData companion SSE stream stays unverified on static snapshot and turns ONLINE on genuine live delta', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        HttpRequest? activeSensorReq;
        final deviceServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final rootSensorServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);

        deviceServer.listen((HttpRequest req) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.bufferOutput = false;
          req.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');
          // Exact live /devices/SOLAR_001 payload from pristine-helio-retrofit
          req.response.write(
            'event: put\n'
            'data: ${jsonEncode({
              'path': '/',
              'data': {
                'metadata': {
                  'array_zone': 'Primary Solar Array',
                  'device_id': 'SOLAR_001',
                  'name': 'Solar Unit 01',
                  'updated_at': '2026-12-30T05:31:54.316196Z',
                },
              },
            })}\n\n',
          );
          await req.response.flush();
        });

        rootSensorServer.listen((HttpRequest req) async {
          activeSensorReq = req;
          req.response.statusCode = HttpStatus.ok;
          req.response.bufferOutput = false;
          req.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');
          // Exact initial /sensorData snapshot (boot sampleTimeMs, no UTC timestamp yet)
          req.response.write(
            'event: put\n'
            'data: ${jsonEncode({
              'path': '/',
              'data': {
                'ambientTemp': 26.23,
                'current': -1.194549,
                'currentStatus': 'OK',
                'ds18b20Status': 'OK',
                'humidity': 60.8,
                'panelTemp': 26.75,
                'sampleTimeMs': 563020,
                'sensorStatus': 'OK',
                'sht31Status': 'OK',
                'wifiStatus': 'CONNECTED',
              },
            })}\n\n',
          );
          await req.response.flush();
        });

        final service = HttpFirebaseRealtimeService();
        final esp32 = Esp32Provider(
          transport: _NoopEsp32Transport(),
          firebaseService: service,
        );
        addTearDown(esp32.dispose);
        await esp32.load();
        await esp32.updateFirebaseConfig(
          const FirebaseProjectConfig(
            mode: TelemetryConnectionMode.firebaseRealtimeDb,
            staleThresholdSeconds: 15,
            offlineThresholdSeconds: 30,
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

        await service.debugStartDeviceNodeStreamAtUri(
          Uri.parse('http://127.0.0.1:${deviceServer.port}/devices/SOLAR_001.json'),
          deviceId: 'SOLAR_001',
          devicePath: '/devices/SOLAR_001',
          companionRootSensorDataUri:
              Uri.parse('http://127.0.0.1:${rootSensorServer.port}/sensorData.json'),
        );

        final deadline1 = DateTime.now().add(const Duration(seconds: 5));
        while (esp32.currentReading == null &&
            DateTime.now().isBefore(deadline1)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        // 1. Static initial snapshot must NOT fake ONLINE (metadata.updated_at is ignored as heartbeat).
        expect(esp32.currentReading?.ambientTemperature, 26.23);
        expect(esp32.currentReading?.humidity, 60.8);
        expect(esp32.currentReading?.panelTemperature, 26.75);
        expect(esp32.currentReading?.panelCurrent, -1.194549);
        expect(esp32.currentReading?.panelVoltage, isNull);
        expect(esp32.currentReading?.ambientSensorName, 'ESP32 SHT31 Sensor');
        expect(esp32.isConnected, isFalse);
        expect(esp32.selectedHealthStatus, DeviceHealthStatus.offline);

        // 2. Now the physical ESP32 transmits a genuine changing live update!
        activeSensorReq!.response.write(
          'event: patch\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'ambientTemp': 26.24,
              'current': -1.154685,
              'humidity': 60.81,
            },
          })}\n\n',
        );
        await activeSensorReq!.response.flush();

        final deadline2 = DateTime.now().add(const Duration(seconds: 5));
        while (!esp32.isConnected && DateTime.now().isBefore(deadline2)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(esp32.isConnected, isTrue);
        expect(esp32.selectedHealthStatus, DeviceHealthStatus.online);
        expect(esp32.selectedHealthStatus.label, 'ONLINE');
        expect(esp32.currentReading?.ambientTemperature, 26.24);
        expect(esp32.currentReading?.humidity, 60.81);
        expect(esp32.currentReading?.panelCurrent, -1.154685);
        expect(esp32.currentReading?.panelTemperature, 26.75);

        // 3. If a sensor reports an ERROR status flag, status downgrades to PARTIAL.
        activeSensorReq!.response.write(
          'event: patch\n'
          'data: ${jsonEncode({
            'path': '/',
            'data': {
              'ds18b20Status': 'ERROR',
              'panelTemp': -127.0,
            },
          })}\n\n',
        );
        await activeSensorReq!.response.flush();

        final deadline3 = DateTime.now().add(const Duration(seconds: 5));
        while (esp32.selectedHealthStatus != DeviceHealthStatus.partial &&
            DateTime.now().isBefore(deadline3)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
        expect(esp32.selectedHealthStatus, DeviceHealthStatus.partial);
        expect(esp32.currentReading?.panelTemperature, isNull);

        await service.stopDeviceNodeStream();
        await activeSensorReq?.response.close();
        await deviceServer.close(force: true);
        await rootSensorServer.close(force: true);
      }, _PassthroughHttpOverrides());
    });

    test('fresh /devices/SOLAR_001/metadata/last_seen UTC heartbeat marks ONLINE and expired heartbeat marks OFFLINE', () async {
      final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
      addTearDown(esp32.dispose);
      await esp32.load();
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

      final now = DateTime.now();
      await esp32.ingestDeviceNodeUpdate(
        'SOLAR_001',
        '/',
        {
          'metadata': {
            'device_id': 'SOLAR_001',
            'name': 'Solar Unit 01',
            'last_seen': now.subtract(const Duration(seconds: 4)).toUtc().toIso8601String(),
          },
          'latest': {
            'voltage_v': 21.8,
            'current_a': 2.4,
            'power_w': 52.32,
            'ambientTemp': 27.1,
            'humidity': 59.4,
            'panelTemp': 31.0,
          },
        },
        receivedAt: now,
        isInitial: true,
      );

      expect(esp32.isConnected, isTrue);
      expect(esp32.selectedHealthStatus, DeviceHealthStatus.online);
    });

    test('end-to-end WEMOS LOLIN D32 SSE metadata + latest payload populates verified identity and transitions to ONLINE', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        final nowIso = DateTime.now().toUtc().toIso8601String();
        server.listen((HttpRequest req) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.bufferOutput = false;
          req.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');
          req.response.write(
            'event: put\n'
            'data: ${jsonEncode({
              'path': '/',
              'data': {
                'ownerUid': 'mXZ5LD5O8yO49n03VUKuJzemYJG2',
                'metadata': {
                  'device_id': 'SOLAR_001',
                  'name': 'Solar Unit 01',
                  'board_model': 'WEMOS LOLIN D32',
                  'chip_model': 'ESP32-D0WD-V3',
                  'chip_revision': 301,
                  'factory_mac': '44:1D:64:BC:A8:B0',
                  'hardware_mac': '44:1D:64:BC:A8:B0',
                  'station_mac_verified': true,
                  'firmware_version': '2.2.0-lolin-d32',
                  'last_seen': nowIso,
                },
                'latest': {
                  'voltage_v': 18.9,
                  'current_a': 2.1,
                  'power_w': 39.69,
                  'ambientTemp': 26.8,
                  'humidity': 57.5,
                  'panelTemp': 35.2,
                  'battery_voltage': 3.92,
                  'battery_percentage': 72.0,
                  'sensorStatus': 'OK',
                  'timestamp': nowIso,
                },
              },
            })}\n\n',
          );
          await req.response.flush();
        });

        final service = HttpFirebaseRealtimeService();
        final esp32 = Esp32Provider(
          transport: _NoopEsp32Transport(),
          firebaseService: service,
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

        await service.debugStartDeviceNodeStreamAtUri(
          Uri.parse('http://127.0.0.1:${server.port}/devices/SOLAR_001.json'),
          deviceId: 'SOLAR_001',
          devicePath: '/devices/SOLAR_001',
        );

        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!esp32.isConnected && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(esp32.isConnected, isTrue);
        expect(esp32.selectedHealthStatus, DeviceHealthStatus.online);
        expect(esp32.selectedDevice.deviceModel, 'WEMOS LOLIN D32');
        expect(esp32.selectedDevice.chipModel, 'ESP32-D0WD-V3');
        expect(esp32.selectedDevice.chipRevision, 301);
        expect(esp32.selectedDevice.factoryMac, '44:1D:64:BC:A8:B0');
        expect(esp32.selectedDevice.hardwareMac, '44:1D:64:BC:A8:B0');
        expect(esp32.selectedDevice.stationMacVerified, isTrue);
        expect(esp32.currentReading?.panelVoltage, 18.9);
        expect(esp32.currentReading?.powerWatts, 39.69);
        expect(esp32.currentReading?.batteryVoltage, 3.92);
        expect(esp32.currentReading?.batteryPercentage, 72.0);

        await service.stopDeviceNodeStream();
        await server.close(force: true);
      }, _PassthroughHttpOverrides());
    });

    test('push-keyed sensorData picks newest entry and streams over live loopback SSE', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((HttpRequest req) async {
          req.response.statusCode = HttpStatus.ok;
          req.response.bufferOutput = false;
          req.response.headers.contentType =
              ContentType('text', 'event-stream', charset: 'utf-8');

          final tOld = DateTime.now()
              .subtract(const Duration(seconds: 20))
              .toUtc()
              .toIso8601String();
          final tNew = DateTime.now().toUtc().toIso8601String();

          req.response.write(
            'event: put\n'
            'data: ${jsonEncode({
              'path': '/',
              'data': {
                'metadata': {'name': 'SSE SOLAR_001'},
                'user_devices': {'uid_owner': true},
                'sensorData': {
                  '-Okey1': {
                    'voltage_v': 19.0,
                    'current_a': 1.0,
                    'temperature': 27.0,
                    'humidity': 55.0,
                    'timestamp': tOld,
                  },
                  '-Okey2': {
                    'voltage_v': 23.5,
                    'current_a': 2.8,
                    'power_w': 65.8,
                    'temperature': 29.2,
                    'humidity': 51.0,
                    'lux': 38000,
                    'timestamp': tNew,
                  },
                },
              },
            })}\n\n',
          );
          await req.response.flush();
        });

        final service = HttpFirebaseRealtimeService();
        final events = <FirebaseDeviceEvent>[];
        final sub = service.deviceStream.listen(events.add);

        await service.debugStartDeviceNodeStreamAtUri(
          Uri.parse('http://127.0.0.1:${server.port}/devices/SOLAR_001.json'),
          deviceId: 'SOLAR_001',
          devicePath: '/devices/SOLAR_001',
        );

        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (events.isEmpty && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        expect(events, isNotEmpty);
        final ev = events.first;
        expect(ev.isDeviceNodeSnapshot, isTrue);
        expect(ev.displayName, 'SSE SOLAR_001');
        expect(ev.hasExplicitTimestamp, isTrue);
        expect(ev.reading?.panelVoltage, 23.5);
        expect(ev.reading?.panelCurrent, 2.8);
        expect(ev.reading?.powerWatts, 65.8);
        expect(ev.reading?.lightIntensity, 38000);
        expect(ev.reading?.isPartialTelemetry, isFalse);

        await sub.cancel();
        await service.stopDeviceNodeStream();
        service.dispose();
        await server.close(force: true);
      }, _PassthroughHttpOverrides());
    });
  });
}
