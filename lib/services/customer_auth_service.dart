import 'dart:collection';
import 'dart:convert';

import '../models/esp32_device.dart';
import '../models/firebase_config.dart';
import '../models/sensor_reading.dart';
import 'platform_http.dart';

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
        'spark-mode-no-functions',
        'This action requires an optional backend URL. On the Firebase Spark free tier, '
        'assign device ownership directly in Firebase Realtime Database '
        '(/devices/{deviceId}/ownerUid and /user_devices/{uid}).',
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
      case 'QUOTA_EXCEEDED':
      case 'BANDWIDTH_LIMIT_EXCEEDED':
      case 'EXCEEDED_QUOTA':
      case 'HTTP_429':
      case 'HTTP_402':
      case 'HTTP_503':
        return 'Firebase Spark free-tier quota limit reached. Cached readings and Open-Meteo environmental data remain available.';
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
    try {
      final resp = await performPlatformHttp(
        method: 'POST',
        uri: uri,
        headers: {
          'Content-Type': 'application/json',
          if (bearerToken != null && bearerToken.isNotEmpty)
            'Authorization': 'Bearer $bearerToken',
          if (appCheckToken != null && appCheckToken.trim().isNotEmpty)
            'X-Firebase-AppCheck': appCheckToken.trim(),
        },
        body: jsonEncode(payload),
        timeout: const Duration(seconds: 8),
      );
      final body = resp.body;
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
    }
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    String? bearerToken,
    String? appCheckToken,
  }) async {
    try {
      final resp = await performPlatformHttp(
        method: 'GET',
        uri: uri,
        headers: {
          'Accept': 'application/json',
          if (bearerToken != null && bearerToken.isNotEmpty)
            'Authorization': 'Bearer $bearerToken',
          if (appCheckToken != null && appCheckToken.trim().isNotEmpty)
            'X-Firebase-AppCheck': appCheckToken.trim(),
        },
        timeout: const Duration(seconds: 8),
      );
      final body = resp.body;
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
    }
  }

  Future<dynamic> _getRtdbJson(Uri uri) async {
    try {
      final resp = await performPlatformHttp(
        method: 'GET',
        uri: uri,
        headers: const {'Accept': 'application/json'},
        timeout: const Duration(seconds: 8),
      );
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw const CustomerAuthException(
          'PERMISSION_DENIED',
          'Permission denied reading authorized Firebase records.',
        );
      }
      if (resp.statusCode == 429 ||
          resp.statusCode == 402 ||
          resp.statusCode == 503) {
        throw CustomerAuthException(
          'QUOTA_EXCEEDED',
          'Firebase Spark free-tier quota limit reached (HTTP ${resp.statusCode}). '
          'Cached readings and Open-Meteo environmental data remain available.',
        );
      }
      if (resp.statusCode != 200) {
        throw CustomerAuthException(
          'HTTP_${resp.statusCode}',
          'Firebase Realtime Database returned HTTP ${resp.statusCode}.',
        );
      }
      return jsonDecode(resp.body);
    } on CustomerAuthException {
      rethrow;
    } catch (e) {
      throw CustomerAuthException(
        'network-error',
        'Unable to reach Firebase Realtime Database: $e',
      );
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
    if (config.hasBackendFunctionsUrl) {
      _requireFunctionsConfig(config);
    } else {
      // Spark free-tier native registration: direct Firebase Auth + RTDB profile
      // without requiring Cloud Functions or Cloud Run (Blaze).
      _requireAuthConfig(config);
    }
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
      if (config.hasBackendFunctionsUrl) {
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
      } else {
        // Spark no-cost flow: update displayName via Firebase Auth and save
        // minimal profile in RTDB /users/{uid} (never stores password or role).
        final updateAuthUri = Uri.parse(
          'https://identitytoolkit.googleapis.com/v1/accounts:update?key=$apiKey',
        );
        try {
          await _postJson(updateAuthUri, {
            'idToken': idToken,
            'displayName': fullName.trim(),
            'returnSecureToken': false,
          });
        } catch (_) {}

        try {
          final profileUri = config.buildDatabaseRestUri(
            '/users/$uid',
            idToken: idToken,
          );
          await performPlatformHttp(
            method: 'PUT',
            uri: profileUri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'uid': uid,
              'fullName': fullName.trim(),
              'username': cleanUsername,
              'email': email.trim(),
              'createdAt': DateTime.now().toUtc().toIso8601String(),
            }),
            timeout: const Duration(seconds: 8),
          );
        } catch (_) {
          // Non-fatal if RTDB rules restrict direct customer writes to /users.
        }
      }
      await sendEmailVerification(config: config, idToken: idToken);
    } catch (e) {
      // Roll back Auth user cleanly if profile reservation fails so no orphan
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

  /// Validates strictly whether [rawDeviceNode] (from `/devices/{deviceId}`)
  /// belongs to [uid] without ever claiming an unowned device or another
  /// customer's device.
  ///
  /// Supports:
  /// 1. Explicit `ownerUid` on `/devices/{deviceId}` (or `metadata.ownerUid`).
  /// 2. Root `/user_devices/{uid}/{deviceId}: true` ([isMappedInRootUserDevices])
  ///    provided `/devices/{deviceId}` is not owned by a different UID.
  /// 3. Nested `/devices/{deviceId}/user_devices` mapping [uid] provided
  ///    `/devices/{deviceId}` is not owned by a different UID.
  static bool validateDeviceOwnership(
    Map<String, dynamic> rawDeviceNode,
    String uid, {
    bool isMappedInRootUserDevices = false,
  }) {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return false;

    final metadata = rawDeviceNode['metadata'] is Map
        ? rawDeviceNode['metadata'] as Map
        : null;
    final rawOwner = rawDeviceNode['ownerUid'] ??
        rawDeviceNode['owner_uid'] ??
        metadata?['ownerUid'] ??
        metadata?['owner_uid'];
    final explicitOwnerUid = rawOwner?.toString().trim() ?? '';

    // Rule 1: Never claim a device explicitly owned by another customer.
    if (explicitOwnerUid.isNotEmpty) {
      return explicitOwnerUid == cleanUid;
    }

    // Rule 2: Authenticated read of `/user_devices/{uid}` confirmed `{deviceId: true}`.
    if (isMappedInRootUserDevices) {
      return true;
    }

    // Rule 3: When ownerUid is absent and root `/user_devices/{uid}` is absent,
    // require an explicit mapping inside `/devices/{deviceId}/user_devices`.
    final nestedUserDevices = rawDeviceNode['user_devices'];
    if (nestedUserDevices is Map) {
      final direct = nestedUserDevices[cleanUid];
      if (direct == true) return true;
      if (direct is Map && direct['active'] != false) return true;
      final mappedOwner = (nestedUserDevices['uid'] ??
              nestedUserDevices['ownerUid'] ??
              nestedUserDevices['owner_uid'])
          ?.toString()
          .trim();
      if (mappedOwner == cleanUid) return true;
      return false;
    }
    if (nestedUserDevices is List) {
      return nestedUserDevices.any((e) => e?.toString().trim() == cleanUid);
    }

    return false;
  }

  /// Extracts the newest reading from a raw `/devices/{deviceId}` JSON node
  /// checking `latest`, `sensorData`, and `telemetry`.
  static SensorReading? _extractInitialReadingFromDeviceNode(
    Map<String, dynamic> rawDev,
  ) {
    Map<dynamic, dynamic>? candidate;
    final latest = rawDev['latest'];
    if (latest is Map && latest.isNotEmpty) {
      candidate = latest;
    }
    if (candidate == null && rawDev['sensorData'] is Map) {
      final sd = rawDev['sensorData'] as Map;
      if (sd.isNotEmpty) {
        final hasNestedMaps = sd.values.any((v) => v is Map);
        if (hasNestedMaps) {
          final keys = sd.keys.map((k) => k.toString()).toList()..sort();
          for (final k in keys.reversed) {
            final v = sd[k];
            if (v is Map && v.isNotEmpty) {
              candidate = v;
              break;
            }
          }
        } else {
          candidate = sd;
        }
      }
    }
    if (candidate == null && rawDev['telemetry'] is Map) {
      final tel = rawDev['telemetry'] as Map;
      if (tel.isNotEmpty) candidate = tel;
    }
    if (candidate == null) return null;
    try {
      final reading = SensorReading.fromFirebaseDeviceTelemetry(candidate);
      return reading.activeChannelCount > 0 ? reading : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<Esp32Device>> fetchOwnedDevices({
    required FirebaseProjectConfig config,
    required FirebaseAuthSession session,
  }) async {
    _requireAuthConfig(config);
    if (config.useCloudRunApi && config.hasBackendFunctionsUrl) {
      try {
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
                  'name':
                      (d['display_name'] ?? d['name'] ?? d['device_id'] ?? '')
                          .toString(),
                  'ownerUid': d['owner_uid'] ?? d['ownerUid'],
                }),
              )
              .where((d) => d.id.isNotEmpty && d.ownerUid == session.uid)
              .toList(growable: false);
        }
      } on CustomerAuthException catch (e) {
        if (e.code == 'UNAUTHENTICATED' || e.code == 'FORBIDDEN') rethrow;
      } catch (_) {
        // Fall back to direct Firebase RTDB ownership resolution below.
      }
    }

    // 1. Collect candidate device IDs from root `/user_devices/{uid}` (existing
    //    multi-device index) without aborting if root index is absent/denied.
    final candidateIds = LinkedHashSet<String>();
    final rootMappedIds = <String>{};
    try {
      final indexUri = config.buildDatabaseRestUri(
        '/user_devices/${session.uid}',
        idToken: session.idToken,
      );
      final indexData = await _getRtdbJson(indexUri);
      if (indexData is Map) {
        for (final entry in indexData.entries) {
          final isActive = entry.value == true ||
              (entry.value is Map && entry.value['active'] != false);
          if (!isActive) continue;
          final deviceId = entry.key.toString().trim();
          if (deviceId.isNotEmpty) {
            candidateIds.add(deviceId);
            rootMappedIds.add(deviceId);
          }
        }
      }
    } catch (_) {
      // Root `/user_devices/{uid}` may be absent when ownership lives under
      // `/devices/{deviceId}/user_devices`. Still probe the configured device
      // ID below under Firebase security rules using the customer's idToken.
    }

    // 2. Always include the configured device ID (default `SOLAR_001`) so a
    //    device mapped via `/devices/SOLAR_001/ownerUid` or nested
    //    `/devices/SOLAR_001/user_devices` is securely discovered.
    final configuredDeviceId = config.solarMonitoringDeviceId.trim().isNotEmpty
        ? config.solarMonitoringDeviceId.trim()
        : FirebaseProjectConfig.defaultSolarMonitoringDeviceId;
    if (configuredDeviceId.isNotEmpty) {
      candidateIds.add(configuredDeviceId);
    }

    final owned = <Esp32Device>[];
    for (final deviceId in candidateIds) {
      try {
        final devUri = config.buildDatabaseRestUri(
          '/devices/$deviceId',
          idToken: session.idToken,
        );
        final rawDev = await _getRtdbJson(devUri);
        final isRootMapped = rootMappedIds.contains(deviceId);
        if (rawDev is Map<String, dynamic>) {
          if (!validateDeviceOwnership(
            rawDev,
            session.uid,
            isMappedInRootUserDevices: isRootMapped,
          )) {
            continue;
          }
          final metadata = rawDev['metadata'] is Map
              ? Map<String, dynamic>.from(rawDev['metadata'] as Map)
              : null;
          final merged = <String, dynamic>{
            ...rawDev,
            if (metadata != null) ...metadata,
            'id': deviceId,
            'ownerUid': session.uid,
          };
          final initialReading = _extractInitialReadingFromDeviceNode(rawDev);
          final device = Esp32Device.fromJson(merged).copyWith(
            ownerUid: session.uid,
            lastReading: initialReading,
          );
          owned.add(device);
        } else if (rawDev == null && isRootMapped) {
          // Device is explicitly assigned in `/user_devices/{uid}/{deviceId}: true`
          // even before `/devices/{deviceId}/metadata` is populated.
          owned.add(
            Esp32Device(
              id: deviceId,
              name: deviceId == 'SOLAR_001' ? 'Solar Unit 01' : deviceId,
              ownerUid: session.uid,
            ),
          );
        }
      } catch (_) {
        // Ignore devices denied by Firebase security rules (HTTP 401/403).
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
