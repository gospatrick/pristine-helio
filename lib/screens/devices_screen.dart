import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/esp32_device.dart';
import '../models/sensor_reading.dart';
import '../providers/esp32_provider.dart';
import '../services/esp32_service.dart';
import '../services/platform_http.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/label_value_row.dart';
import '../widgets/section_header.dart';
import '../widgets/status_chip.dart';
import 'add_device_pairing_screen.dart';
import 'firebase_auth_screen.dart';

class DevicesScreen extends StatelessWidget {
  static const MethodChannel _systemSettingsChannel =
      MethodChannel('com.pristinehelio/system_settings');

  const DevicesScreen({super.key});

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'No data received yet';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _formatSessionTimestamp(Esp32DeviceSession session) {
    if (session.isFreshnessUnverified) return 'Freshness unverified';
    return _formatTimestamp(session.lastUpdated);
  }

  Future<void> _handleTestConnection(
    BuildContext context,
    Esp32Provider esp32,
    String deviceId,
  ) async {
    final result = await esp32.testDeviceConnection(deviceId);
    if (!context.mounted) return;
    _showTestResultDialog(context, result);
  }

  void _showTestResultDialog(
    BuildContext context,
    ConnectionTestResult result,
  ) {
    IconData icon;
    Color color;
    switch (result.status) {
      case ConnectionDiagnosticStatus.success:
        icon = Icons.check_circle_rounded;
        color = AppTheme.accentGreen;
        break;
      case ConnectionDiagnosticStatus.noRouteToHost:
        icon = Icons.wifi_off_rounded;
        color = AppTheme.accentRed;
        break;
      case ConnectionDiagnosticStatus.timeout:
        icon = Icons.timer_off_rounded;
        color = AppTheme.accentRed;
        break;
      case ConnectionDiagnosticStatus.httpError:
        icon = Icons.error_outline_rounded;
        color = AppTheme.accentRed;
        break;
      case ConnectionDiagnosticStatus.invalidJson:
        icon = Icons.data_object_rounded;
        color = AppTheme.accentRed;
        break;
      case ConnectionDiagnosticStatus.invalidConfig:
        icon = Icons.tune_rounded;
        color = AppTheme.accentRed;
        break;
      case ConnectionDiagnosticStatus.unknownError:
        icon = Icons.warning_amber_rounded;
        color = AppTheme.accentRed;
        break;
    }

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                result.title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (result.endpoint != null) ...[
                Text(
                  'Endpoint: ${result.endpoint}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecond,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (result.latency != null) ...[
                Text(
                  'Response Latency: ${result.latencyText}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecond,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                result.message,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                  height: 1.4,
                ),
              ),
              if (result.suggestion != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: color.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.lightbulb_outline_rounded,
                            size: 16,
                            color: color,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            result.isSuccess
                                ? 'Telemetry Verified'
                                : 'Troubleshooting Steps',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        result.suggestion!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            key: const Key('close_test_result_dialog_button'),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// Guides the user through connecting to the ESP32's Wi-Fi hotspot in
  /// Android or Windows system settings (without attempting unauthorized
  /// silent Wi-Fi switching), then provides an in-dialog Test Connection
  /// action to verify `/api/sensors`.
  Future<void> _showHotspotConnectionGuide(
    BuildContext context,
    Esp32Provider esp32,
    Esp32Device device,
  ) async {
    ConnectionTestResult? testResult;
    bool isTesting = false;
    final isWindowsDesktop =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
    final isAndroidDevice =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Row(
            children: [
              const Icon(
                Icons.wifi_tethering_rounded,
                color: AppTheme.primaryDarkBlue,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Connect to ${device.name}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.bgDeep,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.divider),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Target ESP32 Hotspot Profile',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryDarkBlue,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            key: const Key('copy_hotspot_ssid_button'),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(
                                  text: device.normalizedHotspotSsid,
                                ),
                              );
                              if (!ctx.mounted) return;
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Copied SSID "${device.normalizedHotspotSsid}"',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 14),
                            label: const Text('Copy SSID'),
                          ),
                        ],
                      ),
                      Text(
                        'Hotspot SSID: ${device.normalizedHotspotSsid}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Sensor Endpoint: ${device.endpointUrl}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecond,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Step 1 — Join the ESP32 Wi-Fi Hotspot',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  isWindowsDesktop
                      ? '• Open Windows Wi-Fi Settings (Win + K or the button below) and connect to "${device.normalizedHotspotSsid}".\n'
                          '• Note: A PC with one Wi-Fi adapter can monitor only one ESP32 hotspot at a time.'
                      : '• Open Android Settings → Connections → Wi-Fi (or tap the button below) and connect to "${device.normalizedHotspotSsid}".\n'
                          '• If Android asks "Wi-Fi has no internet access", tap "Stay connected".\n'
                          '• Temporarily turn off Mobile Data if Android routes traffic away from the hotspot.\n'
                          '• Note: A phone with one Wi-Fi radio can monitor only one ESP32 hotspot at a time.',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.45,
                  ),
                ),
                if (isWindowsDesktop || isAndroidDevice) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('open_system_wifi_settings_button'),
                      onPressed: () async {
                        if (isWindowsDesktop) {
                          try {
                            await openWindowsWifiSettingsPlatform();
                          } catch (_) {
                            // Ignore if OS shell invocation is unavailable.
                          }
                        } else if (isAndroidDevice) {
                          try {
                            await _systemSettingsChannel
                                .invokeMethod<bool>('openWifiSettings');
                          } catch (_) {
                            if (!ctx.mounted) return;
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Open Android Settings → Wi-Fi to select the ESP32 hotspot.',
                                ),
                              ),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(
                        isWindowsDesktop
                            ? 'Open Windows Wi-Fi Settings'
                            : 'Open Android Wi-Fi Settings',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                const Text(
                  'Step 2 — Verify /api/sensors Telemetry',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Once connected to the hotspot in your system Wi-Fi settings, tap Test Connection below to verify the ESP32 sensor endpoint and start live monitoring.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('guide_test_connection_button'),
                    onPressed: isTesting
                        ? null
                        : () async {
                            setDialogState(() => isTesting = true);
                            final res =
                                await esp32.testDeviceConnection(device.id);
                            if (!ctx.mounted) return;
                            setDialogState(() {
                              isTesting = false;
                              testResult = res;
                            });
                          },
                    icon: isTesting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primaryDarkBlue,
                            ),
                          )
                        : const Icon(Icons.network_check_rounded, size: 16),
                    label: Text(
                      isTesting
                          ? 'Verifying /api/sensors…'
                          : 'Test Connection',
                    ),
                  ),
                ),
                if (testResult != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (testResult!.isSuccess
                              ? AppTheme.accentGreen
                              : AppTheme.accentRed)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (testResult!.isSuccess
                                ? AppTheme.accentGreen
                                : AppTheme.accentRed)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          testResult!.isSuccess
                              ? '${testResult!.title} (${testResult!.latencyText})'
                              : testResult!.title,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: testResult!.isSuccess
                                ? AppTheme.accentGreen
                                : AppTheme.accentRed,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          testResult!.message,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textPrimary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              key: const Key('guide_connect_monitor_button'),
              onPressed: () {
                Navigator.of(ctx).pop();
                esp32.connectDevice(device.id);
              },
              icon: const Icon(Icons.link_rounded, size: 16),
              label: const Text('Connect & Monitor'),
            ),
          ],
        ),
      ),
    );
  }

  /// Shows the Add / Edit ESP32 Profile dialog storing Device Name, Hotspot
  /// SSID, IP Address, Port, and API Path.
  Future<void> _showDeviceFormDialog(
    BuildContext context,
    Esp32Provider esp32, {
    Esp32Device? existingDevice,
  }) async {
    final isEdit = existingDevice != null;
    final defaultNextNum =
        (esp32.devices.length + 1).toString().padLeft(2, '0');
    final nameCtrl = TextEditingController(
      text: isEdit ? existingDevice.name : 'Solar Unit $defaultNextNum',
    );
    final ssidCtrl = TextEditingController(
      text: isEdit
          ? existingDevice.hotspotSsid
          : 'Pristine-Helio-AP-$defaultNextNum',
    );
    final ipCtrl = TextEditingController(
      text: isEdit ? existingDevice.ipAddress : '',
    );
    final portCtrl = TextEditingController(
      text: isEdit ? '${existingDevice.port}' : '${Esp32Device.defaultPort}',
    );
    final pathCtrl = TextEditingController(
      text: isEdit
          ? existingDevice.normalizedEndpointPath
          : Esp32Device.defaultEndpointPath,
    );

    String? errorText;
    ConnectionTestResult? dialogTestResult;
    bool isTestingInDialog = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => _DeviceFormDialogScope(
        controllers: [nameCtrl, ssidCtrl, ipCtrl, portCtrl, pathCtrl],
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(
              isEdit ? 'Edit ESP32 Profile' : 'Add ESP32 Profile',
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isEdit) ...[
                    Text(
                      'Profile ID: ${existingDevice.id}',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecond,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  const Text(
                    'Each ESP32 hotspot can use its own Wi-Fi SSID and IP address.',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const SizedBox(height: 10),
                TextField(
                  key: const Key('esp32_name_field'),
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Device Name',
                    hintText: 'Solar Unit 01',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('esp32_ssid_field'),
                  controller: ssidCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ESP32 Hotspot SSID (Wi-Fi Name)',
                    hintText: 'Pristine-Helio-AP-01',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('esp32_ip_field'),
                  controller: ipCtrl,
                  decoration: const InputDecoration(
                    labelText: 'ESP32 IP Address or Hostname',
                    hintText: '10.49.238.173 or 192.168.4.1',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('esp32_port_field'),
                  controller: portCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'HTTP Port',
                    hintText: '80',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('esp32_path_field'),
                  controller: pathCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Sensor JSON Endpoint',
                    hintText: '/api/sensors',
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('dialog_test_connectivity_button'),
                    onPressed: isTestingInDialog
                        ? null
                        : () async {
                            final host = ipCtrl.text.trim();
                            final port = int.tryParse(portCtrl.text.trim());
                            if (!Esp32Config.isValidHost(host)) {
                              setDialogState(() {
                                errorText =
                                    'Enter a valid ESP32 IPv4 address or hostname.';
                                dialogTestResult = null;
                              });
                              return;
                            }
                            if (port == null || port < 1 || port > 65535) {
                              setDialogState(() {
                                errorText =
                                    'Port must be a number between 1 and 65535.';
                                dialogTestResult = null;
                              });
                              return;
                            }
                            setDialogState(() {
                              errorText = null;
                              isTestingInDialog = true;
                            });
                            final res = await esp32.testCandidateConfig(
                              Esp32Config(
                                ipAddress: host,
                                port: port,
                                endpointPath: pathCtrl.text.trim().isEmpty
                                    ? '/api/sensors'
                                    : pathCtrl.text.trim(),
                              ),
                            );
                            if (!ctx.mounted) return;
                            setDialogState(() {
                              isTestingInDialog = false;
                              dialogTestResult = res;
                            });
                          },
                    icon: isTestingInDialog
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.primaryDarkBlue,
                            ),
                          )
                        : const Icon(Icons.network_check_rounded, size: 16),
                    label: Text(
                      isTestingInDialog
                          ? 'Testing Endpoint…'
                          : 'Test Connection (If Joined to Hotspot)',
                    ),
                  ),
                ),
                if (dialogTestResult != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (dialogTestResult!.isSuccess
                              ? AppTheme.accentGreen
                              : AppTheme.accentAmber)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: (dialogTestResult!.isSuccess
                                ? AppTheme.accentGreen
                                : AppTheme.accentAmber)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      dialogTestResult!.isSuccess
                          ? '${dialogTestResult!.title} (${dialogTestResult!.latencyText}) — '
                              'Temp: ${dialogTestResult!.reading?.ambientTemperature?.toStringAsFixed(1) ?? "—"} °C, '
                              'Humidity: ${dialogTestResult!.reading?.humidity?.toStringAsFixed(1) ?? "—"} %'
                          : '${dialogTestResult!.title}: ${dialogTestResult!.message}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: dialogTestResult!.isSuccess
                            ? AppTheme.accentGreen
                            : AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
                if (errorText != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    errorText!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.accentRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('save_esp32_config_button'),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final ssid = ssidCtrl.text.trim();
                final host = ipCtrl.text.trim();
                final port = int.tryParse(portCtrl.text.trim());
                if (name.isEmpty) {
                  setDialogState(
                    () => errorText = 'Enter a device profile name.',
                  );
                  return;
                }
                if (port == null || port < 1 || port > 65535) {
                  setDialogState(
                    () => errorText =
                        'Port must be a number between 1 and 65535.',
                  );
                  return;
                }
                try {
                  if (isEdit) {
                    await esp32.updateDevice(
                      existingDevice.id,
                      name: name,
                      hotspotSsid: ssid,
                      ipAddress: host,
                      port: port,
                      endpointPath: pathCtrl.text,
                    );
                  } else {
                    await esp32.addDevice(
                      name: name,
                      hotspotSsid: ssid,
                      ipAddress: host,
                      port: port,
                      endpointPath: pathCtrl.text,
                    );
                  }
                  if (ctx.mounted) Navigator.of(ctx).pop();
                } on Esp32Exception catch (e) {
                  setDialogState(() => errorText = e.message);
                }
              },
              child: const Text('Save Profile'),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Future<void> _confirmRemoveDevice(
    BuildContext context,
    Esp32Provider esp32,
    Esp32Device device,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove ESP32 Profile?'),
        content: Text(
          'Remove "${device.name}" (Hotspot: ${device.normalizedHotspotSsid}, IP: ${device.ipAddress}:${device.port}) and its stored historical readings?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_remove_device_button'),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.accentRed),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await esp32.removeDevice(device.id);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Removed ${device.name}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final selectedSession = esp32.selectedSession;
    final selectedDevice = selectedSession.device;
    final allSessions = esp32.deviceSessions;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (esp32.isDemoMode) const DemoDataBanner(),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrowHeader = constraints.maxWidth < 680;
              final titleBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Devices',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'ESP32 Wi-Fi hotspot profiles & sensor channel diagnostics',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const SizedBox(height: 8),
                  DataSourceTag(isSimulated: selectedSession.isSimulated),
                ],
              );
              final actionsBlock = Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('pair_esp32_device_button'),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const AddDevicePairingScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.qr_code_rounded, size: 16),
                    label: const Text('Pair Device'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('open_firebase_config_button'),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FirebaseAuthScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.cloud_sync_rounded, size: 16),
                    label: Text(esp32.connectionMode.shortLabel),
                  ),
                  FilledButton.icon(
                    key: const Key('add_esp32_device_button'),
                    onPressed: () => _showDeviceFormDialog(context, esp32),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Profile'),
                  ),
                ],
              );
              if (narrowHeader) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleBlock,
                    const SizedBox(height: 12),
                    actionsBlock,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: titleBlock),
                  const SizedBox(width: 8),
                  actionsBlock,
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          _HotspotModeBanner(
            selectedDevice: selectedDevice,
            onOpenGuide: () => _showHotspotConnectionGuide(
              context,
              esp32,
              selectedDevice,
            ),
          ),
          const SizedBox(height: 16),
          _ConnectionSummaryRow(esp32: esp32),
          const SizedBox(height: 20),
          SectionHeader(
            title: 'Saved ESP32 Hotspot Profiles (${allSessions.length})',
            icon: Icons.devices_other_rounded,
          ),
          for (var i = 0; i < allSessions.length; i++) ...[
            _SavedDeviceRosterCard(
              session: allSessions[i],
              isSelected: allSessions[i].device.id == selectedDevice.id,
              canRemove: allSessions.length > 1,
              formatTimestamp: _formatTimestamp,
              onSelect: () => esp32.selectDevice(allSessions[i].device.id),
              onWifiGuide: () => _showHotspotConnectionGuide(
                context,
                esp32,
                allSessions[i].device,
              ),
              onConnectToggle: () {
                final s = allSessions[i];
                if (s.isConnected) {
                  esp32.disconnectDevice(s.device.id);
                } else {
                  esp32.connectDevice(s.device.id);
                }
              },
              onTest: () => _handleTestConnection(
                context,
                esp32,
                allSessions[i].device.id,
              ),
              onEdit: () => _showDeviceFormDialog(
                context,
                esp32,
                existingDevice: allSessions[i].device,
              ),
              onRemove: () => _confirmRemoveDevice(
                context,
                esp32,
                allSessions[i].device,
              ),
            ),
            if (i < allSessions.length - 1) const SizedBox(height: 12),
          ],
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'ESP32 Wi-Fi Connection',
            icon: Icons.wifi_rounded,
          ),
          _Esp32ConnectionCard(
            esp32: esp32,
            session: selectedSession,
            lastUpdatedText: _formatSessionTimestamp(selectedSession),
            lastConnectedText: _formatTimestamp(
              selectedSession.lastSuccessfulConnection,
            ),
            onWifiGuide: () => _showHotspotConnectionGuide(
              context,
              esp32,
              selectedDevice,
            ),
            onConfigure: () => _showDeviceFormDialog(
              context,
              esp32,
              existingDevice: selectedDevice,
            ),
            onTestConnection: () => _handleTestConnection(
              context,
              esp32,
              selectedDevice.id,
            ),
            onRemove: allSessions.length > 1
                ? () => _confirmRemoveDevice(context, esp32, selectedDevice)
                : null,
          ),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Configured Node',
            icon: Icons.developer_board_rounded,
          ),
          _NodeDetailsCard(
            session: selectedSession,
            lastSeenText: _formatSessionTimestamp(selectedSession),
          ),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Sensor Channel Availability',
            icon: Icons.settings_input_antenna_rounded,
          ),
          _MonitoredChannelsCard(reading: selectedSession.liveReading),
          const SizedBox(height: 16),
          const SectionHeader(
            title: 'Endpoint Actions',
            icon: Icons.build_circle_rounded,
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: AppTheme.cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Default Node Endpoint',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Restore the verified default ESP32-S3 HTTP endpoint (http://10.49.238.173:80/api/sensors).',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('reset_esp32_endpoint_button'),
                    onPressed: () async {
                      await esp32.resetEndpointToDefault();
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Endpoint reset to http://10.49.238.173:80/api/sensors',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('Reset Endpoint to Default'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HotspotModeBanner extends StatelessWidget {
  final Esp32Device selectedDevice;
  final VoidCallback onOpenGuide;

  const _HotspotModeBanner({
    required this.selectedDevice,
    required this.onOpenGuide,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(
        color: AppTheme.bgSubtle,
        borderColor: AppTheme.primaryDarkBlue.withValues(alpha: 0.25),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.wifi_tethering_rounded,
            color: AppTheme.primaryDarkBlue,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'ESP32 Wi-Fi Hotspot (Access Point) Workflow',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Each ESP32 board broadcasts its own Wi-Fi hotspot. Join "${selectedDevice.normalizedHotspotSsid}" '
                  'in your Android or Windows Wi-Fi settings, then tap Test Connection or Connect to verify ${selectedDevice.endpointUrl}. '
                  'Only one ESP32 hotspot can be actively monitored at a time over a single Wi-Fi connection.',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecond,
                    height: 1.38,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const Key('wifi_hotspot_guide_button'),
            onPressed: onOpenGuide,
            icon: const Icon(Icons.help_outline_rounded, size: 15),
            label: const Text('Wi-Fi Guide'),
          ),
        ],
      ),
    );
  }
}

class _SavedDeviceRosterCard extends StatelessWidget {
  final Esp32DeviceSession session;
  final bool isSelected;
  final bool canRemove;
  final String Function(DateTime?) formatTimestamp;
  final VoidCallback onSelect;
  final VoidCallback onWifiGuide;
  final VoidCallback onConnectToggle;
  final VoidCallback onTest;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  const _SavedDeviceRosterCard({
    required this.session,
    required this.isSelected,
    required this.canRemove,
    required this.formatTimestamp,
    required this.onSelect,
    required this.onWifiGuide,
    required this.onConnectToggle,
    required this.onTest,
    required this.onEdit,
    required this.onRemove,
  });

  StatusChip _profileStateChip() {
    if (session.isConnected && session.isStale) {
      return const StatusChip(label: 'Stale', type: StatusType.warning);
    }
    if (session.isConnected) {
      return const StatusChip(label: 'Connected', type: StatusType.online);
    }
    if (session.status == Esp32ConnectionStatus.connecting) {
      return const StatusChip(label: 'Connecting…', type: StatusType.warning);
    }
    if (session.hasConnectionFailure) {
      return const StatusChip(
        label: 'Connection Failed',
        type: StatusType.offline,
      );
    }
    return const StatusChip(label: 'Offline', type: StatusType.standby);
  }

  @override
  Widget build(BuildContext context) {
    final dev = session.device;
    final reading = session.lastReceivedReading;

    return Container(
      key: Key('saved_device_card_${dev.id}'),
      decoration: AppTheme.cardDecoration(
        borderColor: isSelected
            ? AppTheme.primaryDarkBlue.withValues(alpha: 0.55)
            : AppTheme.divider,
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.developer_board_rounded,
                color: isSelected
                    ? AppTheme.primaryDarkBlue
                    : AppTheme.textSecond,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          dev.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.sageGrey.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Saved',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (isSelected)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.primaryDarkBlue
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Selected Profile',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryDarkBlue,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'SSID: ${dev.normalizedHotspotSsid} · ${dev.endpointUrl} · ID: ${dev.id}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
              _profileStateChip(),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              _MiniMetric(
                label: 'Temp',
                value: reading?.ambientTemperature == null
                    ? 'Unavailable'
                    : '${reading!.ambientTemperature!.toStringAsFixed(1)} °C',
              ),
              _MiniMetric(
                label: 'Humidity',
                value: reading?.humidity == null
                    ? 'Unavailable'
                    : '${reading!.humidity!.toStringAsFixed(1)} %',
              ),
              _MiniMetric(
                label: 'Last Verified',
                value: formatTimestamp(dev.lastSuccessfulConnection),
              ),
            ],
          ),
          if (session.lastError != null) ...[
            const SizedBox(height: 8),
            Text(
              session.lastError!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppTheme.accentRed,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isSelected)
                OutlinedButton.icon(
                  key: Key('select_device_${dev.id}'),
                  onPressed: onSelect,
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 15),
                  label: const Text('Select Profile'),
                ),
              OutlinedButton.icon(
                key: Key('wifi_guide_device_${dev.id}'),
                onPressed: onWifiGuide,
                icon: const Icon(Icons.wifi_tethering_rounded, size: 15),
                label: const Text('Connect via Wi-Fi'),
              ),
              FilledButton.tonalIcon(
                key: Key('toggle_device_connection_${dev.id}'),
                onPressed: onConnectToggle,
                icon: Icon(
                  session.isConnected
                      ? Icons.link_off_rounded
                      : Icons.link_rounded,
                  size: 15,
                ),
                label: Text(session.isConnected ? 'Disconnect' : 'Connect'),
              ),
              OutlinedButton.icon(
                key: Key('test_device_connection_${dev.id}'),
                onPressed: session.isTestingConnection ? null : onTest,
                icon: const Icon(Icons.network_check_rounded, size: 15),
                label: const Text('Test Connection'),
              ),
              OutlinedButton.icon(
                key: Key('edit_device_${dev.id}'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_rounded, size: 15),
                label: const Text('Edit'),
              ),
              if (canRemove)
                OutlinedButton.icon(
                  key: Key('remove_device_${dev.id}'),
                  onPressed: onRemove,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.accentRed,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 15),
                  label: const Text('Remove'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  final String label;
  final String value;

  const _MiniMetric({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$label: ',
          style: const TextStyle(
            fontSize: 11,
            color: AppTheme.textSecond,
          ),
        ),
        Flexible(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _Esp32ConnectionCard extends StatelessWidget {
  final Esp32Provider esp32;
  final Esp32DeviceSession session;
  final String lastUpdatedText;
  final String lastConnectedText;
  final VoidCallback onWifiGuide;
  final VoidCallback onConfigure;
  final VoidCallback onTestConnection;
  final VoidCallback? onRemove;

  const _Esp32ConnectionCard({
    required this.esp32,
    required this.session,
    required this.lastUpdatedText,
    required this.lastConnectedText,
    required this.onWifiGuide,
    required this.onConfigure,
    required this.onTestConnection,
    this.onRemove,
  });

  StatusChip _statusChip() {
    if (session.isConnected && session.isStale) {
      return const StatusChip(label: 'Stale', type: StatusType.warning);
    }
    if (session.isConnected) {
      return const StatusChip(label: 'Connected', type: StatusType.online);
    }
    if (session.status == Esp32ConnectionStatus.connecting) {
      return const StatusChip(label: 'Connecting…', type: StatusType.warning);
    }
    if (session.hasConnectionFailure) {
      return const StatusChip(
        label: 'Connection Failed',
        type: StatusType.offline,
      );
    }
    return const StatusChip(label: 'Offline', type: StatusType.standby);
  }

  @override
  Widget build(BuildContext context) {
    final dev = session.device;
    final isIdleOrError = !session.isConnected &&
        !session.isPolling &&
        session.status != Esp32ConnectionStatus.connecting &&
        session.status != Esp32ConnectionStatus.reconnecting;
    final reading = session.liveReading;
    final lastTest = session.lastTestResult;

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Wi-Fi Node Status · ${dev.name}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              IconButton(
                key: const Key('manual_refresh_esp32_button'),
                tooltip: 'Refresh sensor reading',
                onPressed: session.isRefreshing
                    ? null
                    : () {
                        if (kDebugMode) {
                          debugPrint('[DevicesScreen] Refresh button tapped');
                        }
                        esp32.refreshDevice(dev.id);
                      },
                icon: session.isRefreshing
                    ? const SizedBox(
                        key: Key('devices_refresh_loading'),
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.primaryDarkBlue,
                        ),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: AppTheme.primaryDarkBlue,
                      ),
              ),
              const SizedBox(width: 4),
              _statusChip(),
            ],
          ),
          const SizedBox(height: 12),
          LabelValueRow(
            icon: Icons.badge_rounded,
            label: 'Profile & ID',
            value: '${dev.name} (${dev.id})',
          ),
          LabelValueRow(
            icon: Icons.wifi_tethering_rounded,
            label: 'Hotspot SSID',
            value: dev.normalizedHotspotSsid,
          ),
          LabelValueRow(
            icon: Icons.cell_tower_rounded,
            label: 'Profile state',
            value: session.isRefreshing
                ? 'Refreshing…'
                : 'Saved · ${session.profileStateLabel}',
          ),
          LabelValueRow(
            icon: Icons.lan_rounded,
            label: 'Endpoint',
            value: dev.endpointUrl,
          ),
          LabelValueRow(
            icon: Icons.schedule_rounded,
            label: 'Last updated',
            value: lastUpdatedText,
            valueColor:
                session.lastUpdated == null ? AppTheme.textSecond : null,
          ),
          LabelValueRow(
            icon: Icons.check_circle_outline_rounded,
            label: 'Last connected',
            value: lastConnectedText,
            valueColor: session.lastSuccessfulConnection == null
                ? AppTheme.textSecond
                : null,
          ),
          LabelValueRow(
            icon: Icons.thermostat_rounded,
            label: 'Live temperature',
            value: reading?.ambientTemperature == null
                ? 'Unavailable'
                : '${reading!.ambientTemperature!.toStringAsFixed(1)} °C',
            valueColor: reading?.ambientTemperature == null
                ? AppTheme.textSecond
                : null,
          ),
          LabelValueRow(
            icon: Icons.water_drop_rounded,
            label: 'Live humidity',
            value: reading?.humidity == null
                ? 'Unavailable'
                : '${reading!.humidity!.toStringAsFixed(1)} %',
            valueColor: reading?.humidity == null ? AppTheme.textSecond : null,
          ),
          const Divider(height: 20, color: AppTheme.divider),
          Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Auto-Reconnect',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    Text(
                      'Retry automatically while joined to this hotspot',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: dev.autoReconnect,
                onChanged: (v) => esp32.setDeviceAutoReconnect(dev.id, v),
                activeThumbColor: Colors.white,
                trackColor: WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return AppTheme.primaryDarkBlue;
                  }
                  return AppTheme.divider;
                }),
              ),
            ],
          ),
          if (session.lastError != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.accentRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppTheme.accentRed.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                session.lastError!,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.accentRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          if (lastTest != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (lastTest.isSuccess
                        ? AppTheme.accentGreen
                        : AppTheme.accentRed)
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: (lastTest.isSuccess
                          ? AppTheme.accentGreen
                          : AppTheme.accentRed)
                      .withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        lastTest.isSuccess
                            ? Icons.check_circle_rounded
                            : Icons.info_outline_rounded,
                        size: 14,
                        color: lastTest.isSuccess
                            ? AppTheme.accentGreen
                            : AppTheme.accentRed,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Test: ${lastTest.title}${lastTest.latency != null ? " (${lastTest.latencyText})" : ""}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: lastTest.isSuccess
                                ? AppTheme.accentGreen
                                : AppTheme.accentRed,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (lastTest.suggestion != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      lastTest.suggestion!,
                      style: const TextStyle(
                        fontSize: 10,
                        color: AppTheme.textPrimary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('card_wifi_guide_button'),
                  onPressed: onWifiGuide,
                  icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
                  label: const Text('Wi-Fi Steps'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('test_esp32_connection_button'),
                  onPressed:
                      session.isTestingConnection ? null : onTestConnection,
                  icon: session.isTestingConnection
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.primaryDarkBlue,
                          ),
                        )
                      : const Icon(Icons.network_check_rounded, size: 16),
                  label: Text(
                    session.isTestingConnection
                        ? 'Testing…'
                        : 'Test Connection',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('configure_esp32_button'),
                  onPressed: onConfigure,
                  icon: const Icon(Icons.edit_rounded, size: 16),
                  label: const Text('Edit Profile'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('toggle_esp32_connection_button'),
                  onPressed: isIdleOrError
                      ? () => esp32.connectDevice(dev.id)
                      : () => esp32.disconnectDevice(dev.id),
                  style: FilledButton.styleFrom(
                    backgroundColor: isIdleOrError
                        ? AppTheme.primaryDarkBlue
                        : AppTheme.accentRed,
                    foregroundColor: Colors.white,
                    iconColor: Colors.white,
                  ),
                  icon: Icon(
                    isIdleOrError ? Icons.link_rounded : Icons.link_off_rounded,
                    size: 16,
                  ),
                  label: Text(isIdleOrError ? 'Connect' : 'Disconnect'),
                ),
              ),
            ],
          ),
          if (onRemove != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('remove_active_esp32_device_button'),
                onPressed: onRemove,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.accentRed,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('Remove Profile'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConnectionSummaryRow extends StatelessWidget {
  final Esp32Provider esp32;

  const _ConnectionSummaryRow({required this.esp32});

  @override
  Widget build(BuildContext context) {
    final totalSaved = esp32.devices.length;
    final stateLabel = esp32.profileStateLabel;
    final activeCount = esp32.currentReading?.activeChannelCount ?? 0;

    final Color stateColor;
    if (esp32.isConnected) {
      stateColor = AppTheme.accentGreen;
    } else if (esp32.selectedSession.hasConnectionFailure) {
      stateColor = AppTheme.accentRed;
    } else {
      stateColor = AppTheme.textSecond;
    }

    return Row(
      children: [
        _SummaryPill(
          icon: Icons.developer_board_rounded,
          label: stateLabel,
          sublabel: '$totalSaved Saved ${totalSaved == 1 ? "Profile" : "Profiles"}',
          color: stateColor,
        ),
        const SizedBox(width: 10),
        _SummaryPill(
          icon: Icons.wifi_tethering_rounded,
          label: esp32.selectedDevice.normalizedHotspotSsid,
          sublabel: esp32.selectedDevice.ipAddress,
          color: AppTheme.primaryDarkBlue,
        ),
        const SizedBox(width: 10),
        _SummaryPill(
          icon: Icons.sensors_rounded,
          label: '$activeCount / ${SensorReading.totalSupportedChannels}',
          sublabel: 'Active channels',
          color: AppTheme.accentBlue,
        ),
      ],
    );
  }
}

class _SummaryPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String sublabel;
  final Color color;

  const _SummaryPill({
    required this.icon,
    required this.label,
    required this.sublabel,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: AppTheme.cardDecoration(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            Text(
              sublabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: AppTheme.textSecond),
            ),
          ],
        ),
      ),
    );
  }
}

class _NodeDetailsCard extends StatefulWidget {
  final Esp32DeviceSession session;
  final String lastSeenText;

  const _NodeDetailsCard({
    required this.session,
    required this.lastSeenText,
  });

  @override
  State<_NodeDetailsCard> createState() => _NodeDetailsCardState();
}

class _NodeDetailsCardState extends State<_NodeDetailsCard> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final dev = session.device;
    return Container(
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      gradient: AppTheme.primaryGradient,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.developer_board_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dev.name,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          'Hotspot: ${dev.normalizedHotspotSsid} · ID: ${dev.id}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusChip.fromString(
                    session.isConnected ? 'Online' : 'Offline',
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: AppTheme.textSecond,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1, color: AppTheme.divider),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  LabelValueRow(
                    icon: Icons.fingerprint_rounded,
                    label: 'Unique profile ID',
                    value: dev.id,
                  ),
                  LabelValueRow(
                    icon: Icons.memory_rounded,
                    label: 'Device model',
                    value: dev.deviceModel,
                  ),
                  if (dev.chipModel != null && dev.chipModel!.isNotEmpty)
                    LabelValueRow(
                      icon: Icons.developer_board_rounded,
                      label: 'Chip / revision',
                      value: dev.chipRevision != null
                          ? '${dev.chipModel} (rev ${dev.chipRevision})'
                          : dev.chipModel!,
                    ),
                  if (dev.factoryMac != null && dev.factoryMac!.isNotEmpty)
                    LabelValueRow(
                      icon: Icons.confirmation_number_outlined,
                      label: 'Factory Wi-Fi MAC',
                      value: dev.factoryMac!,
                    ),
                  if (dev.hardwareMac != null || dev.factoryMac != null)
                    LabelValueRow(
                      icon: Icons.router_rounded,
                      label: 'Station MAC',
                      value: dev.stationMacVerified && dev.hardwareMac != null
                          ? '${dev.hardwareMac!} (verified)'
                          : (dev.hardwareMac ??
                              'Pending runtime verification'),
                      valueColor:
                          dev.stationMacVerified && dev.hardwareMac != null
                              ? AppTheme.accentGreen
                              : AppTheme.accentAmber,
                    ),
                  if (dev.ownerUid != null && dev.ownerUid!.isNotEmpty)
                    LabelValueRow(
                      icon: Icons.verified_user_outlined,
                      label: 'Owner UID',
                      value: dev.ownerUid!,
                    ),
                  LabelValueRow(
                    icon: Icons.grid_view_rounded,
                    label: 'Array zone',
                    value: dev.normalizedArrayZone,
                  ),
                  LabelValueRow(
                    icon: Icons.cloud_upload_rounded,
                    label: 'Firebase latest path',
                    value: dev.firebaseLatestPath,
                  ),
                  LabelValueRow(
                    icon: Icons.bolt_rounded,
                    label: 'Firebase metadata path',
                    value: dev.firebaseMetadataPath,
                  ),
                  LabelValueRow(
                    icon: Icons.history_rounded,
                    label: 'Firebase history path',
                    value: dev.firebaseHistoryPath,
                  ),
                  LabelValueRow(
                    icon: Icons.wifi_tethering_rounded,
                    label: 'Hotspot SSID',
                    value: dev.normalizedHotspotSsid,
                  ),
                  LabelValueRow(
                    icon: Icons.language_rounded,
                    label: 'IP address',
                    value: dev.ipAddress,
                  ),
                  LabelValueRow(
                    icon: Icons.numbers_rounded,
                    label: 'HTTP port',
                    value: '${dev.port}',
                  ),
                  LabelValueRow(
                    icon: Icons.route_rounded,
                    label: 'Endpoint path',
                    value: dev.normalizedEndpointPath,
                  ),
                  LabelValueRow(
                    icon: Icons.access_time_rounded,
                    label: 'Last communication',
                    value: widget.lastSeenText,
                    valueColor: session.lastUpdated == null
                        ? AppTheme.textSecond
                        : null,
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MonitoredChannelsCard extends StatelessWidget {
  final SensorReading? reading;

  const _MonitoredChannelsCard({required this.reading});

  @override
  Widget build(BuildContext context) {
    final channels = [
      (
        'Ambient Temperature',
        'DHT11 Sensor',
        Icons.thermostat_rounded,
        reading?.ambientTemperature != null,
      ),
      (
        'Relative Humidity',
        'DHT11 Sensor',
        Icons.water_drop_rounded,
        reading?.humidity != null,
      ),
      (
        'Solar Voltage & Power',
        'DC Array Sensor',
        Icons.solar_power_rounded,
        reading?.panelPower != null || reading?.panelVoltage != null,
      ),
      (
        'Solar Current & Energy',
        'DC Current Sensor',
        Icons.electric_meter_rounded,
        reading?.panelCurrent != null || reading?.dailyEnergy != null,
      ),
      (
        'Battery Telemetry',
        'Battery Monitoring',
        Icons.battery_charging_full_rounded,
        reading?.batteryVoltage != null || reading?.batteryPercentage != null,
      ),
      (
        'Panel Surface Temp',
        'Surface Probe',
        Icons.thermostat_auto_rounded,
        reading?.panelTemperature != null,
      ),
    ];

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: channels.map((ch) {
          final (name, sensor, icon, available) = ch;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: available ? AppTheme.accentGreen : AppTheme.disabled,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        available
                            ? '$sensor · Active'
                            : '$sensor · Not connected',
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecond,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color:
                        available ? AppTheme.accentGreen : AppTheme.disabled,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _DeviceFormDialogScope extends StatefulWidget {
  final List<ChangeNotifier> controllers;
  final Widget child;

  const _DeviceFormDialogScope({
    required this.controllers,
    required this.child,
  });

  @override
  State<_DeviceFormDialogScope> createState() => _DeviceFormDialogScopeState();
}

class _DeviceFormDialogScopeState extends State<_DeviceFormDialogScope> {
  @override
  void dispose() {
    for (final c in widget.controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
