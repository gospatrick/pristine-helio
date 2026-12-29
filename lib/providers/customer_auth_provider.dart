import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/customer_account.dart';
import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../services/customer_auth_service.dart';

/// Lifecycle states for customer authentication.
enum CustomerAuthStatus {
  initializing,
  unauthenticated,
  emailVerificationRequired,
  authenticated,
  localDiagnosticFallback,
}

/// CustomerAuthProvider — manages Firebase customer registration, email
/// verification, login, persistent session restoration (without ever storing
/// passwords), password reset, one-time ESP32 pairing, and full logout cleanup.
class CustomerAuthProvider extends ChangeNotifier {
  static const String _kCustomerSessionJson = 'auth.customerSession.v1';

  final CustomerAuthService _service;
  final StreamController<CustomerAuthStatus> _authStateController =
      StreamController<CustomerAuthStatus>.broadcast();

  CustomerAuthStatus _status = CustomerAuthStatus.initializing;
  FirebaseProjectConfig _config = const FirebaseProjectConfig();
  FirebaseAuthSession? _session;
  List<Esp32Device> _ownedDevices = const <Esp32Device>[];
  bool _isBusy = false;
  bool _sessionExpiredNotice = false;
  String? _errorMessage;
  String? _infoMessage;
  bool _disposed = false;

  CustomerAuthProvider({CustomerAuthService? service})
      : _service = service ?? const HttpCustomerAuthService();

  Stream<CustomerAuthStatus> get authStateChanges => _authStateController.stream;
  CustomerAuthStatus get status => _status;
  FirebaseProjectConfig get config => _config;
  FirebaseAuthSession? get session => _session;
  List<Esp32Device> get ownedDevices => List.unmodifiable(_ownedDevices);
  bool get isBusy => _isBusy;
  bool get sessionExpiredNotice => _sessionExpiredNotice;
  String? get errorMessage => _errorMessage;
  String? get infoMessage => _infoMessage;

  bool get isAuthenticated =>
      _status == CustomerAuthStatus.authenticated && _session != null;

  CustomerAccount? get account {
    final s = _session;
    if (s == null) return null;
    return CustomerAccount(
      uid: s.uid,
      fullName: s.fullName,
      username: s.username,
      email: s.email,
      emailVerified: s.emailVerified,
      role: s.role,
    );
  }

  void updateConfig(FirebaseProjectConfig newConfig) {
    _config = newConfig;
  }

  void clearMessages() {
    _errorMessage = null;
    _infoMessage = null;
    _notify();
  }

  Future<void> load([FirebaseProjectConfig? initialConfig]) async {
    if (initialConfig != null) {
      _config = initialConfig;
    }
    _setStatus(CustomerAuthStatus.initializing);
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCustomerSessionJson);
      if (raw == null || raw.isEmpty) {
        _setStatus(CustomerAuthStatus.unauthenticated);
        return;
      }

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        await prefs.remove(_kCustomerSessionJson);
        _setStatus(CustomerAuthStatus.unauthenticated);
        return;
      }

      var restored = FirebaseAuthSession.fromJson(decoded);
      if (restored.isExpired) {
        if (_config.isAuthConfigured && restored.refreshToken.isNotEmpty) {
          try {
            restored = await _service.refreshSession(
              config: _config,
              session: restored,
            );
          } catch (_) {
            await prefs.remove(_kCustomerSessionJson);
            _session = null;
            _ownedDevices = const <Esp32Device>[];
            _sessionExpiredNotice = true;
            _setStatus(CustomerAuthStatus.unauthenticated);
            return;
          }
        } else {
          await prefs.remove(_kCustomerSessionJson);
          _session = null;
          _ownedDevices = const <Esp32Device>[];
          _sessionExpiredNotice = true;
          _setStatus(CustomerAuthStatus.unauthenticated);
          return;
        }
      }

      _session = restored;
      if (!restored.emailVerified) {
        _setStatus(CustomerAuthStatus.emailVerificationRequired);
        return;
      }

      await _loadOwnedDevicesForSession(restored);
      _setStatus(CustomerAuthStatus.authenticated);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[CustomerAuthProvider] Session restore error: $e');
      }
      _session = null;
      _ownedDevices = const <Esp32Device>[];
      _setStatus(CustomerAuthStatus.unauthenticated);
    }
  }

  Future<bool> register({
    required String fullName,
    required String username,
    required String email,
    required String password,
    required String confirmPassword,
  }) async {
    final nameErr = AuthValidation.validateFullName(fullName);
    final userErr = AuthValidation.validateUsername(username);
    final emailErr = AuthValidation.validateEmail(email);
    final passErr = AuthValidation.validatePassword(password);
    final confirmErr =
        AuthValidation.validateConfirmPassword(password, confirmPassword);

    final firstErr = nameErr ?? userErr ?? emailErr ?? passErr ?? confirmErr;
    if (firstErr != null) {
      _errorMessage = firstErr;
      _notify();
      return false;
    }

    _isBusy = true;
    _errorMessage = null;
    _infoMessage = null;
    _sessionExpiredNotice = false;
    _notify();

    try {
      final registered = await _service.registerCustomer(
        config: _config,
        fullName: fullName.trim(),
        username: username.trim().toLowerCase(),
        email: email.trim(),
        password: password,
      );
      if (_disposed) return false;
      _session = registered;
      _ownedDevices = const <Esp32Device>[];
      await _persistSession(registered);
      _infoMessage =
          'Account created. A verification link has been sent to ${registered.email}.';
      _setStatus(
        registered.emailVerified
            ? CustomerAuthStatus.authenticated
            : CustomerAuthStatus.emailVerificationRequired,
      );
      return true;
    } on CustomerAuthException catch (e) {
      _errorMessage = e.message;
      _notify();
      return false;
    } catch (e) {
      _errorMessage = 'Registration failed: $e';
      _notify();
      return false;
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  Future<bool> login({
    required String email,
    required String password,
  }) async {
    final emailErr = AuthValidation.validateEmail(email);
    if (emailErr != null) {
      _errorMessage = emailErr;
      _notify();
      return false;
    }
    if (password.isEmpty) {
      _errorMessage = 'Enter your password.';
      _notify();
      return false;
    }

    _isBusy = true;
    _errorMessage = null;
    _infoMessage = null;
    _sessionExpiredNotice = false;
    _notify();

    try {
      final signedIn = await _service.signInCustomer(
        config: _config,
        email: email.trim(),
        password: password,
      );
      if (_disposed) return false;
      _session = signedIn;
      await _persistSession(signedIn);

      if (!signedIn.emailVerified) {
        _ownedDevices = const <Esp32Device>[];
        _setStatus(CustomerAuthStatus.emailVerificationRequired);
        return true;
      }

      await _loadOwnedDevicesForSession(signedIn);
      _setStatus(CustomerAuthStatus.authenticated);
      return true;
    } on CustomerAuthException catch (e) {
      _errorMessage = e.message;
      _notify();
      return false;
    } catch (e) {
      _errorMessage = 'Sign-in failed: $e';
      _notify();
      return false;
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  Future<bool> resendVerificationEmail() async {
    final s = _session;
    if (s == null) return false;
    _isBusy = true;
    _errorMessage = null;
    _infoMessage = null;
    _notify();
    try {
      await _service.sendEmailVerification(config: _config, idToken: s.idToken);
      _infoMessage = 'Verification email sent to ${s.email}.';
      _notify();
      return true;
    } on CustomerAuthException catch (e) {
      _errorMessage = e.message;
      _notify();
      return false;
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  Future<bool> checkEmailVerification() async {
    final s = _session;
    if (s == null) return false;
    _isBusy = true;
    _errorMessage = null;
    _infoMessage = null;
    _notify();
    try {
      final reloaded = await _service.reloadAccountStatus(
        config: _config,
        session: s,
      );
      if (_disposed) return false;
      _session = reloaded;
      await _persistSession(reloaded);
      if (!reloaded.emailVerified) {
        _errorMessage =
            'Email is not verified yet. Open the verification link in your inbox and try again.';
        _setStatus(CustomerAuthStatus.emailVerificationRequired);
        return false;
      }
      await _loadOwnedDevicesForSession(reloaded);
      _setStatus(CustomerAuthStatus.authenticated);
      return true;
    } on CustomerAuthException catch (e) {
      _errorMessage = e.message;
      _notify();
      return false;
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  Future<bool> sendPasswordReset(String email) async {
    final emailErr = AuthValidation.validateEmail(email);
    if (emailErr != null) {
      _errorMessage = emailErr;
      _notify();
      return false;
    }
    _isBusy = true;
    _errorMessage = null;
    _infoMessage = null;
    _notify();
    try {
      await _service.sendPasswordResetEmail(
        config: _config,
        email: email.trim(),
      );
      _infoMessage = 'Password reset link sent to ${email.trim()}.';
      _notify();
      return true;
    } on CustomerAuthException catch (e) {
      _errorMessage = e.message;
      _notify();
      return false;
    } finally {
      _isBusy = false;
      _notify();
    }
  }

  Future<Esp32Device> claimDeviceWithPairingCode({
    required String pairingCode,
    String? displayName,
    String? arrayZone,
  }) async {
    final s = _session;
    if (s == null || !_statusIsVerified()) {
      throw const CustomerAuthException(
        'UNAUTHENTICATED',
        'Sign in with a verified customer account before pairing devices.',
      );
    }
    final activeSession = await _ensureFreshSession(s);
    final claimed = await _service.claimDeviceWithPairingCode(
      config: _config,
      session: activeSession,
      pairingCode: pairingCode,
      displayName: displayName,
      arrayZone: arrayZone,
    );
    if (claimed.ownerUid != activeSession.uid) {
      throw const CustomerAuthException(
        'OWNERSHIP_MISMATCH',
        'Backend returned a device whose ownership does not match your account.',
      );
    }
    _ownedDevices = [
      ..._ownedDevices.where((d) => d.id != claimed.id),
      claimed,
    ];
    _notify();
    return claimed;
  }

  Future<void> transferDeviceOwnership({
    required String deviceId,
    required String newOwnerUid,
  }) async {
    final s = _session;
    if (s == null) {
      throw const CustomerAuthException(
        'UNAUTHENTICATED',
        'Sign in before transferring device ownership.',
      );
    }
    final activeSession = await _ensureFreshSession(s);
    await _service.transferDeviceOwnership(
      config: _config,
      session: activeSession,
      deviceId: deviceId,
      newOwnerUid: newOwnerUid,
    );
    await _loadOwnedDevicesForSession(activeSession);
    _notify();
  }

  Future<void> refreshOwnedDevices() async {
    final s = _session;
    if (s == null || !_statusIsVerified()) return;
    final activeSession = await _ensureFreshSession(s);
    await _loadOwnedDevicesForSession(activeSession);
    _notify();
  }

  Future<void> logout({bool expired = false}) async {
    _session = null;
    _ownedDevices = const <Esp32Device>[];
    _errorMessage = null;
    _infoMessage = null;
    _sessionExpiredNotice = expired;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCustomerSessionJson);
    } catch (_) {}
    try {
      await _service.signOut();
    } catch (_) {}
    _setStatus(CustomerAuthStatus.unauthenticated);
  }

  void enterLocalDiagnosticFallback() {
    _errorMessage = null;
    _infoMessage = null;
    _setStatus(CustomerAuthStatus.localDiagnosticFallback);
  }

  void exitLocalDiagnosticFallback() {
    _setStatus(
      _session == null
          ? CustomerAuthStatus.unauthenticated
          : (_session!.emailVerified
              ? CustomerAuthStatus.authenticated
              : CustomerAuthStatus.emailVerificationRequired),
    );
  }

  bool _statusIsVerified() =>
      _status == CustomerAuthStatus.authenticated &&
      _session != null &&
      _session!.emailVerified;

  Future<FirebaseAuthSession> _ensureFreshSession(
    FirebaseAuthSession current,
  ) async {
    if (!current.isExpired) return current;
    final refreshed = await _service.refreshSession(
      config: _config,
      session: current,
    );
    _session = refreshed;
    await _persistSession(refreshed);
    return refreshed;
  }

  Future<void> _loadOwnedDevicesForSession(FirebaseAuthSession s) async {
    if (!_config.isAuthConfigured) {
      _ownedDevices = const <Esp32Device>[];
      return;
    }
    try {
      final list = await _service.fetchOwnedDevices(
        config: _config,
        session: s,
      );
      _ownedDevices = list
          .where((d) => d.ownerUid == s.uid)
          .toList(growable: false);
    } catch (_) {
      _ownedDevices = const <Esp32Device>[];
    }
  }

  Future<void> _persistSession(FirebaseAuthSession s) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Never stores password — only UID, tokens, verification state, and profile metadata.
      await prefs.setString(_kCustomerSessionJson, jsonEncode(s.toJson()));
    } catch (_) {}
  }

  void _setStatus(CustomerAuthStatus next) {
    _status = next;
    if (!_disposed && !_authStateController.isClosed) {
      _authStateController.add(next);
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authStateController.close();
    super.dispose();
  }
}
