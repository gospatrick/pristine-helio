import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/dashboard_options.dart';
import '../providers/dashboard_config_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/section_header.dart';
import 'dashboard_customization_screen.dart';
import 'devices_screen.dart';
import 'firebase_auth_screen.dart';
import 'profile_screen.dart';

class SettingsScreen extends StatelessWidget {
  final bool standalone;

  const SettingsScreen({super.key, this.standalone = true});

  Future<void> _confirmClearHistory(
    BuildContext context,
    Esp32Provider esp32,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear Sensor History?'),
        content: const Text(
          'This removes all locally stored historical sensor readings from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await esp32.clearHistory();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Stored sensor history cleared')),
      );
    }
  }

  void _showPrivacyDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Privacy & Security'),
        content: const Text(
          'Pristine isolates device telemetry and ownership strictly per verified customer UID.\n\n'
          'Cloud synchronization uses Firebase Authentication and authenticated ingestion endpoints, while local field diagnostics connect only to your configured Wi-Fi ESP32 profile.',
          style: TextStyle(
            fontSize: 13,
            color: AppTheme.textSecond,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final config = context.watch<DashboardConfigProvider>();
    final esp32 = context.watch<Esp32Provider>();

    final content = Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (!standalone) ...[
              const Text(
                'Settings',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Account, notifications, display, devices, privacy & app details',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
              ),
              const SizedBox(height: 20),
            ],

            // ── 1. Account Settings ──────────────────────────────────────────
            const SectionHeader(
              title: 'Account Settings',
              icon: Icons.person_outline_rounded,
            ),
            Container(
              decoration: AppTheme.cardDecoration(),
              child: Column(
                children: [
                  _ActionTile(
                    icon: Icons.badge_outlined,
                    color: AppTheme.primaryDarkBlue,
                    title: 'Customer & Site Profile',
                    subtitle:
                        '${settings.profile.name} · ${settings.profile.capacityKwp.toStringAsFixed(1)} kWp',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const ProfileScreen(embedded: false),
                        ),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppTheme.divider),
                  _ActionTile(
                    key: const Key('firebase_auth_tile'),
                    icon: Icons.cloud_sync_rounded,
                    color: AppTheme.accentBlue,
                    title: 'Firebase Cloud Account',
                    subtitle: esp32.isFirebaseConfigured
                        ? (esp32.isFirebaseStreaming
                            ? 'Configured · Streaming live'
                            : 'Configured · ${esp32.connectionMode.name}')
                        : 'Configure project credentials & account sign-in',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const FirebaseAuthScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ── 2. Notification Preferences ──────────────────────────────────
            const SectionHeader(
              title: 'Notification Preferences',
              icon: Icons.notifications_none_rounded,
            ),
            Container(
              decoration: AppTheme.cardDecoration(),
              child: _SwitchTile(
                key: const Key('notifications_switch'),
                icon: Icons.notifications_active_outlined,
                color: AppTheme.primaryDarkBlue,
                title: 'Maintenance & Alert Notifications',
                subtitle: 'Surface cleaning and node offline alerts',
                value: settings.notificationsEnabled,
                onChanged: (_) => settings.toggleNotifications(),
              ),
            ),
            const SizedBox(height: 18),

            // ── 3. Display Preferences ───────────────────────────────────────
            const SectionHeader(
              title: 'Display Preferences',
              icon: Icons.tune_rounded,
            ),
            Container(
              decoration: AppTheme.cardDecoration(),
              child: Column(
                children: [
                  _SwitchTile(
                    key: const Key('units_switch'),
                    icon: Icons.thermostat_rounded,
                    color: AppTheme.accentOrange,
                    title: 'Metric Temperature Units (°C)',
                    subtitle: settings.useMetricUnits
                        ? 'Currently displaying °C & kW'
                        : 'Currently displaying °F & kW',
                    value: settings.useMetricUnits,
                    onChanged: (_) => settings.toggleUnits(),
                  ),
                  const Divider(height: 1, color: AppTheme.divider),
                  _InfoTile(
                    icon: Icons.palette_outlined,
                    color: AppTheme.primaryDarkBlue,
                    title: 'Theme Appearance',
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.bgSubtle,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppTheme.divider),
                      ),
                      child: const Text(
                        'Industrial Light',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryDarkBlue,
                        ),
                      ),
                    ),
                  ),
                  const Divider(height: 1, color: AppTheme.divider),
                  _ActionTile(
                    key: const Key('customize_dashboard_tile'),
                    icon: Icons.dashboard_customize_outlined,
                    color: AppTheme.textSecond,
                    title: 'Widget Visibility Preferences',
                    subtitle:
                        '${config.visibleWidgets.length} of ${DashboardWidgetType.values.length} widgets active',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const DashboardCustomizationScreen(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ── 4. Device Preferences ────────────────────────────────────────
            const SectionHeader(
              title: 'Device Preferences',
              icon: Icons.router_outlined,
            ),
            Container(
              decoration: AppTheme.cardDecoration(),
              child: Column(
                children: [
                  _ActionTile(
                    key: const Key('settings_data_source_tile'),
                    icon: esp32.isDemoMode
                        ? Icons.science_outlined
                        : Icons.sensors_rounded,
                    color: esp32.isDemoMode
                        ? AppTheme.accentAmber
                        : AppTheme.primaryDarkBlue,
                    title: 'Data Source Mode',
                    subtitle: esp32.dataSourceMode.label,
                    onTap: () => showDataSourceDialog(context),
                  ),
                  const Divider(height: 1, color: AppTheme.divider),
                  _ActionTile(
                    key: const Key('settings_devices_tile'),
                    icon: Icons.memory_rounded,
                    color: AppTheme.accentGreen,
                    title: 'ESP32 Devices & Network Profiles',
                    subtitle:
                        '${esp32.selectedDevice.name} · ${esp32.selectedSession.profileStateLabel}',
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => Scaffold(
                            backgroundColor: AppTheme.bgDeep,
                            appBar: AppBar(title: const Text('Devices')),
                            body: const DevicesScreen(),
                          ),
                        ),
                      );
                    },
                  ),
                  const Divider(height: 1, color: AppTheme.divider),
                  _ActionTile(
                    key: const Key('clear_history_tile'),
                    icon: Icons.delete_sweep_outlined,
                    color: AppTheme.accentRed,
                    title: 'Clear Local Sensor History',
                    subtitle:
                        '${esp32.history.length} stored telemetry samples on device',
                    onTap: () => _confirmClearHistory(context, esp32),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ── 5. Privacy & Security ────────────────────────────────────────
            const SectionHeader(
              title: 'Privacy & Security',
              icon: Icons.shield_outlined,
            ),
            Container(
              decoration: AppTheme.cardDecoration(),
              child: _ActionTile(
                key: const Key('privacy_notice_tile'),
                icon: Icons.lock_outline_rounded,
                color: AppTheme.primaryDarkBlue,
                title: 'Privacy & Data Ownership Policy',
                subtitle: '© 2026 Pristine · Review security architecture',
                onTap: () => _showPrivacyDialog(context),
              ),
            ),
            const SizedBox(height: 18),

            // ── 6. Application Information ───────────────────────────────────
            const SectionHeader(
              title: 'Application Information',
              icon: Icons.info_outline_rounded,
            ),
            _InfoCard(
              items: const [
                _InfoItem(
                  icon: Icons.solar_power_rounded,
                  color: AppTheme.primaryDarkBlue,
                  label: 'Product',
                  value: 'Pristine',
                ),
                _InfoItem(
                  icon: Icons.verified_rounded,
                  color: AppTheme.accentGreen,
                  label: 'Release Version',
                  value: '1.0.0',
                ),
                _InfoItem(
                  icon: Icons.storage_rounded,
                  color: AppTheme.accentBlue,
                  label: 'Telemetry Mode',
                  value: 'Local + Cloud Sync',
                ),
              ],
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );

    if (!standalone) {
      return content;
    }

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(title: const Text('Settings')),
      body: content,
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ActionTile({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecond,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.textSecond,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoItem {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  const _InfoItem({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
  });
}

class _InfoCard extends StatelessWidget {
  final List<_InfoItem> items;
  const _InfoCard({required this.items});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        children: items.asMap().entries.map((entry) {
          final i = entry.key;
          final item = entry.value;
          return Column(
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: item.color.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(item.icon, color: item.color, size: 16),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    item.label,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecond,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    item.value,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ],
              ),
              if (i < items.length - 1)
                const Divider(height: 20, color: AppTheme.divider),
            ],
          );
        }).toList(),
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _SwitchTile({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 16),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppTheme.textSecond,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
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
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final Widget trailing;

  const _InfoTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 16),
          ),
          const SizedBox(width: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          const Spacer(),
          trailing,
        ],
      ),
    );
  }
}
