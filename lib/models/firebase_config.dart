/// TelemetryConnectionMode — selects how Pristine Helio receives telemetry from
/// 6–20 ESP32-S3 solar monitoring devices.
enum TelemetryConnectionMode {
  /// Direct local Wi-Fi HTTP polling (`GET /api/sensors`) — preserved as a
  /// working local fallback when Firebase credentials are not yet configured
  /// or when testing a single ESP32 directly on a local network/hotspot.
  localHttpFallback,

  /// Production cloud architecture:
  /// ESP32-S3 devices → Wi-Fi router with internet → Firebase Realtime Database
  /// → Flutter Android & Windows applications (authenticated via Firebase Auth).
  firebaseRealtimeDb;

  /// Full human-readable display label for settings and status banners.
  String get title {
    switch (this) {
      case TelemetryConnectionMode.localHttpFallback:
        return 'Local ESP32 HTTP (/api/sensors Fallback)';
      case TelemetryConnectionMode.firebaseRealtimeDb:
        return 'Firebase Realtime Database (Cloud · 6–20 Units)';
    }
  }

  /// Compact badge label for header buttons and chips.
  String get shortLabel {
    switch (this) {
      case TelemetryConnectionMode.localHttpFallback:
        return 'Local HTTP';
      case TelemetryConnectionMode.firebaseRealtimeDb:
        return 'Firebase Cloud';
    }
  }
}

/// Configuration for connecting Pristine Helio to a customer's Firebase project
/// (Firebase Authentication + Firebase Realtime Database).
///
/// Never contains fabricated or hardcoded Firebase project credentials.
/// Populated either via `--dart-define` build variables or the in-app
/// Firebase Cloud & Auth setup screen.
class FirebaseProjectConfig {
  static const String defaultProjectId = 'pristine-helio-retrofit';
  static const String defaultDatabaseUrl =
      'https://pristine-helio-retrofit-default-rtdb.firebaseio.com';
  static const String defaultSolarMonitoringPath = '/SolarMonitoring';
  static const String defaultSolarMonitoringDeviceId = 'SOLAR_001';
  static const String defaultDevicesRootPath = '/devices';

  static const String envProjectId = String.fromEnvironment(
    'FIREBASE_PROJECT_ID',
    defaultValue: defaultProjectId,
  );
  static const String envApiKey =
      String.fromEnvironment('FIREBASE_API_KEY');
  static const String envDatabaseUrl = String.fromEnvironment(
    'FIREBASE_DATABASE_URL',
    defaultValue: defaultDatabaseUrl,
  );
  static const String envFunctionsUrl =
      String.fromEnvironment('FIREBASE_FUNCTIONS_URL');
  static const String envAppCheckToken =
      String.fromEnvironment('FIREBASE_APP_CHECK_TOKEN');
  static const String envSolarMonitoringPath = String.fromEnvironment(
    'FIREBASE_SOLAR_MONITORING_PATH',
    defaultValue: defaultSolarMonitoringPath,
  );
  static const String defaultLiveDataPath = '/solar_system/live_data';
  /// Default Spark free-tier history fetch limit (avoids downloading full archive).
  static const int defaultHistoryQueryLimit = 60;
  static const int defaultSparkStaleThresholdSeconds = 30;

  final TelemetryConnectionMode mode;
  final String projectId;
  final String apiKey;
  final String databaseUrl;
  final String backendFunctionsBaseUrl;
  final String appCheckToken;
  final bool useCloudRunApi;
  final String liveDataPath;
  final String solarMonitoringPath;
  final String solarMonitoringDeviceId;
  final int staleThresholdSeconds;
  final int offlineThresholdSeconds;

  const FirebaseProjectConfig({
    this.mode = TelemetryConnectionMode.localHttpFallback,
    this.projectId = envProjectId,
    this.apiKey = envApiKey,
    this.databaseUrl = envDatabaseUrl,
    this.backendFunctionsBaseUrl = envFunctionsUrl,
    this.appCheckToken = envAppCheckToken,
    this.useCloudRunApi = true,
    this.liveDataPath = defaultLiveDataPath,
    this.solarMonitoringPath = envSolarMonitoringPath,
    this.solarMonitoringDeviceId = defaultSolarMonitoringDeviceId,
    this.staleThresholdSeconds = 15,
    this.offlineThresholdSeconds = 30,
  });

  /// Returns `true` when a valid Firebase Realtime Database HTTPS URL has been
  /// configured (`https://<db>.firebaseio.com` or `https://<db>.firebasedatabase.app`).
  bool get hasDatabaseUrl {
    final url = normalizedDatabaseUrl;
    return url.startsWith('https://') &&
        (url.contains('.firebaseio.com') ||
            url.contains('.firebasedatabase.app'));
  }

  /// Returns `true` when Firebase Realtime Database is configured for streaming
  /// (and optional Firebase Auth when [apiKey] and [projectId] are provided).
  bool get isConfigured => hasDatabaseUrl;

  /// Returns `true` when Firebase Authentication credentials (Web API Key +
  /// Project ID + Database URL) are all populated.
  bool get isAuthConfigured =>
      projectId.trim().isNotEmpty &&
      apiKey.trim().isNotEmpty &&
      hasDatabaseUrl;

  String get normalizedFunctionsBaseUrl {
    final trimmed = backendFunctionsBaseUrl.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  bool get hasBackendFunctionsUrl =>
      normalizedFunctionsBaseUrl.startsWith('https://');

  /// True when operating strictly within Firebase Spark no-cost services
  /// (Firebase Auth + Realtime Database, zero Cloud Functions or Cloud Run).
  bool get isSparkFreeTierMode => !hasBackendFunctionsUrl;

  bool get hasAppCheckToken => appCheckToken.trim().isNotEmpty;

  Uri buildFunctionUri(String functionName) {
    return Uri.parse('$normalizedFunctionsBaseUrl/$functionName');
  }

  /// Resolves either the Cloud Run FastAPI `/api/v1/*` route or the legacy
  /// Cloud Functions endpoint depending on [useCloudRunApi].
  Uri buildBackendUri(String cloudRunPath, String legacyFunctionName) {
    if (!useCloudRunApi) {
      return buildFunctionUri(legacyFunctionName);
    }
    final cleanPath =
        cloudRunPath.startsWith('/') ? cloudRunPath : '/$cloudRunPath';
    return Uri.parse('$normalizedFunctionsBaseUrl$cleanPath');
  }

  String get normalizedLiveDataPath {
    final trimmed = liveDataPath.trim();
    if (trimmed.isEmpty) return defaultLiveDataPath;
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }

  String get normalizedSolarMonitoringPath {
    final trimmed = solarMonitoringPath.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.startsWith('/') ? trimmed : '/$trimmed';
  }

  bool get hasSolarMonitoringPath => normalizedSolarMonitoringPath.isNotEmpty;

  String buildDeviceNodePath(String deviceId) {
    final cleanId = deviceId.trim();
    return '$defaultDevicesRootPath/${cleanId.isEmpty ? defaultSolarMonitoringDeviceId : cleanId}';
  }

  String get normalizedDatabaseUrl {
    final trimmed = databaseUrl.trim();
    if (trimmed.isEmpty) return '';
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Uri buildDatabaseRestUri(String dbPath, {String? idToken, Map<String, String>? query}) {
    final base = Uri.parse(normalizedDatabaseUrl);
    final cleanPath = dbPath.startsWith('/') ? dbPath : '/$dbPath';
    final jsonPath = cleanPath.endsWith('.json') ? cleanPath : '$cleanPath.json';
    final params = <String, String>{
      if (idToken != null && idToken.isNotEmpty) 'auth': idToken,
      ...?query,
    };
    return base.replace(
      path: jsonPath,
      queryParameters: params.isEmpty ? null : params,
    );
  }

  FirebaseProjectConfig copyWith({
    TelemetryConnectionMode? mode,
    String? projectId,
    String? apiKey,
    String? databaseUrl,
    String? backendFunctionsBaseUrl,
    String? appCheckToken,
    bool? useCloudRunApi,
    String? liveDataPath,
    String? solarMonitoringPath,
    String? solarMonitoringDeviceId,
    int? staleThresholdSeconds,
    int? offlineThresholdSeconds,
  }) {
    return FirebaseProjectConfig(
      mode: mode ?? this.mode,
      projectId: projectId ?? this.projectId,
      apiKey: apiKey ?? this.apiKey,
      databaseUrl: databaseUrl ?? this.databaseUrl,
      backendFunctionsBaseUrl:
          backendFunctionsBaseUrl ?? this.backendFunctionsBaseUrl,
      appCheckToken: appCheckToken ?? this.appCheckToken,
      useCloudRunApi: useCloudRunApi ?? this.useCloudRunApi,
      liveDataPath: liveDataPath ?? this.liveDataPath,
      solarMonitoringPath: solarMonitoringPath ?? this.solarMonitoringPath,
      solarMonitoringDeviceId:
          solarMonitoringDeviceId ?? this.solarMonitoringDeviceId,
      staleThresholdSeconds:
          staleThresholdSeconds ?? this.staleThresholdSeconds,
      offlineThresholdSeconds:
          offlineThresholdSeconds ?? this.offlineThresholdSeconds,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'project_id': projectId.trim(),
        'api_key': apiKey.trim(),
        'database_url': normalizedDatabaseUrl,
        'functions_url': normalizedFunctionsBaseUrl,
        'app_check_token': appCheckToken.trim(),
        'use_cloud_run_api': useCloudRunApi,
        'live_data_path': normalizedLiveDataPath,
        'solar_monitoring_path': normalizedSolarMonitoringPath,
        'solar_monitoring_device_id': solarMonitoringDeviceId.trim(),
        'stale_threshold_seconds': staleThresholdSeconds,
        'offline_threshold_seconds': offlineThresholdSeconds,
      };

  factory FirebaseProjectConfig.fromJson(Map<String, dynamic> json) {
    final modeName = json['mode'] as String?;
    final mode = TelemetryConnectionMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => TelemetryConnectionMode.localHttpFallback,
    );
    final rawStale = json['stale_threshold_seconds'];
    final rawOffline = json['offline_threshold_seconds'];
    final rawLivePath = (json['live_data_path'] as String?)?.trim();
    final hasSolarMonKey = json.containsKey('solar_monitoring_path');
    final rawSolarMonPath = (json['solar_monitoring_path'] as String?)?.trim();
    final rawSolarMonDev =
        (json['solar_monitoring_device_id'] as String?)?.trim();
    final rawUseCloudRun = json['use_cloud_run_api'];
    final rawProjectId = (json['project_id'] as String?)?.trim();
    final rawDbUrl = (json['database_url'] as String?)?.trim();
    final rawApiKey = (json['api_key'] as String?)?.trim();

    return FirebaseProjectConfig(
      mode: mode,
      projectId: (rawProjectId != null && rawProjectId.isNotEmpty)
          ? rawProjectId
          : envProjectId,
      apiKey: (rawApiKey != null && rawApiKey.isNotEmpty) ? rawApiKey : envApiKey,
      databaseUrl:
          (rawDbUrl != null && rawDbUrl.isNotEmpty) ? rawDbUrl : envDatabaseUrl,
      backendFunctionsBaseUrl:
          (json['functions_url'] as String?)?.trim() ?? envFunctionsUrl,
      appCheckToken:
          (json['app_check_token'] as String?)?.trim() ?? envAppCheckToken,
      useCloudRunApi: rawUseCloudRun is bool ? rawUseCloudRun : true,
      liveDataPath: (rawLivePath != null && rawLivePath.isNotEmpty)
          ? rawLivePath
          : defaultLiveDataPath,
      solarMonitoringPath: hasSolarMonKey
          ? (rawSolarMonPath ?? '')
          : envSolarMonitoringPath,
      solarMonitoringDeviceId:
          (rawSolarMonDev != null && rawSolarMonDev.isNotEmpty)
              ? rawSolarMonDev
              : defaultSolarMonitoringDeviceId,
      staleThresholdSeconds: (rawStale is int && rawStale >= 3) ? rawStale : 15,
      offlineThresholdSeconds:
          (rawOffline is int && rawOffline >= 6) ? rawOffline : 30,
    );
  }
}

/// Authenticated Firebase user session returned by Firebase Authentication.
/// Never stores plaintext passwords.
class FirebaseAuthSession {
  final String uid;
  final String email;
  final String idToken;
  final String refreshToken;
  final DateTime expiresAt;
  final bool emailVerified;
  final String fullName;
  final String username;
  final String role;

  const FirebaseAuthSession({
    required this.uid,
    required this.email,
    required this.idToken,
    required this.refreshToken,
    required this.expiresAt,
    this.emailVerified = false,
    this.fullName = '',
    this.username = '',
    this.role = 'customer',
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  bool get isAdmin => role.trim().toLowerCase() == 'admin';

  FirebaseAuthSession copyWith({
    String? email,
    String? idToken,
    String? refreshToken,
    DateTime? expiresAt,
    bool? emailVerified,
    String? fullName,
    String? username,
    String? role,
  }) {
    return FirebaseAuthSession(
      uid: uid,
      email: email ?? this.email,
      idToken: idToken ?? this.idToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAt: expiresAt ?? this.expiresAt,
      emailVerified: emailVerified ?? this.emailVerified,
      fullName: fullName ?? this.fullName,
      username: username ?? this.username,
      role: role ?? this.role,
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'email': email,
        'id_token': idToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt.toIso8601String(),
        'email_verified': emailVerified,
        'full_name': fullName,
        'username': username,
        'role': role,
      };

  factory FirebaseAuthSession.fromJson(Map<String, dynamic> json) {
    final uid = (json['uid'] as String?)?.trim();
    final email = (json['email'] as String?)?.trim();
    final token = (json['id_token'] as String?)?.trim();
    final refresh = (json['refresh_token'] as String?)?.trim() ?? '';
    final expRaw = json['expires_at'] as String?;
    if (uid == null || uid.isEmpty || email == null || token == null) {
      throw const FormatException('Invalid stored FirebaseAuthSession.');
    }
    return FirebaseAuthSession(
      uid: uid,
      email: email,
      idToken: token,
      refreshToken: refresh,
      expiresAt: (expRaw != null ? DateTime.tryParse(expRaw) : null) ??
          DateTime.now().add(const Duration(hours: 1)),
      emailVerified: json['email_verified'] == true,
      fullName: (json['full_name'] as String?)?.trim() ?? '',
      username: (json['username'] as String?)?.trim().toLowerCase() ?? '',
      role: (json['role'] as String?)?.trim() ?? 'customer',
    );
  }
}
