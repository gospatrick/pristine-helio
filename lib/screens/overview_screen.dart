import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/cleaning_recommendation_card.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/status_chip.dart';
import '../widgets/voltage_performance_chart.dart';
import '../widgets/weekly_performance_summary_card.dart';
import 'analytics_screen.dart';
import 'maintenance_screen.dart';

/// OverviewScreen — Primary Navigation 01.
/// Minimal commercial layout featuring:
///   A. Solar Panel Cleaning Status card (top)
///   B. Interactive Solar Performance Graph (Voltage over Daily / Weekly / Monthly)
class OverviewScreen extends StatelessWidget {
  final VoidCallback? onViewCleaningServices;

  const OverviewScreen({super.key, this.onViewCleaningServices});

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
    final session = esp32.selectedSession;
    final reading = esp32.currentReading;
    final devices = esp32.devices;
    final selectedDevice = esp32.selectedDevice;

    return RefreshIndicator(
      color: AppTheme.deepBurgundy,
      backgroundColor: AppTheme.bgCard,
      onRefresh: () => esp32.refresh(),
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
                  isConnected: esp32.isConnected,
                  isRefreshing: esp32.isRefreshing,
                  isSimulated: esp32.isDemoMode,
                  devices: devices.map((d) => (d.id, d.name)).toList(),
                  selectedDeviceId: esp32.selectedDeviceId,
                  onSelectDevice: esp32.selectDevice,
                  onRefresh: () => esp32.refresh(),
                ),
                const SizedBox(height: 16),
                if (esp32.isDemoMode) const DemoDataBanner(),
                TelemetryStatusBanners(
                  ownershipBlockedNotice: esp32.ownershipBlockedNotice,
                  connectionError: session.lastError,
                  isConnected: session.isConnected,
                  isFreshnessUnverified: session.isFreshnessUnverified,
                  hasVerifiedLiveUpdates: session.hasVerifiedLiveUpdates,
                ),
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

class _DeviceHeaderStrip extends StatelessWidget {
  final String deviceName;
  final String deviceId;
  final String stateLabel;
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
    final statusColor = isSimulated
        ? AppTheme.accentAmber
        : (isConnected ? AppTheme.accentGreen : AppTheme.textSecond);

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
            tooltip: 'Refresh telemetry',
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
                    color: AppTheme.deepBurgundy,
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
                DataSourceTag(isSimulated: isSimulated),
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
              DataSourceTag(isSimulated: isSimulated),
              refreshBtn,
            ],
          );
        },
      ),
    );
  }
}
