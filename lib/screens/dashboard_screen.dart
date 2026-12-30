import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/dashboard_options.dart';
import '../models/sensor_reading.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/dashboard_config_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/battery_status_card.dart';
import '../widgets/cleaning_recommendation_card.dart';
import '../widgets/label_value_row.dart';
import '../widgets/live_readings_grid.dart';
import '../widgets/pristine_brand_mark.dart';
import '../widgets/section_header.dart';
import '../widgets/solar_performance_section.dart';
import '../widgets/status_chip.dart';
import '../widgets/weather_monitoring_section.dart';
import '../widgets/weekly_average_chart.dart';
import 'dashboard_customization_screen.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({super.key});

  static String _formatTime(DateTime? dt) {
    if (dt == null) return 'No data';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  static String _formatDate(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
  }

  Future<void> _promptLogCleaning(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final notesCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log Panel Cleaning'),
        content: TextField(
          controller: notesCtrl,
          decoration: const InputDecoration(
            labelText: 'Notes (optional)',
            hintText: 'Cleaned array with deionized water',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              await settings.logMaintenance(
                action: 'Panel Cleaning',
                notes: notesCtrl.text,
              );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<DashboardConfigProvider>();
    final settings = context.watch<SettingsProvider>();
    final esp32 = context.watch<Esp32Provider>();

    final timeStr = _formatTime(esp32.lastUpdated);
    final visibleWidgets = config.visibleWidgets;

    return Column(
      children: [
        if (esp32.lastError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
            color: AppTheme.accentRed.withValues(alpha: 0.1),
            child: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: AppTheme.accentRed,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    esp32.lastError!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.accentRed,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: esp32.isRefreshing ? null : esp32.refresh,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Solar Dashboard',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  esp32.lastUpdated == null
                                      ? 'Last updated · No data'
                                      : 'Last updated · $timeStr',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textSecond,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                key: const Key('dashboard_refresh_button'),
                                tooltip: 'Refresh sensor reading',
                                constraints: const BoxConstraints(
                                  minWidth: 40,
                                  minHeight: 40,
                                ),
                                padding: const EdgeInsets.all(8),
                                onPressed: esp32.isRefreshing
                                    ? null
                                    : () {
                                        if (kDebugMode) {
                                          debugPrint(
                                            '[DashboardScreen] Refresh button tapped',
                                          );
                                        }
                                        esp32.refresh();
                                      },
                                icon: esp32.isRefreshing
                                    ? const SizedBox(
                                        key: Key('dashboard_refresh_loading'),
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppTheme.primaryDarkBlue,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                        color: AppTheme.primaryDarkBlue,
                                      ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    _SystemEmblem(connected: esp32.isConnected),
                  ],
                ),
                const SizedBox(height: 14),
                _DashboardDeviceSelectorCard(
                  esp32: esp32,
                  lastUpdatedText: timeStr,
                ),
                const SizedBox(height: 18),
                if (visibleWidgets.isEmpty)
                  _EmptyDashboardCard(
                    onCustomize: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const DashboardCustomizationScreen(),
                        ),
                      );
                    },
                    onRestore: config.restoreDefaults,
                  )
                else ...[
                  _PrimaryMonitoringSections(
                    config: config,
                    settings: settings,
                    esp32: esp32,
                  ),
                  if (config.isWidgetEnabled(DashboardWidgetType.systemOverview)) ...[
                    const SizedBox(height: 20),
                    _buildSection(
                      context,
                      DashboardWidgetType.systemOverview,
                      config: config,
                      settings: settings,
                      esp32: esp32,
                    ),
                  ],
                  for (final widgetType in visibleWidgets.where(
                    (w) =>
                        w != DashboardWidgetType.environment &&
                        w != DashboardWidgetType.generation &&
                        w != DashboardWidgetType.systemOverview,
                  )) ...[
                    const SizedBox(height: 20),
                    _buildSection(
                      context,
                      widgetType,
                      config: config,
                      settings: settings,
                      esp32: esp32,
                    ),
                  ],
                ],
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSection(
    BuildContext context,
    DashboardWidgetType type, {
    required DashboardConfigProvider config,
    required SettingsProvider settings,
    required Esp32Provider esp32,
  }) {
    final reading = esp32.currentReading;
    final batteryCurrent = reading?.batteryCurrent;
    final batteryStatus = reading == null
        ? 'Not connected'
        : (batteryCurrent == null
            ? 'Unavailable'
            : (batteryCurrent > 0.1
                ? 'Charging'
                : (batteryCurrent < -0.1 ? 'Discharging' : 'Standby')));

    final latestMaint = settings.latestMaintenanceRecord;
    final daysCleaned = settings.daysSinceLastCleaning();
    final lastCleanedText = latestMaint == null
        ? null
        : '${_formatDate(latestMaint.timestamp)} (${daysCleaned ?? 0}d ago)';

    switch (type) {
      case DashboardWidgetType.systemOverview:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'System Status',
              icon: Icons.hub_rounded,
            ),
            _SystemOverviewCard(esp32: esp32, settings: settings),
          ],
        );
      case DashboardWidgetType.generation:
        final hasTrueEfficiency =
            reading?.calculateConversionEfficiencyPct() != null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(
              title: hasTrueEfficiency
                  ? 'Solar Efficiency Monitoring'
                  : 'Solar Electrical Performance',
              icon: Icons.solar_power_rounded,
            ),
            SolarPerformanceSection(
              reading: reading,
              capacityKwp: settings.capacityKwp,
              isConnected: esp32.isConnected,
              isStale: esp32.selectedSession.isStale,
              lastUpdated: esp32.lastUpdated,
            ),
          ],
        );
      case DashboardWidgetType.liveReadings:
        // Ambient Temperature, Humidity, Panel Voltage, Panel Current, and Solar
        // Power live in the two combined cards above — keep only non-duplicated
        // supplementary metrics here so no card is duplicated on the dashboard.
        final supplementaryMetrics = config.enabledMetrics
            .where(
              (m) => m == LiveMetric.dailyEnergy || m == LiveMetric.panelTemp,
            )
            .toList(growable: false);
        if (supplementaryMetrics.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Additional Readings',
              icon: Icons.electric_bolt_rounded,
            ),
            LiveReadingsGrid(
              metrics: supplementaryMetrics,
              useMetricUnits: settings.useMetricUnits,
              reading: reading,
            ),
          ],
        );
      case DashboardWidgetType.environment:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Weather Monitoring',
              icon: Icons.cloud_queue_rounded,
            ),
            WeatherMonitoringSection(
              reading: reading,
              useMetricUnits: settings.useMetricUnits,
              isConnected: esp32.isConnected,
              isStale: esp32.selectedSession.isStale,
              lastUpdated: esp32.lastUpdated,
            ),
          ],
        );
      case DashboardWidgetType.battery:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Battery Status',
              icon: Icons.battery_charging_full_rounded,
            ),
            BatteryStatusCard(
              chargePct: reading?.batteryPercentage,
              voltage: reading?.batteryVoltage,
              status: batteryStatus,
              currentA: reading?.batteryCurrent,
            ),
          ],
        );
      case DashboardWidgetType.cleaning:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Cleaning Recommendation',
              icon: Icons.cleaning_services_rounded,
            ),
            CleaningRecommendationCard(
              panelPowerKw: reading?.panelPower,
              ratedCapacityKwp: settings.capacityKwp,
              daysSinceCleaned: daysCleaned,
              lastCleanedLabel: lastCleanedText,
              isEsp32Connected: esp32.isConnected,
              connectionError: esp32.lastError,
              activeChannels: reading?.activeChannelCount ?? 0,
              onLogCleaning: () => _promptLogCleaning(context, settings),
            ),
          ],
        );
      case DashboardWidgetType.weeklyChart:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Seven-Day Averages',
              icon: Icons.bar_chart_rounded,
            ),
            WeeklyAverageChart(days: esp32.lastSevenDays()),
          ],
        );
      case DashboardWidgetType.deviceStatus:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(
              title: 'Device Monitoring',
              icon: Icons.developer_board_rounded,
            ),
            _DeviceMonitoringCard(esp32: esp32),
            const SizedBox(height: 12),
            _SavedDevicesOverviewCard(esp32: esp32),
          ],
        );
    }
  }
}

/// Section 1 (Weather Monitoring) & Section 2 (Solar Efficiency / Electrical Performance).
/// Displays side-by-side on Windows / wide viewports (>= 760px) and stacked on mobile.
class _PrimaryMonitoringSections extends StatelessWidget {
  final DashboardConfigProvider config;
  final SettingsProvider settings;
  final Esp32Provider esp32;

  const _PrimaryMonitoringSections({
    required this.config,
    required this.settings,
    required this.esp32,
  });

  @override
  Widget build(BuildContext context) {
    final showWeather = config.isWidgetEnabled(DashboardWidgetType.environment);
    final showSolar = config.isWidgetEnabled(DashboardWidgetType.generation);
    if (!showWeather && !showSolar) return const SizedBox.shrink();

    final reading = esp32.currentReading;
    final hasTrueEfficiency =
        reading?.calculateConversionEfficiencyPct() != null;

    final weatherSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SectionHeader(
          title: 'Weather Monitoring',
          icon: Icons.cloud_queue_rounded,
        ),
        WeatherMonitoringSection(
          reading: reading,
          useMetricUnits: settings.useMetricUnits,
          isConnected: esp32.isConnected,
          isStale: esp32.selectedSession.isStale,
          lastUpdated: esp32.lastUpdated,
        ),
      ],
    );

    final solarSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        SectionHeader(
          title: hasTrueEfficiency
              ? 'Solar Efficiency Monitoring'
              : 'Solar Electrical Performance',
          icon: Icons.solar_power_rounded,
        ),
        SolarPerformanceSection(
          reading: reading,
          capacityKwp: settings.capacityKwp,
          isConnected: esp32.isConnected,
          isStale: esp32.selectedSession.isStale,
          lastUpdated: esp32.lastUpdated,
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.maxWidth.isFinite || constraints.maxWidth < 40) {
          return const SizedBox.shrink();
        }
        if (showWeather && showSolar && constraints.maxWidth >= 820) {
          return Row(
            key: const Key('desktop_side_by_side_cards'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: weatherSection),
              const SizedBox(width: 16),
              Expanded(child: solarSection),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showWeather) weatherSection,
            if (showWeather && showSolar) const SizedBox(height: 18),
            if (showSolar) solarSection,
          ],
        );
      },
    );
  }
}

/// Dashboard Device Selector & Active Node Summary Bar.
class _DashboardDeviceSelectorCard extends StatelessWidget {
  final Esp32Provider esp32;
  final String lastUpdatedText;

  const _DashboardDeviceSelectorCard({
    required this.esp32,
    required this.lastUpdatedText,
  });

  @override
  Widget build(BuildContext context) {
    final selected = esp32.selectedDevice;
    final sessions = esp32.deviceSessions;

    return Container(
      key: const Key('dashboard_device_selector'),
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.developer_board_rounded,
                size: 18,
                color: AppTheme.primaryDarkBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Active Node · ${selected.name}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              StatusChip(
                label: esp32.connectionLabel,
                type: esp32.isConnected
                    ? StatusType.online
                    : (esp32.lastError != null
                        ? StatusType.offline
                        : StatusType.standby),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Hotspot: ${selected.normalizedHotspotSsid} · '
            'Address: ${selected.ipAddress}:${selected.port}${selected.normalizedEndpointPath} · '
            'Updated: $lastUpdatedText',
            style: const TextStyle(
              fontSize: 11,
              color: AppTheme.textSecond,
              height: 1.35,
            ),
          ),
          if (sessions.length > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final s in sessions)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        key: Key('select_dashboard_device_${s.device.id}'),
                        label: Text(
                          '${s.device.name} (${s.profileStateLabel})',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: s.device.id == selected.id
                                ? Colors.white
                                : AppTheme.textPrimary,
                          ),
                        ),
                        selected: s.device.id == selected.id,
                        selectedColor: AppTheme.primaryDarkBlue,
                        backgroundColor: AppTheme.bgDeep,
                        onSelected: (_) => esp32.selectDevice(s.device.id),
                      ),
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

/// Overview of all saved ESP32 devices and their individual connection states.
class _SavedDevicesOverviewCard extends StatelessWidget {
  final Esp32Provider esp32;

  const _SavedDevicesOverviewCard({required this.esp32});

  @override
  Widget build(BuildContext context) {
    final sessions = esp32.deviceSessions;
    final selectedId = esp32.selectedDeviceId;

    return Container(
      key: const Key('dashboard_devices_overview_card'),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'All Saved ESP32 Devices',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '${esp32.connectedDeviceCount} / ${sessions.length} Connected',
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryDarkBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < sessions.length; i++) ...[
            Builder(
              builder: (context) {
                final s = sessions[i];
                final r = s.lastReceivedReading;
                final isSel = s.device.id == selectedId;
                return InkWell(
                  onTap: () => esp32.selectDevice(s.device.id),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          isSel
                              ? Icons.radio_button_checked_rounded
                              : Icons.radio_button_off_rounded,
                          size: 16,
                          color: isSel
                              ? AppTheme.primaryDarkBlue
                              : AppTheme.textSecond,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${s.device.name} · SSID: ${s.device.normalizedHotspotSsid} (${s.device.ipAddress}:${s.device.port})',
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              Text(
                                'Saved Profile · Temp: ${r?.ambientTemperature?.toStringAsFixed(1) ?? "—"} °C · '
                                'Humidity: ${r?.humidity?.toStringAsFixed(1) ?? "—"} %',
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecond,
                                ),
                              ),
                            ],
                          ),
                        ),
                        StatusChip(
                          label: s.profileStateLabel,
                          type: s.isConnected
                              ? StatusType.online
                              : (s.hasConnectionFailure
                                  ? StatusType.offline
                                  : StatusType.standby),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (i < sessions.length - 1)
              const Divider(height: 12, color: AppTheme.divider),
          ],
        ],
      ),
    );
  }
}

class _SystemOverviewCard extends StatelessWidget {
  final Esp32Provider esp32;
  final SettingsProvider settings;

  const _SystemOverviewCard({required this.esp32, required this.settings});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<CustomerAuthProvider>();
    final customer = auth.account;
    final reading = esp32.currentReading;
    final activeChannels = reading?.activeChannelCount ?? 0;
    final hasError = esp32.lastError != null;
    final liveSystemStatus = esp32.systemStatus;
    final hasCustomSystemStatus =
        liveSystemStatus != null && liveSystemStatus.trim().isNotEmpty;
    final healthLabel = hasError
        ? 'Attention Required'
        : (esp32.isConnected
            ? 'Operational ($activeChannels/${SensorReading.totalSupportedChannels} sensors)'
            : 'Standby · Node Disconnected');

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(
        color: AppTheme.bgCard,
        borderColor: esp32.isConnected
            ? AppTheme.accentGreen.withValues(alpha: 0.35)
            : AppTheme.divider,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'System Overview',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              hasCustomSystemStatus
                  ? StatusChip.fromString(liveSystemStatus)
                  : StatusChip(
                      label: esp32.connectionLabel,
                      type: esp32.isConnected
                          ? StatusType.online
                          : (hasError ? StatusType.offline : StatusType.standby),
                    ),
            ],
          ),
          const SizedBox(height: 12),
          if (customer != null && auth.isAuthenticated)
            LabelValueRow(
              icon: Icons.person_outline_rounded,
              label: 'Customer',
              value: customer.username.isNotEmpty
                  ? '${customer.fullName} (@${customer.username})'
                  : customer.email,
            ),
          LabelValueRow(
            icon: Icons.devices_other_rounded,
            label: 'Fleet summary',
            value:
                '${esp32.devices.length} registered · ${esp32.onlineDeviceCount} online · ${esp32.offlineDeviceCount} offline',
          ),
          LabelValueRow(
            icon: Icons.developer_board_rounded,
            label: 'Selected node',
            value:
                '${esp32.selectedDevice.name} (${esp32.selectedDevice.id})',
          ),
          LabelValueRow(
            icon: Icons.info_outline_rounded,
            label: 'System status',
            value: hasCustomSystemStatus
                ? liveSystemStatus
                : esp32.connectionLabel,
            valueColor: hasError
                ? AppTheme.accentRed
                : (esp32.isConnected ? AppTheme.accentGreen : AppTheme.textSecond),
          ),
          LabelValueRow(
            icon: Icons.sync_rounded,
            label: 'Data synchronization',
            value: esp32.isFirebaseStreaming
                ? 'Firebase Cloud Realtime Stream'
                : (esp32.isPolling
                    ? 'Local ESP32 HTTP Active (4s)'
                    : 'Standby · Local HTTP Fallback'),
            valueColor: (esp32.isFirebaseStreaming || esp32.isPolling)
                ? AppTheme.accentGreen
                : AppTheme.textSecond,
          ),
          LabelValueRow(
            icon: Icons.health_and_safety_rounded,
            label: 'System health',
            value: healthLabel,
            valueColor: hasError ? AppTheme.accentRed : null,
          ),
          LabelValueRow(
            icon: Icons.history_rounded,
            label: 'Stored history',
            value: '${esp32.history.length} samples',
          ),
          LabelValueRow(
            icon: Icons.cleaning_services_outlined,
            label: 'Maintenance log',
            value: settings.maintenanceRecords.isEmpty
                ? 'No cleanings logged'
                : '${settings.maintenanceRecords.length} record(s) · Latest: ${settings.latestMaintenanceRecord!.action}',
          ),
          if (!esp32.isConnected) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const Key('dashboard_connect_button'),
                onPressed: esp32.isRefreshing ? null : esp32.connect,
                icon: const Icon(Icons.link_rounded, size: 16),
                label: Text(
                  esp32.isRefreshing ? 'Connecting…' : 'Connect to ESP32 Node',
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DeviceMonitoringCard extends StatelessWidget {
  final Esp32Provider esp32;

  const _DeviceMonitoringCard({required this.esp32});

  @override
  Widget build(BuildContext context) {
    final reading = esp32.currentReading;
    final active = reading?.activeChannelCount ?? 0;
    final dt = esp32.lastUpdated;
    final lastComm = dt == null
        ? 'No communication yet'
        : '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabelValueRow(
            icon: Icons.badge_rounded,
            label: 'Device name',
            value: esp32.selectedDevice.name,
          ),
          LabelValueRow(
            icon: Icons.lan_rounded,
            label: 'ESP32 endpoint',
            value: esp32.selectedDevice.endpointUrl,
          ),
          LabelValueRow(
            icon: Icons.sensors_rounded,
            label: 'Sensor availability',
            value: esp32.hasLiveReading
                ? '$active of ${SensorReading.totalSupportedChannels} connected'
                : 'Not connected',
            valueColor: esp32.hasLiveReading ? null : AppTheme.textSecond,
          ),
          LabelValueRow(
            icon: Icons.access_time_rounded,
            label: 'Last communication',
            value: lastComm,
            valueColor: dt == null ? AppTheme.textSecond : null,
          ),
          LabelValueRow(
            icon: Icons.error_outline_rounded,
            label: 'Connection errors',
            value: esp32.lastError ?? 'None',
            valueColor:
                esp32.lastError == null ? AppTheme.accentGreen : AppTheme.accentRed,
          ),
        ],
      ),
    );
  }
}

class _EmptyDashboardCard extends StatelessWidget {
  final VoidCallback onCustomize;
  final VoidCallback onRestore;

  const _EmptyDashboardCard({
    required this.onCustomize,
    required this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: [
          const Icon(
            Icons.dashboard_customize_rounded,
            size: 36,
            color: AppTheme.primaryDarkBlue,
          ),
          const SizedBox(height: 10),
          const Text(
            'No dashboard widgets visible',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Enable widgets in Settings or restore the default layout.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onCustomize,
                  child: const Text('Customize'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: onRestore,
                  child: const Text('Restore Default'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SystemEmblem extends StatelessWidget {
  final bool connected;

  const _SystemEmblem({required this.connected});

  @override
  Widget build(BuildContext context) {
    return PristineBrandMark(
      size: 46,
      muted: !connected,
    );
  }
}
