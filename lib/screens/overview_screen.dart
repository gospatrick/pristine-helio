import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/solar_standards.dart';
import '../core/theme.dart';
import '../core/units.dart';
import '../models/sensor_reading.dart';
import '../providers/air_quality_provider.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/weather_provider.dart';
import '../widgets/cleaning_recommendation_card.dart';
import '../widgets/cloud_coverage_card.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/service_technician_banner.dart';
import '../widgets/status_chip.dart';
import '../widgets/voltage_performance_chart.dart';
import '../widgets/weekly_performance_summary_card.dart';
import 'analytics_screen.dart';
import 'maintenance_screen.dart';

/// OverviewScreen — Simplified, plain-language solar monitoring dashboard:
///   1. Device status strip
///   2. Live Solar Summary card (real Firebase/ESP32 readings + 12 V reference)
///   3. Cleaning Recommendation card (real data + cloud cover context)
///   4. Cloud Coverage card (Open-Meteo regional estimate, kept separate)
///   5. Walking Service Technician banner (lightweight 2D vector animation)
///   6. Live Voltage History chart (only when real samples exist)
///   7. Weekly Performance Summary
class OverviewScreen extends StatelessWidget {
  final VoidCallback? onViewCleaningServices;
  final VoidCallback? onOpenAirQuality;

  const OverviewScreen({
    super.key,
    this.onViewCleaningServices,
    this.onOpenAirQuality,
  });

  String _formatLastCleaned(SettingsProvider settings) {
    final latest = settings.latestMaintenanceRecord;
    if (latest == null) return 'Not recorded';
    final days = settings.daysSinceLastCleaning();
    if (days == 0) return 'Today';
    if (days == 1) return '1 day ago';
    return '$days days ago';
  }

  Future<void> _promptLogCleaning(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final actionCtrl = TextEditingController(text: 'Panel Cleaning');
    final notesCtrl = TextEditingController();

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Record Panel Cleaning'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: actionCtrl,
                decoration: const InputDecoration(labelText: 'Action'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'e.g. Rinsed surface dust',
                ),
                maxLines: 2,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final action = actionCtrl.text.trim().isEmpty
                    ? 'Panel Cleaning'
                    : actionCtrl.text.trim();
                await settings.logMaintenance(
                  action: action,
                  notes: notesCtrl.text.trim(),
                );
                if (!ctx.mounted) return;
                Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      actionCtrl.dispose();
      notesCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final weather = context.watch<WeatherProvider>();
    final session = esp32.selectedSession;
    final reading = esp32.currentReading;
    final devices = esp32.devices;
    final selectedDevice = esp32.selectedDevice;
    final weatherSnap = weather.snapshot;

    return RefreshIndicator(
      color: AppTheme.primaryDarkBlue,
      backgroundColor: AppTheme.bgCard,
      onRefresh: () async {
        final auth = context.read<CustomerAuthProvider?>();
        final aq = context.read<AirQualityProvider>();
        if (auth != null &&
            auth.isAuthenticated &&
            auth.session != null &&
            (esp32.devices.isEmpty || esp32.ownershipBlockedNotice != null)) {
          await auth.refreshOwnedDevices();
          await esp32.bindAuthenticatedCustomer(
            session: auth.session!,
            ownedDevices: auth.ownedDevices,
          );
        }
        // Refresh all 3 independent data sources concurrently without blocking hardware on external APIs.
        await Future.wait([
          esp32.refresh(),
          weather.refresh(),
          aq.refresh(),
        ]);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DeviceHeaderStrip(
                  deviceName: selectedDevice.name,
                  deviceId: selectedDevice.id,
                  stateLabel: session.profileStateLabel,
                  healthStatus: esp32.selectedHealthStatus,
                  isConnected: esp32.isConnected,
                  isRefreshing: esp32.isRefreshing,
                  isSimulated: esp32.isDemoMode,
                  devices: devices.map((d) => (d.id, d.name)).toList(),
                  selectedDeviceId: esp32.selectedDeviceId,
                  onSelectDevice: esp32.selectDevice,
                  onRefresh: () async {
                    final auth = context.read<CustomerAuthProvider?>();
                    if (auth != null &&
                        auth.isAuthenticated &&
                        auth.session != null &&
                        (esp32.devices.isEmpty ||
                            esp32.ownershipBlockedNotice != null)) {
                      await auth.refreshOwnedDevices();
                      await esp32.bindAuthenticatedCustomer(
                        session: auth.session!,
                        ownedDevices: auth.ownedDevices,
                      );
                    }
                    await esp32.refresh();
                  },
                ),
                const SizedBox(height: 16),
                if (esp32.isDemoMode) const DemoDataBanner(),
                TelemetryStatusBanners(
                  ownershipBlockedNotice: esp32.ownershipBlockedNotice,
                  quotaExceededNotice: esp32.quotaExceededNotice,
                  connectionError: session.lastError,
                  isConnected: session.isConnected,
                  isFreshnessUnverified: session.isFreshnessUnverified,
                  hasVerifiedLiveUpdates: session.hasVerifiedLiveUpdates,
                  deviceHealthStatus: esp32.selectedHealthStatus,
                ),
                _LiveSolarSummaryCard(
                  reading: reading,
                  isConnected: esp32.isConnected,
                  isSimulated: esp32.isDemoMode,
                  isFreshnessUnverified: session.isFreshnessUnverified,
                  lastUpdated: esp32.lastUpdated,
                  useMetricUnits: settings.useMetricUnits,
                ),
                const SizedBox(height: 18),
                CleaningRecommendationCard(
                  panelPowerKw: reading?.effectivePowerKw,
                  ratedCapacityKwp: settings.capacityKwp,
                  daysSinceCleaned: settings.daysSinceLastCleaning(),
                  lastCleanedLabel: _formatLastCleaned(settings),
                  isEsp32Connected: esp32.isConnected,
                  connectionError: esp32.lastError,
                  activeChannels: reading?.activeChannelCount ?? 0,
                  panelVoltage: reading?.panelVoltage,
                  panelCurrent: reading?.panelCurrent,
                  irradianceWm2: reading?.solarIrradianceWm2,
                  ambientTemperature: reading?.ambientTemperature,
                  humidity: reading?.humidity,
                  panelTemperature: reading?.panelTemperature,
                  dustLevel: reading?.dustLevel,
                  cloudCoverPct: weatherSnap?.cloudCoverPct,
                  openMeteoRadiationWm2: weatherSnap?.shortwaveRadiationWm2,
                  history: esp32.history,
                  electricalUnitsUnverified:
                      reading?.hasUnverifiedElectricalUnits ?? false,
                  isFreshnessUnverified: session.isFreshnessUnverified,
                  isSimulated: esp32.isDemoMode,
                  lastEvaluatedAt: esp32.lastUpdated,
                  onLogCleaning: () => _promptLogCleaning(context, settings),
                  onViewCleaningServices: onViewCleaningServices,
                ),
                const SizedBox(height: 18),
                CloudCoverageCard(
                  onOpenAirQuality: onOpenAirQuality,
                ),
                const SizedBox(height: 16),
                const ServiceTechnicianBanner(),
                const SizedBox(height: 18),
                VoltagePerformanceChart(
                  readings: esp32.history,
                  currentReading: reading,
                  isConnected: esp32.isConnected,
                  isSimulated: esp32.isDemoMode,
                ),
                const SizedBox(height: 18),
                WeeklyPerformanceSummaryCard(
                  sevenDays: esp32.lastSevenDays(),
                  history: esp32.history,
                  lastUpdated: esp32.lastUpdated,
                  isFreshnessUnverified: session.isFreshnessUnverified,
                  isSimulated: esp32.isDemoMode,
                  useMetricUnits: settings.useMetricUnits,
                  onOpenAnalytics: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          backgroundColor: AppTheme.bgDeep,
                          appBar: AppBar(
                            title: const Text('Solar Performance Analytics'),
                          ),
                          body: const AnalyticsScreen(),
                        ),
                      ),
                    );
                  },
                  onOpenMaintenance: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => Scaffold(
                          backgroundColor: AppTheme.bgDeep,
                          appBar: AppBar(
                            title: const Text('Maintenance & Safety Checklist'),
                          ),
                          body: const MaintenanceScreen(),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveSolarSummaryCard extends StatelessWidget {
  final SensorReading? reading;
  final bool isConnected;
  final bool isSimulated;
  final bool isFreshnessUnverified;
  final DateTime? lastUpdated;
  final bool useMetricUnits;

  const _LiveSolarSummaryCard({
    required this.reading,
    required this.isConnected,
    required this.isSimulated,
    required this.isFreshnessUnverified,
    required this.lastUpdated,
    required this.useMetricUnits,
  });

  static String _formatUpdated(DateTime? dt) {
    if (dt == null) return 'Waiting for device data';
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} · $hh:$mm:$ss';
  }

  String _formatTemp(double? tempC) {
    if (tempC == null) return 'Waiting for device data';
    final f = formatTemperature(tempC, metric: useMetricUnits);
    return '${f.value} ${f.unit}';
  }

  @override
  Widget build(BuildContext context) {
    final unverifiedUnits = reading?.hasUnverifiedElectricalUnits ?? false;
    final voltage = reading?.panelVoltage;
    final current = reading?.panelCurrent;
    final powerW = unverifiedUnits ? null : reading?.effectivePowerWatts;
    final panelTempC = reading?.panelTemperature;
    final airTempC = reading?.ambientTemperature;
    final humidity = reading?.humidity;

    final voltageStatus = SolarVoltageStandard.compare(
      unverifiedUnits ? null : voltage,
    );
    final voltageStatusLabel = unverifiedUnits
        ? 'Checking units'
        : SolarVoltageStandard.statusText(voltageStatus);
    final voltageStatusColor = unverifiedUnits
        ? AppTheme.secondaryBlue
        : SolarVoltageStandard.statusColor(voltageStatus);

    return Container(
      key: const Key('live_solar_summary_card'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(
        borderColor: isConnected ? AppTheme.daylightBlue : AppTheme.divider,
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryDarkBlue,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.solar_power_rounded,
                      size: 20,
                      color: AppTheme.sunriseYellow,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'YOUR SOLAR PANEL',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                            color: AppTheme.textSecond,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Live sensor readings',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              SourceOriginBadge(
                label: isSimulated
                    ? 'DEMO DATA (SIMULATED)'
                    : 'Live Hardware (Firebase)',
                icon: isSimulated
                    ? Icons.science_outlined
                    : Icons.sensors_rounded,
                color: isSimulated
                    ? AppTheme.primaryDarkBlue
                    : (isConnected
                        ? AppTheme.accentGreen
                        : AppTheme.secondaryBlue),
                backgroundColor: isSimulated
                    ? AppTheme.sunriseYellow.withValues(alpha: 0.30)
                    : AppTheme.veryLightSky,
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 780
                  ? 3
                  : (constraints.maxWidth >= 420 ? 2 : 1);
              const spacing = 12.0;
              final tileWidth =
                  (constraints.maxWidth - spacing * (cols - 1)) / cols;
              final tiles = [
                _SimpleMetricTile(
                  icon: Icons.bolt_rounded,
                  label: 'Voltage',
                  value: voltage == null
                      ? 'Waiting for device data'
                      : '${voltage.toStringAsFixed(2)} V',
                  available: voltage != null,
                  subtitle: SolarVoltageStandard.label,
                  badgeText: voltage != null ? voltageStatusLabel : null,
                  badgeColor: voltageStatusColor,
                ),
                _SimpleMetricTile(
                  icon: Icons.electric_meter_rounded,
                  label: 'Current',
                  value: current == null
                      ? 'Waiting for device data'
                      : '${current.toStringAsFixed(2)} A',
                  available: current != null,
                  subtitle: 'Electricity flowing',
                ),
                _SimpleMetricTile(
                  icon: Icons.flash_on_rounded,
                  label: 'Power',
                  value: powerW == null
                      ? 'Waiting for device data'
                      : '${powerW.toStringAsFixed(1)} W',
                  available: powerW != null,
                  subtitle: unverifiedUnits
                      ? 'Checking sensor units'
                      : 'Energy right now',
                ),
                _SimpleMetricTile(
                  icon: Icons.thermostat_rounded,
                  label: 'Panel temperature',
                  value: _formatTemp(panelTempC),
                  available: panelTempC != null,
                  subtitle: 'Surface warmth',
                ),
                _SimpleMetricTile(
                  icon: Icons.device_thermostat_rounded,
                  label: 'Air temperature',
                  value: _formatTemp(airTempC),
                  available: airTempC != null,
                  subtitle: 'From your sensor',
                ),
                _SimpleMetricTile(
                  icon: Icons.water_drop_rounded,
                  label: 'Humidity',
                  value: humidity == null
                      ? 'Waiting for device data'
                      : '${humidity.toStringAsFixed(0)}%',
                  available: humidity != null,
                  subtitle: 'Moisture in the air',
                ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: tiles
                    .map((t) => SizedBox(width: tileWidth, child: t))
                    .toList(growable: false),
              );
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(
                Icons.schedule_rounded,
                size: 13,
                color: AppTheme.textSecond,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  isFreshnessUnverified
                      ? 'Last updated: checking freshness'
                      : 'Last updated: ${_formatUpdated(lastUpdated)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecond,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SimpleMetricTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String subtitle;
  final bool available;
  final String? badgeText;
  final Color? badgeColor;

  const _SimpleMetricTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.subtitle,
    required this.available,
    this.badgeText,
    this.badgeColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.veryLightSky,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: available
                    ? AppTheme.primaryDarkBlue
                    : AppTheme.sageGrey,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecond,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: available ? 20 : 13,
              fontWeight: FontWeight.w800,
              color: available ? AppTheme.primaryDarkBlue : AppTheme.sageGrey,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 10.5,
                  color: AppTheme.textSecond,
                ),
              ),
              if (badgeText != null)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: (badgeColor ?? AppTheme.secondaryBlue)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeText!,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: badgeColor ?? AppTheme.secondaryBlue,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DeviceHeaderStrip extends StatelessWidget {
  final String deviceName;
  final String deviceId;
  final String stateLabel;
  final DeviceHealthStatus healthStatus;
  final bool isConnected;
  final bool isRefreshing;
  final bool isSimulated;
  final List<(String, String)> devices;
  final String selectedDeviceId;
  final ValueChanged<String> onSelectDevice;
  final VoidCallback onRefresh;

  const _DeviceHeaderStrip({
    required this.deviceName,
    required this.deviceId,
    required this.stateLabel,
    required this.healthStatus,
    required this.isConnected,
    required this.isRefreshing,
    this.isSimulated = false,
    required this.devices,
    required this.selectedDeviceId,
    required this.onSelectDevice,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final Color statusColor;
    if (isSimulated) {
      statusColor = AppTheme.accentAmber;
    } else {
      switch (healthStatus) {
        case DeviceHealthStatus.online:
          statusColor = AppTheme.accentGreen;
          break;
        case DeviceHealthStatus.partial:
          statusColor = AppTheme.accentAmber;
          break;
        case DeviceHealthStatus.waitingForData:
          statusColor = AppTheme.primaryDarkBlue;
          break;
        case DeviceHealthStatus.registrationError:
          statusColor = AppTheme.accentRed;
          break;
        case DeviceHealthStatus.offline:
          statusColor = AppTheme.textSecond;
          break;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.divider),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 460;
          final selector = devices.length > 1
              ? DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    isDense: true,
                    isExpanded: true,
                    value: selectedDeviceId,
                    items: devices
                        .map(
                          (d) => DropdownMenuItem<String>(
                            value: d.$1,
                            child: Text(
                              d.$2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value != null) onSelectDevice(value);
                    },
                  ),
                )
              : Text(
                  '$deviceName · $stateLabel',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                );
          final refreshBtn = IconButton(
            key: const Key('overview_refresh_button'),
            tooltip: 'Refresh readings',
            onPressed: isRefreshing ? null : onRefresh,
            icon: isRefreshing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(
                    Icons.refresh_rounded,
                    size: 18,
                    color: AppTheme.primaryDarkBlue,
                  ),
            visualDensity: VisualDensity.compact,
          );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: selector),
                    refreshBtn,
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (!isSimulated) StatusChip.fromString(healthStatus.label),
                    DataSourceTag(isSimulated: isSimulated),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: selector),
              const SizedBox(width: 8),
              if (!isSimulated) ...[
                StatusChip.fromString(healthStatus.label),
                const SizedBox(width: 8),
              ],
              DataSourceTag(isSimulated: isSimulated),
              refreshBtn,
            ],
          );
        },
      ),
    );
  }
}
