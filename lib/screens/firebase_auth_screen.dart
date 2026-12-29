import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/firebase_config.dart';
import '../providers/esp32_provider.dart';
import '../services/firebase_realtime_service.dart';
import '../widgets/label_value_row.dart';
import '../widgets/section_header.dart';
import '../widgets/status_chip.dart';

/// FirebaseAuthScreen — configures Firebase Realtime Database & Firebase
/// Authentication for monitoring 6–20 ESP32-S3 solar units (`SOLAR_001`,
/// `SOLAR_002`, `SOLAR_003`, …) directly over an internet-connected Wi-Fi
/// router without introducing any intermediate gateway hardware.
class FirebaseAuthScreen extends StatefulWidget {
  const FirebaseAuthScreen({super.key});

  @override
  State<FirebaseAuthScreen> createState() => _FirebaseAuthScreenState();
}

class _FirebaseAuthScreenState extends State<FirebaseAuthScreen> {
  late TelemetryConnectionMode _mode;
  late TextEditingController _projectIdCtrl;
  late TextEditingController _apiKeyCtrl;
  late TextEditingController _dbUrlCtrl;
  late TextEditingController _functionsUrlCtrl;
  late TextEditingController _emailCtrl;
  late TextEditingController _passwordCtrl;
  late TextEditingController _staleSecCtrl;
  late TextEditingController _offlineSecCtrl;
  late TextEditingController _solarMonitoringPathCtrl;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final esp32 = context.read<Esp32Provider>();
    final cfg = esp32.firebaseConfig;
    _mode = cfg.mode;
    _projectIdCtrl = TextEditingController(text: cfg.projectId);
    _apiKeyCtrl = TextEditingController(text: cfg.apiKey);
    _dbUrlCtrl = TextEditingController(text: cfg.databaseUrl);
    _functionsUrlCtrl =
        TextEditingController(text: cfg.backendFunctionsBaseUrl);
    _emailCtrl = TextEditingController(text: esp32.authSession?.email ?? '');
    _passwordCtrl = TextEditingController();
    _staleSecCtrl = TextEditingController(text: '${cfg.staleThresholdSeconds}');
    _offlineSecCtrl =
        TextEditingController(text: '${cfg.offlineThresholdSeconds}');
    _solarMonitoringPathCtrl =
        TextEditingController(text: cfg.solarMonitoringPath);
  }

  @override
  void dispose() {
    _projectIdCtrl.dispose();
    _apiKeyCtrl.dispose();
    _dbUrlCtrl.dispose();
    _functionsUrlCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _staleSecCtrl.dispose();
    _offlineSecCtrl.dispose();
    _solarMonitoringPathCtrl.dispose();
    super.dispose();
  }

  FirebaseProjectConfig? _buildConfig() {
    final esp32 = context.read<Esp32Provider>();
    final staleSec = int.tryParse(_staleSecCtrl.text.trim()) ?? 15;
    final offlineSec = int.tryParse(_offlineSecCtrl.text.trim()) ?? 30;
    if (staleSec < 3 || offlineSec <= staleSec) {
      setState(
        () => _validationError =
            'Offline threshold must be greater than stale threshold (min 3s).',
      );
      return null;
    }
    setState(() => _validationError = null);
    return esp32.firebaseConfig.copyWith(
      mode: _mode,
      projectId: _projectIdCtrl.text.trim(),
      apiKey: _apiKeyCtrl.text.trim(),
      databaseUrl: _dbUrlCtrl.text.trim(),
      backendFunctionsBaseUrl: _functionsUrlCtrl.text.trim(),
      solarMonitoringPath: _solarMonitoringPathCtrl.text.trim(),
      staleThresholdSeconds: staleSec,
      offlineThresholdSeconds: offlineSec,
    );
  }

  Future<void> _saveConfiguration(Esp32Provider esp32) async {
    final cfg = _buildConfig();
    if (cfg == null) return;
    await esp32.updateFirebaseConfig(cfg, autoStartStream: true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Saved Firebase configuration (${cfg.mode.title})'),
      ),
    );
  }

  Future<void> _connectFirebaseStream(Esp32Provider esp32) async {
    final cfg = _buildConfig();
    if (cfg != null) {
      await esp32.updateFirebaseConfig(cfg, autoStartStream: false);
    }
    await esp32.startFirebaseLiveStream();
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final devices = esp32.devices;
    final auth = esp32.authSession;

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        backgroundColor: AppTheme.bgDeep,
        elevation: 0,
        title: const Text(
          'Firebase Cloud & Authentication',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Connect 6–20 ESP32-S3 solar units (SOLAR_001, SOLAR_002, SOLAR_003, …) via your Wi-Fi router directly to Firebase Realtime Database with authenticated user access.',
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecond,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 18),
                const SectionHeader(
                  title: '1. Telemetry Architecture Mode',
                  icon: Icons.cloud_sync_rounded,
                ),
                _ConnectionModeSelector(
                  selectedMode: _mode,
                  onSelect: (m) => setState(() => _mode = m),
                ),
                const SizedBox(height: 18),
                const SectionHeader(
                  title: '2. Firebase Project Configuration',
                  icon: Icons.settings_applications_rounded,
                ),
                Container(
                  decoration: AppTheme.cardDecoration(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Firebase Realtime Database Credentials',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          StatusChip(
                            label: esp32.isFirebaseConfigured
                                ? 'Configured'
                                : 'Setup Required',
                            type: esp32.isFirebaseConfigured
                                ? StatusType.online
                                : StatusType.warning,
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Enter your Firebase Project ID, Web API Key, and Realtime Database URL from the Firebase Console (Project Settings → General & Realtime Database).',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecond,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('firebase_project_id_field'),
                        controller: _projectIdCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Firebase Project ID',
                          hintText: FirebaseProjectConfig.defaultProjectId,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('firebase_api_key_field'),
                        controller: _apiKeyCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Firebase Web API Key',
                          hintText: 'AIzaSy...',
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('firebase_database_url_field'),
                        controller: _dbUrlCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Firebase Realtime Database URL',
                          hintText: FirebaseProjectConfig.defaultDatabaseUrl,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('firebase_solar_monitoring_path_field'),
                        controller: _solarMonitoringPathCtrl,
                        decoration: const InputDecoration(
                          labelText: 'SolarMonitoring RTDB Path',
                          hintText:
                              FirebaseProjectConfig.defaultSolarMonitoringPath,
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        key: const Key('firebase_functions_url_field'),
                        controller: _functionsUrlCtrl,
                        decoration: const InputDecoration(
                          labelText:
                              'Cloud Run FastAPI / Functions Base URL (HTTPS)',
                          hintText:
                              'https://pristine-helio-backend-xxxxx-uc.a.run.app',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              key: const Key('stale_threshold_field'),
                              controller: _staleSecCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Stale Warning Threshold (s)',
                                hintText: '15',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              key: const Key('offline_threshold_field'),
                              controller: _offlineSecCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Offline Timeout Threshold (s)',
                                hintText: '30',
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (_validationError != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          _validationError!,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.accentRed,
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          key: const Key('save_firebase_config_button'),
                          onPressed: () => _saveConfiguration(esp32),
                          icon: const Icon(Icons.save_rounded, size: 16),
                          label: const Text('Save Firebase Project Configuration'),
                        ),
                      ),
                      if (esp32.firebaseConfig.mode ==
                              TelemetryConnectionMode.firebaseRealtimeDb &&
                          esp32.firebaseConfig.hasDatabaseUrl) ...[
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            key: const Key('connect_firebase_stream_button'),
                            onPressed: () => _connectFirebaseStream(esp32),
                            icon: const Icon(Icons.sensors_rounded, size: 16),
                            label: const Text('Connect / Reconnect Firebase Stream'),
                          ),
                        ),
                        if (esp32.ownershipBlockedNotice != null ||
                            esp32.lastError != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const Key('firebase_setup_stream_error'),
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppTheme.accentRed.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color:
                                    AppTheme.accentRed.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              esp32.ownershipBlockedNotice ?? esp32.lastError!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.accentRed,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                const SectionHeader(
                  title: '3. Operator Login & Firebase Authentication',
                  icon: Icons.verified_user_rounded,
                ),
                Container(
                  decoration: AppTheme.cardDecoration(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              esp32.isAuthenticated
                                  ? 'Signed in as ${auth!.email}'
                                  : 'Operator Sign-In Required for Cloud Streams',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          StatusChip(
                            label: esp32.isAuthenticated
                                ? (esp32.isFirebaseStreaming
                                    ? 'Streaming Live'
                                    : 'Authenticated')
                                : 'Signed Out',
                            type: esp32.isAuthenticated
                                ? StatusType.online
                                : StatusType.standby,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (esp32.isAuthenticated) ...[
                        LabelValueRow(
                          icon: Icons.person_outline_rounded,
                          label: 'Authenticated email',
                          value: auth!.email,
                        ),
                        LabelValueRow(
                          icon: Icons.fingerprint_rounded,
                          label: 'Firebase Auth UID',
                          value: auth.uid,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('sync_devices_to_firebase_button'),
                                onPressed: () async {
                                  try {
                                    final count =
                                        await esp32.syncDevicesToFirebase();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Synced $count device(s) to Firebase Realtime Database',
                                        ),
                                      ),
                                    );
                                  } on FirebaseServiceException catch (e) {
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text(e.message)),
                                    );
                                  }
                                },
                                icon: const Icon(Icons.cloud_upload_rounded, size: 16),
                                label: const Text('Sync Devices to Firebase'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('firebase_sign_out_button'),
                                onPressed: esp32.signOutFromFirebase,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppTheme.accentRed,
                                ),
                                icon: const Icon(Icons.logout_rounded, size: 16),
                                label: const Text('Sign Out'),
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        TextField(
                          key: const Key('firebase_email_field'),
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: const InputDecoration(
                            labelText: 'Operator Email Address',
                            hintText: 'operator@pristinehelio.com',
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('firebase_password_field'),
                          controller: _passwordCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Password',
                            hintText: 'Minimum 6 characters',
                          ),
                        ),
                        if (esp32.firebaseAuthError != null) ...[
                          const SizedBox(height: 10),
                          Text(
                            esp32.firebaseAuthError!,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.accentRed,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                key: const Key('firebase_sign_in_button'),
                                onPressed: esp32.isAuthenticating
                                    ? null
                                    : () async {
                                        final cfg = _buildConfig();
                                        if (cfg != null) {
                                          await esp32.updateFirebaseConfig(cfg);
                                        }
                                        await esp32.signInToFirebase(
                                          email: _emailCtrl.text,
                                          password: _passwordCtrl.text,
                                        );
                                      },
                                icon: const Icon(Icons.login_rounded, size: 16),
                                label: Text(
                                  esp32.isAuthenticating
                                      ? 'Signing In…'
                                      : 'Sign In',
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('firebase_sign_up_button'),
                                onPressed: esp32.isAuthenticating
                                    ? null
                                    : () async {
                                        final cfg = _buildConfig();
                                        if (cfg != null) {
                                          await esp32.updateFirebaseConfig(cfg);
                                        }
                                        await esp32.signUpForFirebase(
                                          email: _emailCtrl.text,
                                          password: _passwordCtrl.text,
                                        );
                                      },
                                icon: const Icon(
                                  Icons.person_add_alt_1_rounded,
                                  size: 16,
                                ),
                                label: const Text('Create Account'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SectionHeader(
                  title:
                      '4. Multi-Device Realtime Database Tree (${devices.length} Registered)',
                  icon: Icons.account_tree_rounded,
                ),
                Container(
                  decoration: AppTheme.cardDecoration(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Each ESP32-S3 writes strictly to its own authorized Firebase Realtime Database node (/devices/SOLAR_00X and /history/SOLAR_00X):',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecond,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (var i = 0; i < devices.length; i++) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.developer_board_rounded,
                              size: 16,
                              color: AppTheme.deepBurgundy,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${devices[i].id} · ${devices[i].name} (${devices[i].normalizedArrayZone})',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                  Text(
                                    'Telemetry: ${devices[i].firebaseTelemetryPath}\n'
                                    'Status & Last-Seen: ${devices[i].firebaseStatusPath}\n'
                                    'History: ${devices[i].firebaseHistoryPath}\n'
                                    'HTTPS Ingest: /api/v1/ingest/telemetry (10s -> Pub/Sub -> BigQuery)',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textSecond,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            StatusChip(
                              label: esp32
                                      .sessionFor(devices[i].id)
                                      ?.profileStateLabel ??
                                  'Offline',
                              type: (esp32
                                          .sessionFor(devices[i].id)
                                          ?.isConnected ??
                                      false)
                                  ? StatusType.online
                                  : StatusType.standby,
                            ),
                          ],
                        ),
                        if (i < devices.length - 1)
                          const Divider(height: 14, color: AppTheme.divider),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConnectionModeSelector extends StatelessWidget {
  final TelemetryConnectionMode selectedMode;
  final ValueChanged<TelemetryConnectionMode> onSelect;

  const _ConnectionModeSelector({
    required this.selectedMode,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    const options = [
      (
        TelemetryConnectionMode.firebaseRealtimeDb,
        Key('mode_firebase_realtime_db'),
        'Firebase Realtime Database (Cloud Stream · 6–20 ESP32 Units)',
        'ESP32-S3 devices publish over Wi-Fi router with internet to Firebase Realtime Database (/devices/SOLAR_001..020) and stream live to Android & Windows.',
        Icons.cloud_done_rounded,
      ),
      (
        TelemetryConnectionMode.localHttpFallback,
        Key('mode_local_http_fallback'),
        'Direct Local ESP32 HTTP (/api/sensors Working Fallback)',
        'Polls GET /api/sensors directly over local Wi-Fi when testing an individual ESP32 before Firebase credentials are configured.',
        Icons.wifi_tethering_rounded,
      ),
    ];

    return Container(
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            Builder(
              builder: (context) {
                final (mode, key, title, subtitle, icon) = options[i];
                final isSel = mode == selectedMode;
                return InkWell(
                  key: key,
                  onTap: () => onSelect(mode),
                  borderRadius: BorderRadius.circular(18),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          isSel
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          color: isSel
                              ? AppTheme.deepBurgundy
                              : AppTheme.textSecond,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Icon(icon, color: AppTheme.deepBurgundy, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: isSel
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecond,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (i < options.length - 1)
              const Divider(height: 1, color: AppTheme.divider),
          ],
        ],
      ),
    );
  }
}
