import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:pristine_helio/app_providers.dart';
import 'package:pristine_helio/main.dart';
import 'package:pristine_helio/models/esp32_device.dart';
import 'package:pristine_helio/models/firebase_config.dart';
import 'package:pristine_helio/models/sensor_reading.dart';
import 'package:pristine_helio/providers/customer_auth_provider.dart';
import 'package:pristine_helio/providers/esp32_provider.dart';
import 'package:pristine_helio/services/customer_auth_service.dart';
import 'package:pristine_helio/services/esp32_service.dart';
import 'package:pristine_helio/services/firebase_realtime_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopEsp32Transport implements Esp32Transport {
  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    throw const Esp32Exception(
      Esp32ErrorType.network,
      'Local HTTP disabled in cloud ownership test.',
    );
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    return ConnectionTestResult(
      status: ConnectionDiagnosticStatus.unknownError,
      isSuccess: false,
      title: 'Offline',
      message: 'No local AP in cloud test.',
      testedAt: DateTime.now(),
    );
  }

  @override
  void close() {}
}

class _FakePairingCodeRecord {
  final String deviceId;
  final String deviceModel = 'ESP32-S3';
  bool used;
  final DateTime expiresAt;

  _FakePairingCodeRecord({
    required this.deviceId,
    this.used = false,
    required this.expiresAt,
  });
}

class _FakeAuthUserRecord {
  final String uid;
  final String fullName;
  final String username;
  final String email;
  final String password;
  bool emailVerified;
  String role;
  DateTime tokenExpiresAt;

  _FakeAuthUserRecord({
    required this.uid,
    required this.fullName,
    required this.username,
    required this.email,
    required this.password,
    this.emailVerified = false,
    this.role = 'customer',
    required this.tokenExpiresAt,
  });
}

/// Test-only in-memory simulation of the trusted Firebase Auth + Cloud Functions
/// + Realtime Database backend (strictly isolated to `test/`).
class _FakeTrustedBackend implements CustomerAuthService {
  final Map<String, _FakeAuthUserRecord> _usersByEmail = {};
  final Map<String, _FakeAuthUserRecord> _usersByUid = {};
  final Set<String> _reservedUsernames = <String>{};
  final Map<String, Esp32Device> _devicesById = {};
  final Map<String, _FakePairingCodeRecord> _pairingCodes = {};
  final List<Map<String, dynamic>> ownershipAuditLog = [];
  String? lastPasswordResetEmail;
  int verificationEmailsSent = 0;
  int _uidSeq = 1;

  void seedUser({
    required String uid,
    required String fullName,
    required String username,
    required String email,
    required String password,
    bool emailVerified = true,
    String role = 'customer',
  }) {
    final user = _FakeAuthUserRecord(
      uid: uid,
      fullName: fullName,
      username: username.toLowerCase(),
      email: email.toLowerCase(),
      password: password,
      emailVerified: emailVerified,
      role: role,
      tokenExpiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    _usersByEmail[user.email] = user;
    _usersByUid[user.uid] = user;
    _reservedUsernames.add(user.username);
  }

  void seedDevice({
    required String id,
    required String name,
    String deviceModel = 'ESP32-S3',
    String? ownerUid,
    String ipAddress = '10.49.238.180',
  }) {
    _devicesById[id] = Esp32Device(
      id: id,
      name: name,
      deviceModel: deviceModel,
      ownerUid: ownerUid,
      registeredAt: ownerUid != null ? DateTime(2026, 12, 1, 9, 0) : null,
      ipAddress: ipAddress,
    );
  }

  void seedPairingCode({
    required String code,
    required String deviceId,
    Duration ttl = const Duration(minutes: 15),
    bool used = false,
  }) {
    _pairingCodes[code.trim()] = _FakePairingCodeRecord(
      deviceId: deviceId,
      used: used,
      expiresAt: DateTime.now().add(ttl),
    );
  }

  void markEmailVerified(String email) {
    final u = _usersByEmail[email.trim().toLowerCase()];
    if (u != null) u.emailVerified = true;
  }

  FirebaseAuthSession _toSession(_FakeAuthUserRecord u) => FirebaseAuthSession(
        uid: u.uid,
        email: u.email,
        idToken: 'tok_${u.uid}',
        refreshToken: 'ref_${u.uid}',
        expiresAt: u.tokenExpiresAt,
        emailVerified: u.emailVerified,
        fullName: u.fullName,
        username: u.username,
        role: u.role,
      );

  @override
  Future<FirebaseAuthSession> registerCustomer({
    required FirebaseProjectConfig config,
    required String fullName,
    required String username,
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final cleanUsername = username.trim().toLowerCase();
    if (_usersByEmail.containsKey(cleanEmail)) {
      throw const CustomerAuthException(
        'EMAIL_EXISTS',
        'An account with this email address already exists.',
      );
    }
    if (_reservedUsernames.contains(cleanUsername)) {
      throw const CustomerAuthException(
        'USERNAME_TAKEN',
        'That username is already taken. Choose a different username.',
      );
    }
    final uid = 'uid_cust_${_uidSeq++}';
    final user = _FakeAuthUserRecord(
      uid: uid,
      fullName: fullName.trim(),
      username: cleanUsername,
      email: cleanEmail,
      password: password,
      emailVerified: false,
      tokenExpiresAt: DateTime.now().add(const Duration(hours: 1)),
    );
    _usersByEmail[cleanEmail] = user;
    _usersByUid[uid] = user;
    _reservedUsernames.add(cleanUsername);
    verificationEmailsSent += 1;
    return _toSession(user);
  }

  @override
  Future<FirebaseAuthSession> signInCustomer({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async {
    final user = _usersByEmail[email.trim().toLowerCase()];
    if (user == null || user.password != password) {
      throw const CustomerAuthException(
        'INVALID_LOGIN_CREDENTIALS',
        'Invalid email or password.',
      );
    }
    return _toSession(user);
  }

  @override
  Future<void> sendEmailVerification({
    required FirebaseProjectConfig config,
    required String idToken,
  }) async {
    verificationEmailsSent += 1;
  }

  @override
  Future<FirebaseAuthSession> reloadAccountStatus({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    final user = _usersByUid[session.uid];
    if (user == null) {
      throw const CustomerAuthException('UNAUTHENTICATED', 'Account not found.');
    }
    return _toSession(user);
  }

  @override
  Future<void> sendPasswordResetEmail({
    required FirebaseProjectConfig config,
    required String email,
  }) async {
    lastPasswordResetEmail = email.trim().toLowerCase();
  }

  @override
  Future<FirebaseAuthSession> refreshSession({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    if (session.refreshToken == 'expired_refresh') {
      throw const CustomerAuthException(
        'TOKEN_EXPIRED',
        'Your session has expired. Please sign in again.',
      );
    }
    final user = _usersByUid[session.uid];
    if (user == null) {
      throw const CustomerAuthException('TOKEN_EXPIRED', 'Session expired.');
    }
    user.tokenExpiresAt = DateTime.now().add(const Duration(hours: 1));
    return _toSession(user);
  }

  @override
  Future<List<Esp32Device>> fetchOwnedDevices({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    // Trusted server-side / RTDB rule behavior: strictly filter by ownerUid === session.uid
    return _devicesById.values
        .where((d) => d.ownerUid == session.uid)
        .toList(growable: false);
  }

  final Map<String, List<SensorReading>> _cloudHistoryByDevice = {};

  void seedCloudHistory(String deviceId, List<SensorReading> readings) {
    _cloudHistoryByDevice[deviceId] = List<SensorReading>.from(readings);
  }

  @override
  Future<List<SensorReading>> fetchCloudDeviceHistory({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int limit = 200,
  }) async {
    final dev = _devicesById[deviceId];
    if (dev == null || dev.ownerUid != session.uid) {
      throw const CustomerAuthException(
        'FORBIDDEN',
        'You do not own this device.',
      );
    }
    final rows = _cloudHistoryByDevice[deviceId] ?? const <SensorReading>[];
    return rows.take(limit).toList(growable: false);
  }

  @override
  Future<Map<String, dynamic>> fetchCloudDeviceAnalytics({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int days = 7,
  }) async {
    final rows = await fetchCloudDeviceHistory(
      config: config,
      session: session,
      deviceId: deviceId,
    );
    return {
      'device_id': deviceId,
      'sample_count': rows.length,
    };
  }

  @override
  Future<Esp32Device> claimDeviceWithPairingCode({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String pairingCode,
    String? displayName,
    String? arrayZone,
  }) async {
    final user = _usersByUid[session.uid];
    if (user == null || !user.emailVerified) {
      throw const CustomerAuthException(
        'EMAIL_NOT_VERIFIED',
        'Verify your email address before pairing an ESP32 device.',
      );
    }
    final codeRec = _pairingCodes[pairingCode.trim()];
    if (codeRec == null) {
      throw const CustomerAuthException(
        'INVALID_PAIRING_CODE',
        'The pairing code is invalid. Check the label and try again.',
      );
    }
    if (codeRec.used) {
      throw const CustomerAuthException(
        'PAIRING_CODE_USED',
        'This one-time pairing code has already been used.',
      );
    }
    if (!codeRec.expiresAt.isAfter(DateTime.now())) {
      throw const CustomerAuthException(
        'EXPIRED_PAIRING_CODE',
        'This pairing code has expired. Request a fresh code from an administrator.',
      );
    }
    final existing = _devicesById[codeRec.deviceId];
    if (existing != null &&
        existing.ownerUid != null &&
        existing.ownerUid != session.uid) {
      throw const CustomerAuthException(
        'DEVICE_ALREADY_OWNED',
        'This ESP32 device is already assigned to another customer.',
      );
    }
    codeRec.used = true;
    final updated = (existing ??
            Esp32Device(
              id: codeRec.deviceId,
              name: displayName?.trim().isNotEmpty == true
                  ? displayName!.trim()
                  : 'Solar Unit (${codeRec.deviceId})',
              deviceModel: codeRec.deviceModel,
            ))
        .copyWith(
      name: displayName?.trim().isNotEmpty == true ? displayName!.trim() : null,
      arrayZone:
          arrayZone?.trim().isNotEmpty == true ? arrayZone!.trim() : null,
      ownerUid: session.uid,
      registeredAt: DateTime.now(),
    );
    _devicesById[updated.id] = updated;
    return updated;
  }

  @override
  Future<void> transferDeviceOwnership({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    required String newOwnerUid,
  }) async {
    final caller = _usersByUid[session.uid];
    if (caller == null || caller.role != 'admin') {
      throw const CustomerAuthException(
        'FORBIDDEN',
        'Only administrators may transfer ESP32 device ownership.',
      );
    }
    final existing = _devicesById[deviceId];
    if (existing == null || !_usersByUid.containsKey(newOwnerUid)) {
      throw const CustomerAuthException(
        'NOT_FOUND',
        'Device or target customer not found.',
      );
    }
    ownershipAuditLog.add({
      'deviceId': deviceId,
      'fromUid': existing.ownerUid,
      'toUid': newOwnerUid,
      'transferredBy': session.uid,
    });
    _devicesById[deviceId] = existing.copyWith(ownerUid: newOwnerUid);
  }

  @override
  Future<void> signOut() async {}
}

/// Evaluates the actual `firebase/database.rules.json` file
/// for ownership, device isolation, and privilege separation invariants.
class _DatabaseRulesVerifier {
  final Map<String, dynamic> rulesRoot;
  _DatabaseRulesVerifier(this.rulesRoot);

  factory _DatabaseRulesVerifier.loadFromDisk() {
    final raw = File('firebase/database.rules.json')
        .readAsStringSync();
    final parsed = jsonDecode(raw) as Map<String, dynamic>;
    return _DatabaseRulesVerifier(parsed['rules'] as Map<String, dynamic>);
  }

  bool get rootDeniesByDefault =>
      rulesRoot['.read'] == false && rulesRoot['.write'] == false;

  bool canReadDevice({
    required String? uid,
    required bool emailVerified,
    required bool isDevice,
    required String deviceOwnerUid,
  }) {
    if (uid == null || !emailVerified || isDevice) return false;
    final expr = (rulesRoot['devices'] as Map<String, dynamic>)['\$device_id']
        ['.read'] as String;
    expect(expr, contains("data.child('ownerUid').val() === auth.uid"));
    return uid == deviceOwnerUid;
  }

  bool canWriteDeviceOwnerUid({
    required String? uid,
    required bool isAdminSdk,
  }) {
    if (isAdminSdk) return true;
    final devicesRule = rulesRoot['devices'] as Map<String, dynamic>;
    final perDeviceRule = devicesRule['\$device_id'] as Map<String, dynamic>;
    final ownerRule = perDeviceRule['ownerUid'] as Map<String, dynamic>;
    return devicesRule['.write'] == true ||
        perDeviceRule['.write'] == true ||
        ownerRule['.write'] == true;
  }

  bool canDeviceWriteTelemetry({
    required String? authDeviceId,
    required bool isDevice,
    required String targetDeviceId,
    required Map<String, dynamic> payload,
  }) {
    if (!isDevice || authDeviceId == null || authDeviceId != targetDeviceId) {
      return false;
    }
    final telemetryRule =
        (((rulesRoot['devices'] as Map)['\$device_id'] as Map)['telemetry'])
            as Map<String, dynamic>;
    final writeExpr = telemetryRule['.write'] as String;
    expect(writeExpr, contains('auth.token.is_device === true'));
    expect(writeExpr, contains('auth.token.device_id === \$device_id'));
    expect((telemetryRule['\$other'] as Map)['.validate'], false);
    expect((telemetryRule['temperature'] as Map)['.validate'], contains('>= -50'));
    expect((telemetryRule['temperature'] as Map)['.validate'], contains('<= 100'));
    expect((telemetryRule['humidity'] as Map)['.validate'], contains('>= 0'));
    expect((telemetryRule['humidity'] as Map)['.validate'], contains('<= 100'));
    expect((telemetryRule['voltage_v'] as Map)['.validate'], contains('<= 2000'));

    if (!payload.containsKey('timestamp') &&
        !payload.containsKey('received_at')) {
      return false;
    }
    const allowedKeys = {
      'voltage_v',
      'current_a',
      'power_w',
      'temperature',
      'ambient_temperature',
      'humidity',
      'panel_temperature',
      'battery_voltage',
      'battery_current',
      'battery_percentage',
      'daily_energy',
      'status',
      'timestamp',
      'received_at',
    };
    for (final entry in payload.entries) {
      if (!allowedKeys.contains(entry.key)) {
        return false;
      }
    }
    final temp = payload['temperature'];
    if (temp != null && (temp is! num || !temp.isFinite || temp < -50 || temp > 100)) {
      return false;
    }
    final humidity = payload['humidity'];
    if (humidity != null &&
        (humidity is! num || !humidity.isFinite || humidity < 0 || humidity > 100)) {
      return false;
    }
    final voltage = payload['voltage_v'];
    if (voltage != null &&
        (voltage is! num || !voltage.isFinite || voltage < 0 || voltage > 2000)) {
      return false;
    }
    return true;
  }

  bool canDeviceReadCustomerProfile({required bool isDevice}) {
    final userRule =
        (rulesRoot['users'] as Map<String, dynamic>)['\$uid'] as Map;
    final readExpr = userRule['.read'] as String;
    expect(readExpr, contains('auth.token.is_device !== true'));
    return !isDevice;
  }
}

const FirebaseProjectConfig _testCloudConfig = FirebaseProjectConfig(
  mode: TelemetryConnectionMode.firebaseRealtimeDb,
  projectId: 'pristine-helio-solar',
  apiKey: 'AIzaSyUnitTestOnlyKey',
  databaseUrl: 'https://pristine-helio-solar-default-rtdb.firebaseio.com',
  backendFunctionsBaseUrl:
      'https://us-central1-pristine-helio-solar.cloudfunctions.net',
);

Future<void> _pumpAnim(WidgetTester tester) async {
  await tester.pump();
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late _DatabaseRulesVerifier rules;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'esp32.firebaseConfig.v1': jsonEncode(_testCloudConfig.toJson()),
    });
    rules = _DatabaseRulesVerifier.loadFromDisk();
  });

  test('Firebase database.rules.json enforces strict default-deny & zero public access', () {
    expect(rules.rootDeniesByDefault, isTrue);
    expect(
      (rules.rulesRoot['solar_system']['live_data'] as Map)['.read'],
      isNot(true),
    );
    expect((rules.rulesRoot['pairing_codes'] as Map)['.read'], false);
    expect((rules.rulesRoot['usernames'] as Map)['.read'], false);
  });

  test('1 & 2. Successful registration, duplicate username rejection, and zero plaintext password storage', () async {
    final backend = _FakeTrustedBackend();
    final auth = CustomerAuthProvider(service: backend);
    await auth.load(_testCloudConfig);

    // 1. Successful registration
    final ok = await auth.register(
      fullName: 'Asha Nair',
      username: 'asha_solar',
      email: 'asha@example.com',
      password: 'SolarPass123',
      confirmPassword: 'SolarPass123',
    );
    expect(ok, isTrue);
    expect(auth.status, CustomerAuthStatus.emailVerificationRequired);
    expect(backend.verificationEmailsSent, 1);

    // Never store plaintext passwords in SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final storedSessionRaw = prefs.getString('auth.customerSession.v1') ?? '';
    expect(storedSessionRaw, isNotEmpty);
    expect(storedSessionRaw.contains('SolarPass123'), isFalse);

    // 2. Duplicate username rejected
    final auth2 = CustomerAuthProvider(service: backend);
    await auth2.load(_testCloudConfig);
    final dupOk = await auth2.register(
      fullName: 'Another User',
      username: 'asha_solar',
      email: 'other@example.com',
      password: 'OtherPass123',
      confirmPassword: 'OtherPass123',
    );
    expect(dupOk, isFalse);
    expect(auth2.errorMessage, contains('already taken'));
  });

  test('3 & 4. Invalid login rejected and password reset dispatches cleanly', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'customera',
        email: 'a@example.com',
        password: 'ValidPass123',
      );
    final auth = CustomerAuthProvider(service: backend);
    await auth.load(_testCloudConfig);

    // 3. Invalid login
    final badLogin = await auth.login(
      email: 'a@example.com',
      password: 'WrongPassword9',
    );
    expect(badLogin, isFalse);
    expect(auth.status, CustomerAuthStatus.unauthenticated);
    expect(auth.errorMessage, 'Invalid email or password.');

    // 4. Password reset
    final resetOk = await auth.sendPasswordReset('a@example.com');
    expect(resetOk, isTrue);
    expect(backend.lastPasswordResetEmail, 'a@example.com');
  });

  testWidgets('5 & 6. Email verification gate opens dashboard on verification and logout clears state while preserving history', (tester) async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Asha Nair',
        username: 'asha_solar',
        email: 'asha@example.com',
        password: 'SolarPass123',
        emailVerified: false,
      )
      ..seedDevice(
        id: 'SOLAR_001',
        name: 'South Array A',
        ownerUid: 'cust_a',
      );

    await tester.pumpWidget(
      AppProviders(
        esp32Transport: _NoopEsp32Transport(),
        customerAuthService: backend,
        child: const PristineHelioApp(),
      ),
    );
    // Advance past the 7500ms minimum sunrise splash display + 360ms fade-out.
    for (var i = 0; i < 82; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Login screen shown initially
    expect(find.byKey(const Key('login_submit_button')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('login_email_field')),
      'asha@example.com',
    );
    await tester.enterText(
      find.byKey(const Key('login_password_field')),
      'SolarPass123',
    );
    await tester.tap(find.byKey(const Key('login_submit_button')));
    await _pumpAnim(tester);

    // 5. Email verification required before accessing dashboard
    expect(find.text('Verify Your Email Address'), findsOneWidget);
    expect(find.byKey(const Key('check_verification_button')), findsOneWidget);

    // Verify email and continue
    backend.markEmailVerified('asha@example.com');
    await tester.tap(find.byKey(const Key('check_verification_button')));
    await _pumpAnim(tester);

    // Customer Overview opens with owned device
    expect(find.byKey(const Key('cleaning_status_card')), findsOneWidget);
    expect(find.textContaining('South Array A'), findsWidgets);

    // Check customer identity in Profile tab
    await tester.tap(find.text('Profile'));
    await _pumpAnim(tester);
    expect(find.text('Asha Nair'), findsWidgets);
    expect(find.text('@asha_solar'), findsOneWidget);
    await tester.tap(find.text('Overview'));
    await _pumpAnim(tester);

    // Ingest reading so history persists locally
    final dashCtx = tester.element(find.byKey(const Key('cleaning_status_card')));
    final esp32 = Provider.of<Esp32Provider>(dashCtx, listen: false);
    await esp32.ingestFirebaseTree('/', {
      'SOLAR_001': {
        'telemetry': {
          'voltage_v': 24.5,
          'current_a': 4.0,
          'power_w': 98.0,
          'timestamp': '2026-12-01T10:00:00Z',
        },
        'status': {'state': 'online', 'last_seen': '2026-12-01T10:00:00Z'},
      },
    });
    await tester.pump();
    expect(esp32.historyForDevice('SOLAR_001').length, 1);

    // 6. Logout clears in-memory state, returns to Login, and preserves persistent history
    await tester.tap(find.byKey(const Key('header_account_menu')));
    await _pumpAnim(tester);
    await tester.tap(find.text('Log Out'));
    await _pumpAnim(tester);

    expect(find.byKey(const Key('login_submit_button')), findsOneWidget);
    expect(esp32.boundCustomerUid, isNull);
    expect(esp32.devices, isEmpty);
    expect(esp32.currentReading, isNull);

    // Re-verify persisted history in SharedPreferences was NOT deleted on logout
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('telemetry.sensorHistory.v2.SOLAR_001'), isNotEmpty);
  });

  test('7. Session restoration restores valid session and flags expired session safely', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Asha Nair',
        username: 'asha_solar',
        email: 'asha@example.com',
        password: 'SolarPass123',
        emailVerified: true,
      )
      ..seedDevice(id: 'SOLAR_001', name: 'Unit 01', ownerUid: 'cust_a');

    final auth1 = CustomerAuthProvider(service: backend);
    await auth1.load(_testCloudConfig);
    await auth1.login(email: 'asha@example.com', password: 'SolarPass123');

    // Fresh provider restores persisted verified session without re-entering password
    final authRestored = CustomerAuthProvider(service: backend);
    await authRestored.load(_testCloudConfig);
    expect(authRestored.status, CustomerAuthStatus.authenticated);
    expect(authRestored.account?.uid, 'cust_a');
    expect(authRestored.ownedDevices.map((d) => d.id), ['SOLAR_001']);

    // Expired refresh token forces re-login cleanly
    final prefs = await SharedPreferences.getInstance();
    final expiredSession = FirebaseAuthSession(
      uid: 'cust_a',
      email: 'asha@example.com',
      idToken: 'old_tok',
      refreshToken: 'expired_refresh',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
      emailVerified: true,
    );
    await prefs.setString(
      'auth.customerSession.v1',
      jsonEncode(expiredSession.toJson()),
    );
    final authExpired = CustomerAuthProvider(service: backend);
    await authExpired.load(_testCloudConfig);
    expect(authExpired.status, CustomerAuthStatus.unauthenticated);
    expect(authExpired.sessionExpiredNotice, isTrue);
  });

  test('8 & 9. Customer A cannot read Customer B devices or modify device ownership', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'cust_a',
        email: 'a@example.com',
        password: 'PasswordA1',
      )
      ..seedUser(
        uid: 'cust_b',
        fullName: 'Customer B',
        username: 'cust_b',
        email: 'b@example.com',
        password: 'PasswordB1',
      )
      ..seedDevice(id: 'SOLAR_001', name: 'A Unit', ownerUid: 'cust_a')
      ..seedDevice(id: 'SOLAR_002', name: 'B Unit', ownerUid: 'cust_b');

    final authA = CustomerAuthProvider(service: backend);
    await authA.load(_testCloudConfig);
    await authA.login(email: 'a@example.com', password: 'PasswordA1');

    final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
    addTearDown(esp32.dispose);
    await esp32.load();
    await esp32.bindAuthenticatedCustomer(
      session: authA.session!,
      ownedDevices: authA.ownedDevices,
    );

    // Customer A sees ONLY SOLAR_001
    expect(esp32.devices.map((d) => d.id), ['SOLAR_001']);
    expect(esp32.sessionFor('SOLAR_002'), isNull);

    // Attempted cross-customer telemetry injection into Esp32Provider is ignored
    await esp32.ingestFirebaseTree('/', {
      'SOLAR_002': {
        'telemetry': {'temperature': 35.0, 'timestamp': '2026-12-01T10:00:00Z'},
      },
    });
    expect(esp32.sessionFor('SOLAR_002'), isNull);
    expect(esp32.devices.length, 1);

    // Attempted registration of Customer B's device throws OWNERSHIP_MISMATCH
    await expectLater(
      () => esp32.registerPairedDevice(
        const Esp32Device(id: 'SOLAR_002', name: 'Spoof', ownerUid: 'cust_b'),
      ),
      throwsA(isA<CustomerAuthException>()),
    );

    // Verify Firebase Security Rules match
    expect(
      rules.canReadDevice(
        uid: 'cust_a',
        emailVerified: true,
        isDevice: false,
        deviceOwnerUid: 'cust_a',
      ),
      isTrue,
    );
    expect(
      rules.canReadDevice(
        uid: 'cust_a',
        emailVerified: true,
        isDevice: false,
        deviceOwnerUid: 'cust_b',
      ),
      isFalse,
    );
    expect(rules.canWriteDeviceOwnerUid(uid: 'cust_a', isAdminSdk: false), isFalse);
  });

  test('10, 11 & 12. Invalid, expired, and reused pairing codes are rejected; valid one-time code succeeds once', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'cust_a',
        email: 'a@example.com',
        password: 'PasswordA1',
      )
      ..seedUser(
        uid: 'cust_b',
        fullName: 'Customer B',
        username: 'cust_b',
        email: 'b@example.com',
        password: 'PasswordB1',
      )
      ..seedDevice(id: 'SOLAR_003', name: 'New Unit', ownerUid: null)
      ..seedPairingCode(
        code: 'VALIDCODE123',
        deviceId: 'SOLAR_003',
        ttl: const Duration(minutes: 15),
      )
      ..seedPairingCode(
        code: 'EXPIREDCODE99',
        deviceId: 'SOLAR_004',
        ttl: const Duration(minutes: -5),
      );

    final authA = CustomerAuthProvider(service: backend);
    await authA.load(_testCloudConfig);
    await authA.login(email: 'a@example.com', password: 'PasswordA1');

    // 10. Invalid pairing code
    await expectLater(
      () => authA.claimDeviceWithPairingCode(pairingCode: 'WRONG_CODE_00'),
      throwsA(predicate((e) => e is CustomerAuthException && e.code == 'INVALID_PAIRING_CODE')),
    );

    // 11. Expired pairing code
    await expectLater(
      () => authA.claimDeviceWithPairingCode(pairingCode: 'EXPIREDCODE99'),
      throwsA(predicate((e) => e is CustomerAuthException && e.code == 'EXPIRED_PAIRING_CODE')),
    );

    // Valid one-time pairing succeeds
    final claimed = await authA.claimDeviceWithPairingCode(
      pairingCode: 'VALIDCODE123',
      displayName: 'North Roof S3',
    );
    expect(claimed.id, 'SOLAR_003');
    expect(claimed.ownerUid, 'cust_a');

    // 12. Reused pairing code rejected for Customer B
    final authB = CustomerAuthProvider(service: backend);
    await authB.load(_testCloudConfig);
    await authB.login(email: 'b@example.com', password: 'PasswordB1');
    await expectLater(
      () => authB.claimDeviceWithPairingCode(pairingCode: 'VALIDCODE123'),
      throwsA(predicate((e) => e is CustomerAuthException && e.code == 'PAIRING_CODE_USED')),
    );
  });

  test('13 & 14. Unauthorized ESP32 telemetry writes denied; valid device telemetry updates owner dashboard', () async {
    // 13. Security rules reject mismatched device_id, non-device writes, and profile reads by device
    expect(
      rules.canDeviceWriteTelemetry(
        authDeviceId: 'SOLAR_001',
        isDevice: true,
        targetDeviceId: 'SOLAR_002',
        payload: {'temperature': 28.0, 'timestamp': '2026-12-01T10:00:00Z'},
      ),
      isFalse,
    );
    expect(
      rules.canDeviceWriteTelemetry(
        authDeviceId: 'cust_a',
        isDevice: false,
        targetDeviceId: 'SOLAR_001',
        payload: {'temperature': 28.0, 'timestamp': '2026-12-01T10:00:00Z'},
      ),
      isFalse,
    );
    expect(rules.canDeviceReadCustomerProfile(isDevice: true), isFalse);

    // 14. Authorized telemetry passes rules and updates owner's session cleanly
    const validPayload = {
      'voltage_v': 25.1,
      'current_a': 4.4,
      'power_w': 110.44,
      'status': 'Optimal',
      'timestamp': '2026-12-01T10:05:00Z',
    };
    expect(
      rules.canDeviceWriteTelemetry(
        authDeviceId: 'SOLAR_001',
        isDevice: true,
        targetDeviceId: 'SOLAR_001',
        payload: validPayload,
      ),
      isTrue,
    );

    final esp32 = Esp32Provider(transport: _NoopEsp32Transport());
    addTearDown(esp32.dispose);
    await esp32.load();
    await esp32.bindAuthenticatedCustomer(
      session: FirebaseAuthSession(
        uid: 'cust_a',
        email: 'a@example.com',
        idToken: 'tok_a',
        refreshToken: 'ref_a',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        emailVerified: true,
      ),
      ownedDevices: const [
        Esp32Device(id: 'SOLAR_001', name: 'Unit 01', ownerUid: 'cust_a'),
      ],
    );

    await esp32.ingestFirebaseTree('/', {
      'SOLAR_001': {
        'telemetry': validPayload,
        'status': {'state': 'online', 'last_seen': '2026-12-01T10:05:00Z'},
      },
    });
    expect(esp32.sessionFor('SOLAR_001')?.liveReading?.panelVoltage, 25.1);
    expect(esp32.sessionFor('SOLAR_001')?.liveReading?.powerWatts, 110.44);
    expect(esp32.sessionFor('SOLAR_001')?.isConnected, isTrue);
  });

  test('15. Device ownership transfer requires admin authorization and moves device from Customer A to Customer B', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'cust_a',
        email: 'a@example.com',
        password: 'PasswordA1',
      )
      ..seedUser(
        uid: 'cust_b',
        fullName: 'Customer B',
        username: 'cust_b',
        email: 'b@example.com',
        password: 'PasswordB1',
      )
      ..seedUser(
        uid: 'admin_1',
        fullName: 'Site Admin',
        username: 'admin1',
        email: 'admin@example.com',
        password: 'AdminPass123',
        role: 'admin',
      )
      ..seedDevice(id: 'SOLAR_001', name: 'Unit 01', ownerUid: 'cust_a');

    // Non-admin customer attempt rejected
    final authA = CustomerAuthProvider(service: backend);
    await authA.load(_testCloudConfig);
    await authA.login(email: 'a@example.com', password: 'PasswordA1');
    await expectLater(
      () => authA.transferDeviceOwnership(
        deviceId: 'SOLAR_001',
        newOwnerUid: 'cust_b',
      ),
      throwsA(predicate((e) => e is CustomerAuthException && e.code == 'FORBIDDEN')),
    );

    // Admin transfer succeeds and logs audit record
    final authAdmin = CustomerAuthProvider(service: backend);
    await authAdmin.load(_testCloudConfig);
    await authAdmin.login(email: 'admin@example.com', password: 'AdminPass123');
    await authAdmin.transferDeviceOwnership(
      deviceId: 'SOLAR_001',
      newOwnerUid: 'cust_b',
    );
    expect(backend.ownershipAuditLog.length, 1);
    expect(backend.ownershipAuditLog.single['fromUid'], 'cust_a');
    expect(backend.ownershipAuditLog.single['toUid'], 'cust_b');

    // Verify Customer A no longer receives SOLAR_001 and Customer B now owns it
    final reloadedA = CustomerAuthProvider(service: backend);
    await reloadedA.load(_testCloudConfig);
    await reloadedA.login(email: 'a@example.com', password: 'PasswordA1');
    expect(reloadedA.ownedDevices, isEmpty);

    final reloadedB = CustomerAuthProvider(service: backend);
    await reloadedB.load(_testCloudConfig);
    await reloadedB.login(email: 'b@example.com', password: 'PasswordB1');
    expect(reloadedB.ownedDevices.map((d) => d.id), ['SOLAR_001']);
  });

  test('16. Realtime Database rules reject invalid or extra-field telemetry payloads', () {
    // Missing timestamp
    expect(
      rules.canDeviceWriteTelemetry(
        isDevice: true,
        authDeviceId: 'SOLAR_001',
        targetDeviceId: 'SOLAR_001',
        payload: {'temperature': 30.0, 'humidity': 55.0},
      ),
      isFalse,
    );
    // Out-of-range temperature
    expect(
      rules.canDeviceWriteTelemetry(
        isDevice: true,
        authDeviceId: 'SOLAR_001',
        targetDeviceId: 'SOLAR_001',
        payload: {'temperature': 250.0, 'humidity': 55.0, 'timestamp': 1735689600},
      ),
      isFalse,
    );
    // Out-of-range humidity
    expect(
      rules.canDeviceWriteTelemetry(
        isDevice: true,
        authDeviceId: 'SOLAR_001',
        targetDeviceId: 'SOLAR_001',
        payload: {'temperature': 30.0, 'humidity': 140.0, 'timestamp': 1735689600},
      ),
      isFalse,
    );
    // Unexpected unknown field ($other: { .validate: false })
    expect(
      rules.canDeviceWriteTelemetry(
        isDevice: true,
        authDeviceId: 'SOLAR_001',
        targetDeviceId: 'SOLAR_001',
        payload: {
          'temperature': 30.0,
          'humidity': 55.0,
          'timestamp': 1735689600,
          'injected_flag': true,
        },
      ),
      isFalse,
    );
    // Valid telemetry accepted
    expect(
      rules.canDeviceWriteTelemetry(
        isDevice: true,
        authDeviceId: 'SOLAR_001',
        targetDeviceId: 'SOLAR_001',
        payload: {
          'temperature': 31.2,
          'humidity': 52.0,
          'voltage_v': 24.4,
          'timestamp': 1735689600,
        },
      ),
      isTrue,
    );
  });

  test('17. Logout cancels active Firebase realtime streams and clears customer session state', () async {
    final spyFirebase = _SpyFirebaseRealtimeService();
    final esp32 = Esp32Provider(
      transport: _NoopEsp32Transport(),
      firebaseService: spyFirebase,
    );
    await esp32.load();
    await esp32.updateFirebaseConfig(_testCloudConfig);

    await esp32.startFirebaseLiveStream();
    expect(spyFirebase.startStreamCalls, greaterThanOrEqualTo(1));
    expect(spyFirebase.isStreaming, isTrue);

    await esp32.clearInMemorySessionOnLogout();
    expect(spyFirebase.stopStreamCalls, greaterThanOrEqualTo(1));
    expect(spyFirebase.isStreaming, isFalse);

    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'cust_a',
        email: 'a@example.com',
        password: 'PasswordA1',
      )
      ..seedDevice(id: 'SOLAR_001', name: 'Unit 01', ownerUid: 'cust_a');
    final auth = CustomerAuthProvider(service: backend);
    await auth.load(_testCloudConfig);
    await auth.login(email: 'a@example.com', password: 'PasswordA1');
    expect(auth.ownedDevices.length, 1);

    await auth.logout();
    expect(auth.status, CustomerAuthStatus.unauthenticated);
    expect(auth.session, isNull);
    expect(auth.ownedDevices, isEmpty);

    esp32.dispose();
  });

  test('18. Cloud Run BigQuery history merge preserves existing local history and enforces ownership', () async {
    final backend = _FakeTrustedBackend()
      ..seedUser(
        uid: 'cust_a',
        fullName: 'Customer A',
        username: 'cust_a',
        email: 'a@example.com',
        password: 'PasswordA1',
      )
      ..seedUser(
        uid: 'cust_b',
        fullName: 'Customer B',
        username: 'cust_b',
        email: 'b@example.com',
        password: 'PasswordB1',
      )
      ..seedDevice(id: 'SOLAR_001', name: 'Unit 01', ownerUid: 'cust_a');

    final t1 = DateTime.utc(2026, 12, 1, 10, 0, 0);
    final t2 = DateTime.utc(2026, 12, 1, 10, 0, 10);
    backend.seedCloudHistory('SOLAR_001', [
      SensorReading(ambientTemperature: 31.2, humidity: 54.0, receivedAt: t2),
    ]);

    final authA = CustomerAuthProvider(service: backend);
    await authA.load(_testCloudConfig);
    await authA.login(email: 'a@example.com', password: 'PasswordA1');

    final esp32 = Esp32Provider(
      transport: _NoopEsp32Transport(),
      firebaseService: _SpyFirebaseRealtimeService(),
    );
    await esp32.load();
    await esp32.updateFirebaseConfig(_testCloudConfig);
    await esp32.bindAuthenticatedCustomer(
      session: authA.session!,
      ownedDevices: authA.ownedDevices,
    );

    // Preserve local reading t1, then merge cloud BigQuery reading t2 without loss or duplication.
    await esp32.selectedSession.historyStore.append(
      SensorReading(ambientTemperature: 30.8, humidity: 55.0, receivedAt: t1),
    );
    final mergedCount = await esp32.syncCloudHistoryFromBackend(
      deviceId: 'SOLAR_001',
      authService: backend,
    );
    expect(mergedCount, 1);
    expect(esp32.selectedSession.historyStore.records.length, 2);
    expect(esp32.selectedSession.historyStore.records.first.receivedAt.millisecondsSinceEpoch, t1.millisecondsSinceEpoch);
    expect(esp32.selectedSession.historyStore.records.last.receivedAt.millisecondsSinceEpoch, t2.millisecondsSinceEpoch);
    expect(esp32.selectedSession.historyStore.records.last.panelVoltage, isNull);

    // Re-syncing the same BigQuery sample does not duplicate history.
    final dupMerged = await esp32.syncCloudHistoryFromBackend(
      deviceId: 'SOLAR_001',
      authService: backend,
    );
    expect(dupMerged, 0);
    expect(esp32.selectedSession.historyStore.records.length, 2);

    // Cross-customer history read blocked.
    final authB = CustomerAuthProvider(service: backend);
    await authB.load(_testCloudConfig);
    await authB.login(email: 'b@example.com', password: 'PasswordB1');
    await expectLater(
      () => backend.fetchCloudDeviceHistory(
        config: _testCloudConfig,
        session: authB.session!,
        deviceId: 'SOLAR_001',
      ),
      throwsA(predicate((e) => e is CustomerAuthException && e.code == 'FORBIDDEN')),
    );

    esp32.dispose();
  });
}

class _SpyFirebaseRealtimeService implements FirebaseRealtimeService {
  final StreamController<FirebaseDeviceEvent> _controller =
      StreamController<FirebaseDeviceEvent>.broadcast();
  bool _streaming = false;
  int startStreamCalls = 0;
  int stopStreamCalls = 0;

  @override
  Stream<FirebaseDeviceEvent> get deviceStream => _controller.stream;

  @override
  bool get isStreaming => _streaming;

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
  Future<void> startSolarMonitoringStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {}

  @override
  Future<void> stopSolarMonitoringStream() async {}

  @override
  List<FirebaseDeviceEvent> parseSolarMonitoringTree(
    String path,
    dynamic data, {
    DateTime? receivedAt,
    bool isPatch = false,
    bool isInitial = false,
  }) =>
      const <FirebaseDeviceEvent>[];

  @override
  Future<void> startRealtimeStream({
    required FirebaseProjectConfig config,
    String? idToken,
  }) async {
    startStreamCalls++;
    _streaming = true;
  }

  @override
  Future<void> stopRealtimeStream() async {
    stopStreamCalls++;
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
