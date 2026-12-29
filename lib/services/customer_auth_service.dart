import 'dart:convert';
import 'dart:io';

import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../models/sensor_reading.dart';

/// Exception thrown by [CustomerAuthService] with mapped, non-sensitive error details.
class CustomerAuthException implements Exception {
  final String code;
  final String message;

  const CustomerAuthException(this.code, this.message);

  @override
  String toString() => 'CustomerAuthException($code): $message';
}

/// Abstract service contract for customer registration, authentication, email
/// verification, password reset, session refresh, ownership-filtered device
/// retrieval, one-time pairing, and admin ownership transfer.
///
/// Works consistently on Android and Windows using Firebase Auth REST and HTTPS
/// trusted backend Cloud Functions (no unsupported Windows native SDK needed, and
/// no Firebase Admin SDK credentials in Flutter).
abstract class CustomerAuthService {
  Future<FirebaseAuthSession> registerCustomer({
    required FirebaseProjectConfig config,
    required String fullName,
    required String username,
    required String email,
    required String password,
  });

  Future<FirebaseAuthSession> signInCustomer({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  });

  Future<void> sendEmailVerification({
    required FirebaseProjectConfig config,
    required String idToken,
  });

  Future<FirebaseAuthSession> reloadAccountStatus({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  });

  Future<void> sendPasswordResetEmail({
    required FirebaseProjectConfig config,
    required String email,
  });

  Future<FirebaseAuthSession> refreshSession({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  });

  Future<List<Esp32Device>> fetchOwnedDevices({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  });

  Future<List<SensorReading>> fetchCloudDeviceHistory({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int limit = 200,
  });

  Future<Map<String, dynamic>> fetchCloudDeviceAnalytics({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int days = 7,
  });

  Future<Esp32Device> claimDeviceWithPairingCode({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String pairingCode,
    String? displayName,
    String? arrayZone,
  });

  Future<void> transferDeviceOwnership({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    required String newOwnerUid,
  });

  Future<void> signOut();
}

/// Production HTTPS implementation backed by Firebase Authentication Identity
/// Toolkit REST + Firebase Realtime Database + Firebase Cloud Functions.
class HttpCustomerAuthService implements CustomerAuthService {
  const HttpCustomerAuthService();

  void _requireAuthConfig(FirebaseProjectConfig config) {
    if (!config.isAuthConfigured) {
      throw const CustomerAuthException(
        'firebase-unconfigured',
        'Configure Firebase Project ID, Web API Key, and Realtime Database URL before signing in.',
      );
    }
  }

  void _requireFunctionsConfig(FirebaseProjectConfig config) {
    _requireAuthConfig(config);
    if (!config.hasBackendFunctionsUrl) {
      throw const CustomerAuthException(
        'backend-unconfigured',
        'Configure the trusted Cloud Functions HTTPS URL in Firebase Setup.',
      );
    }
  }

  String _mapFirebaseErrorMessage(String code) {
    switch (code.trim().toUpperCase()) {
      case 'EMAIL_EXISTS':
        return 'An account with this email address already exists.';
      case 'USERNAME_TAKEN':
        return 'That username is already taken. Choose a different username.';
      case 'INVALID_LOGIN_CREDENTIALS':
      case 'INVALID_PASSWORD':
      case 'EMAIL_NOT_FOUND':
        return 'Invalid email or password.';
      case 'USER_DISABLED':
        return 'This customer account has been disabled.';
      case 'TOO_MANY_ATTEMPTS_TRY_LATER':
        return 'Too many attempts. Please wait a few minutes and try again.';
      case 'TOKEN_EXPIRED':
      case 'INVALID_ID_TOKEN':
      case 'UNAUTHENTICATED':
        return 'Your session has expired. Please sign in again.';
      case 'EMAIL_NOT_VERIFIED':
        return 'Verify your email address before pairing or viewing cloud devices.';
      case 'INVALID_PAIRING_CODE':
        return 'The pairing code is invalid. Check the label and try again.';
      case 'EXPIRED_PAIRING_CODE':
        return 'This pairing code has expired. Request a fresh code from an administrator.';
      case 'PAIRING_CODE_USED':
        return 'This one-time pairing code has already been used.';
      case 'DEVICE_ALREADY_OWNED':
        return 'This ESP32 device is already assigned to another customer.';
      case 'FORBIDDEN':
        return 'You are not authorized to perform this operation.';
      default:
        return 'Authentication/backend error ($code).';
    }
  }

  Never _throwHttpApiError(int statusCode, dynamic decoded) {
    var code = 'HTTP_$statusCode';
    if (decoded is Map<String, dynamic>) {
      final errField = decoded['error'];
      if (errField is Map<String, dynamic>) {
        final rawCode = (errField['code'] ?? errField['message'])?.toString();
        if (rawCode != null && rawCode.isNotEmpty) {
          code = rawCode.split(' ').first.trim();
        }
      } else if (errField is String && errField.isNotEmpty) {
        code = errField.trim().toUpperCase();
        final detail = decoded['message']?.toString().trim() ?? '';
        if (detail.isNotEmpty) {
          throw CustomerAuthException(code, detail);
        }
      }
    }
    throw CustomerAuthException(code, _mapFirebaseErrorMessage(code));
  }

  Future<Map<String, dynamic>> _postJson(
    Uri uri,
    Map<String, dynamic> payload, {
    String? bearerToken,
    String? appCheckToken,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (bearerToken != null && bearerToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }
      if (appCheckToken != null && appCheckToken.trim().isNotEmpty) {
        req.headers.set('X-Firebase-AppCheck', appCheckToken.trim());
      }
      req.write(jsonEncode(payload));
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 8));
      final decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body);

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        _throwHttpApiError(resp.statusCode, decoded);
      }

      if (decoded is! Map<String, dynamic>) {
        throw const CustomerAuthException(
          'invalid-response',
          'Unexpected response format from server.',
        );
      }
      return decoded;
    } on CustomerAuthException {
      rethrow;
    } catch (e) {
      throw CustomerAuthException(
        'network-error',
        'Network error communicating with Firebase services: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    String? bearerToken,
    String? appCheckToken,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (bearerToken != null && bearerToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
      }
      if (appCheckToken != null && appCheckToken.trim().isNotEmpty) {
        req.headers.set('X-Firebase-AppCheck', appCheckToken.trim());
      }
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 8));
      final decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body);

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        _throwHttpApiError(resp.statusCode, decoded);
      }
      if (decoded is! Map<String, dynamic>) {
        throw const CustomerAuthException(
          'invalid-response',
          'Unexpected response format from server.',
        );
      }
      return decoded;
    } on CustomerAuthException {
      rethrow;
    } catch (e) {
      throw CustomerAuthException(
        'network-error',
        'Network error communicating with Cloud Run services: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<dynamic> _getRtdbJson(Uri uri) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body =
          await utf8.decoder.bind(resp).join().timeout(const Duration(seconds: 8));
      if (resp.statusCode == HttpStatus.unauthorized ||
          resp.statusCode == HttpStatus.forbidden) {
        throw const CustomerAuthException(
          'PERMISSION_DENIED',
          'Permission denied reading authorized Firebase records.',
        );
      }
      if (resp.statusCode != HttpStatus.ok) {
        throw CustomerAuthException(
          'HTTP_${resp.statusCode}',
          'Firebase Realtime Database returned HTTP ${resp.statusCode}.',
        );
      }
      return jsonDecode(body);
    } on CustomerAuthException {
      rethrow;
    } catch (e) {
      throw CustomerAuthException(
        'network-error',
        'Unable to reach Firebase Realtime Database: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<FirebaseAuthSession> registerCustomer({
    required FirebaseProjectConfig config,
    required String fullName,
    required String username,
    required String email,
    required String password,
  }) async {
    _requireFunctionsConfig(config);
    final apiKey = config.apiKey.trim();
    final signUpUri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$apiKey',
    );
    final authJson = await _postJson(signUpUri, {
      'email': email.trim(),
      'password': password,
      'returnSecureToken': true,
    });

    final uid = (authJson['localId'] as String?) ?? '';
    final idToken = (authJson['idToken'] as String?) ?? '';
    final refreshToken = (authJson['refreshToken'] as String?) ?? '';
    final expiresIn =
        int.tryParse('${authJson['expiresIn'] ?? '3600'}') ?? 3600;
    final cleanUsername = username.trim().toLowerCase();

    try {
      await _postJson(
        config.buildBackendUri(
          '/api/v1/customers/profile/reserve',
          'reserveUsernameAndCreateProfile',
        ),
        config.useCloudRunApi
            ? {
                'full_name': fullName.trim(),
                'username': cleanUsername,
              }
            : {
                'fullName': fullName.trim(),
                'username': cleanUsername,
              },
        bearerToken: idToken,
        appCheckToken: config.appCheckToken,
      );
      await sendEmailVerification(config: config, idToken: idToken);
    } catch (e) {
      // Roll back Auth user cleanly if username reservation fails so no orphan
      // unprofiled auth record remains.
      try {
        final deleteUri = Uri.parse(
          'https://identitytoolkit.googleapis.com/v1/accounts:delete?key=$apiKey',
        );
        await _postJson(deleteUri, {'idToken': idToken});
      } catch (_) {}
      rethrow;
    }

    return FirebaseAuthSession(
      uid: uid,
      email: email.trim(),
      idToken: idToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
      emailVerified: false,
      fullName: fullName.trim(),
      username: cleanUsername,
      role: 'customer',
    );
  }

  @override
  Future<FirebaseAuthSession> signInCustomer({
    required FirebaseProjectConfig config,
    required String email,
    required String password,
  }) async {
    _requireAuthConfig(config);
    final apiKey = config.apiKey.trim();
    final signInUri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=$apiKey',
    );
    final authJson = await _postJson(signInUri, {
      'email': email.trim(),
      'password': password,
      'returnSecureToken': true,
    });

    final uid = (authJson['localId'] as String?) ?? '';
    final idToken = (authJson['idToken'] as String?) ?? '';
    final refreshToken = (authJson['refreshToken'] as String?) ?? '';
    final expiresIn =
        int.tryParse('${authJson['expiresIn'] ?? '3600'}') ?? 3600;

    final baseSession = FirebaseAuthSession(
      uid: uid,
      email: (authJson['email'] as String?)?.trim() ?? email.trim(),
      idToken: idToken,
      refreshToken: refreshToken,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );

    return reloadAccountStatus(config: config, session: baseSession);
  }

  @override
  Future<void> sendEmailVerification({
    required FirebaseProjectConfig config,
    required String idToken,
  }) async {
    _requireAuthConfig(config);
    final uri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=${config.apiKey.trim()}',
    );
    await _postJson(uri, {
      'requestType': 'VERIFY_EMAIL',
      'idToken': idToken,
    });
  }

  @override
  Future<FirebaseAuthSession> reloadAccountStatus({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    _requireAuthConfig(config);
    final lookupUri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:lookup?key=${config.apiKey.trim()}',
    );
    final lookup = await _postJson(lookupUri, {'idToken': session.idToken});
    final users = lookup['users'];
    var emailVerified = session.emailVerified;
    var displayName = session.fullName;
    var role = session.role;

    if (users is List && users.isNotEmpty && users.first is Map) {
      final u = users.first as Map;
      emailVerified = u['emailVerified'] == true;
      final dn = (u['displayName'] as String?)?.trim();
      if (dn != null && dn.isNotEmpty) displayName = dn;
      final customAttrsRaw = u['customAttributes'] as String?;
      if (customAttrsRaw != null && customAttrsRaw.isNotEmpty) {
        try {
          final attrs = jsonDecode(customAttrsRaw);
          if (attrs is Map && attrs['role'] is String) {
            role = (attrs['role'] as String).trim();
          }
        } catch (_) {}
      }
    }

    var fullName = displayName;
    var username = session.username;
    try {
      final profileUri = config.buildDatabaseRestUri(
        '/users/${session.uid}',
        idToken: session.idToken,
      );
      final profileData = await _getRtdbJson(profileUri);
      if (profileData is Map) {
        final fn = (profileData['fullName'] as String?)?.trim();
        final un = (profileData['username'] as String?)?.trim();
        if (fn != null && fn.isNotEmpty) fullName = fn;
        if (un != null && un.isNotEmpty) username = un;
      }
    } catch (_) {
      // Safe fallback if profile node not readable yet.
    }

    return session.copyWith(
      emailVerified: emailVerified,
      fullName: fullName,
      username: username,
      role: role,
    );
  }

  @override
  Future<void> sendPasswordResetEmail({
    required FirebaseProjectConfig config,
    required String email,
  }) async {
    _requireAuthConfig(config);
    final uri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=${config.apiKey.trim()}',
    );
    await _postJson(uri, {
      'requestType': 'PASSWORD_RESET',
      'email': email.trim(),
    });
  }

  @override
  Future<FirebaseAuthSession> refreshSession({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    _requireAuthConfig(config);
    if (session.refreshToken.trim().isEmpty) {
      throw const CustomerAuthException(
        'TOKEN_EXPIRED',
        'Your session has expired. Please sign in again.',
      );
    }
    final uri = Uri.parse(
      'https://securetoken.googleapis.com/v1/token?key=${config.apiKey.trim()}',
    );
    final json = await _postJson(uri, {
      'grant_type': 'refresh_token',
      'refresh_token': session.refreshToken,
    });
    final newToken = (json['id_token'] as String?) ?? '';
    final newRefresh = (json['refresh_token'] as String?) ?? session.refreshToken;
    final expiresIn =
        int.tryParse('${json['expires_in'] ?? '3600'}') ?? 3600;
    if (newToken.isEmpty) {
      throw const CustomerAuthException(
        'TOKEN_EXPIRED',
        'Session refresh failed. Please sign in again.',
      );
    }

    final refreshed = session.copyWith(
      idToken: newToken,
      refreshToken: newRefresh,
      expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
    );
    return reloadAccountStatus(config: config, session: refreshed);
  }

  @override
  Future<List<Esp32Device>> fetchOwnedDevices({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    _requireAuthConfig(config);
    if (config.useCloudRunApi && config.hasBackendFunctionsUrl) {
      final json = await _getJson(
        config.buildBackendUri('/api/v1/customers/me/devices', 'listDevices'),
        bearerToken: session.idToken,
        appCheckToken: config.appCheckToken,
      );
      final rawList = json['devices'];
      if (rawList is List) {
        return rawList
            .whereType<Map<String, dynamic>>()
            .map(
              (d) => Esp32Device.fromJson({
                ...d,
                'id': (d['device_id'] ?? d['id'] ?? '').toString(),
                'name': (d['display_name'] ?? d['name'] ?? d['device_id'] ?? '')
                    .toString(),
                'ownerUid': d['owner_uid'] ?? d['ownerUid'],
              }),
            )
            .where((d) => d.id.isNotEmpty && d.ownerUid == session.uid)
            .toList(growable: false);
      }
    }

    final indexUri = config.buildDatabaseRestUri(
      '/user_devices/${session.uid}',
      idToken: session.idToken,
    );
    final indexData = await _getRtdbJson(indexUri);
    if (indexData is! Map) {
      return const <Esp32Device>[];
    }

    final owned = <Esp32Device>[];
    for (final entry in indexData.entries) {
      if (entry.value != true) continue;
      final deviceId = entry.key.toString().trim();
      if (deviceId.isEmpty) continue;
      try {
        final devUri = config.buildDatabaseRestUri(
          '/devices/$deviceId',
          idToken: session.idToken,
        );
        final rawDev = await _getRtdbJson(devUri);
        if (rawDev is Map<String, dynamic>) {
          final merged = <String, dynamic>{
            ...rawDev,
            'id': deviceId,
            if (rawDev['metadata'] is Map<String, dynamic>)
              ...(rawDev['metadata'] as Map<String, dynamic>),
          };
          final device = Esp32Device.fromJson(merged);
          if (device.ownerUid == session.uid) {
            owned.add(device);
          }
        }
      } catch (_) {
        // Ignore devices denied by security rules.
      }
    }
    return owned;
  }

  @override
  Future<List<SensorReading>> fetchCloudDeviceHistory({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int limit = 200,
  }) async {
    _requireFunctionsConfig(config);
    final cleanId = Uri.encodeComponent(deviceId.trim());
    final uri = Uri.parse(
      '${config.normalizedFunctionsBaseUrl}/api/v1/devices/$cleanId/history?limit=$limit',
    );
    final json = await _getJson(
      uri,
      bearerToken: session.idToken,
      appCheckToken: config.appCheckToken,
    );
    final rows = json['records'];
    if (rows is! List) return const <SensorReading>[];
    final readings = <SensorReading>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final rawTs = row['event_timestamp_ms'];
      final receivedAt = (rawTs is num && rawTs > 0)
          ? DateTime.fromMillisecondsSinceEpoch(rawTs.toInt(), isUtc: true)
              .toLocal()
          : null;
      readings.add(
        SensorReading.fromFirebaseLiveData(row, receivedAt: receivedAt),
      );
    }
    return readings;
  }

  @override
  Future<Map<String, dynamic>> fetchCloudDeviceAnalytics({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    int days = 7,
  }) async {
    _requireFunctionsConfig(config);
    final cleanId = Uri.encodeComponent(deviceId.trim());
    final uri = Uri.parse(
      '${config.normalizedFunctionsBaseUrl}/api/v1/devices/$cleanId/analytics?days=$days',
    );
    return _getJson(
      uri,
      bearerToken: session.idToken,
      appCheckToken: config.appCheckToken,
    );
  }

  @override
  Future<Esp32Device> claimDeviceWithPairingCode({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String pairingCode,
    String? displayName,
    String? arrayZone,
  }) async {
    _requireFunctionsConfig(config);
    final payload = config.useCloudRunApi
        ? <String, dynamic>{
            'pairing_code': pairingCode.trim(),
            if (displayName != null && displayName.trim().isNotEmpty)
              'display_name': displayName.trim(),
            if (arrayZone != null && arrayZone.trim().isNotEmpty)
              'array_zone': arrayZone.trim(),
          }
        : <String, dynamic>{
            'pairingCode': pairingCode.trim(),
            if (displayName != null && displayName.trim().isNotEmpty)
              'displayName': displayName.trim(),
            if (arrayZone != null && arrayZone.trim().isNotEmpty)
              'arrayZone': arrayZone.trim(),
          };
    final json = await _postJson(
      config.buildBackendUri(
        '/api/v1/devices/pair',
        'claimDeviceWithPairingCode',
      ),
      payload,
      bearerToken: session.idToken,
      appCheckToken: config.appCheckToken,
    );
    final rawDevice = json['device'];
    if (rawDevice is Map<String, dynamic>) {
      return Esp32Device.fromJson(rawDevice);
    }
    final rawMeta = json['metadata'];
    final pairedId = (json['device_id'] as String?)?.trim() ?? '';
    if (rawMeta is Map<String, dynamic> && pairedId.isNotEmpty) {
      return Esp32Device.fromJson({
        ...rawMeta,
        'id': pairedId,
      });
    }
    throw const CustomerAuthException(
      'invalid-response',
      'Backend did not return a paired device record.',
    );
  }

  @override
  Future<void> transferDeviceOwnership({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
    required String deviceId,
    required String newOwnerUid,
  }) async {
    _requireFunctionsConfig(config);
    await _postJson(
      config.buildBackendUri(
        '/api/v1/admin/devices/transfer',
        'transferDeviceOwnership',
      ),
      config.useCloudRunApi
          ? {
              'device_id': deviceId.trim(),
              'new_owner_uid': newOwnerUid.trim(),
            }
          : {
              'deviceId': deviceId.trim(),
              'newOwnerUid': newOwnerUid.trim(),
            },
      bearerToken: session.idToken,
      appCheckToken: config.appCheckToken,
    );
  }

  @override
  Future<void> signOut() async {}
}
