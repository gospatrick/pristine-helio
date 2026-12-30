import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/sensor_reading.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/array_auxiliary_section.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/solar_performance_section.dart';
import '../widgets/status_chip.dart';
import '../widgets/weather_monitoring_section.dart';
import 'analytics_screen.dart';

/// ReadingsScreen — Primary Navigation 02.
/// Minimal commercial layout containing exactly 3 focused monitoring sections:
///   A. Weather Monitoring (ESP32 DHT11 Ambient Temp + Humidity)
///   B. Solar Electrical Performance (Voltage, Current, P = V x I Power)
///   C. Solar Panel Temperature (Dedicated surface probe card, never ambient fallback)
class ReadingsScreen extends StatelessWidget {
  const ReadingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final session = esp32.selectedSession;
    final reading = esp32.currentReading;
    final isStale = session.isStale;
    final isFreshnessUnverified = session.isFreshnessUnverified;
    final wide = MediaQuery.sizeOf(context).width >= 900;

    return RefreshIndicator(
      color: AppTheme.primaryDarkBlue,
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
                if (esp32.isDemoMode) const DemoDataBanner(),
                TelemetryStatusBanners(
                  ownershipBlockedNotice: esp32.ownershipBlockedNotice,
                  quotaExceededNotice: esp32.quotaExceededNotice,
                  connectionError: session.lastError,
                  isConnected: session.isConnected,
                  isFreshnessUnverified: isFreshnessUnverified,
                  hasVerifiedLiveUpdates: session.hasVerifiedLiveUpdates,
                  deviceHealthStatus: esp32.selectedHealthStatus,
                ),
                if (wide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: WeatherMonitoringSection(
                          reading: reading,
                          useMetricUnits: settings.useMetricUnits,
                          isConnected: esp32.isConnected,
                          isStale: isStale,
                          isFreshnessUnverified: isFreshnessUnverified,
                          isSimulated: esp32.isDemoMode,
                          lastUpdated: esp32.lastUpdated,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: SolarPerformanceSection(
                          reading: reading,
                          capacityKwp: settings.capacityKwp,
                          isConnected: esp32.isConnected,
                          isStale: isStale,
                          isFreshnessUnverified: isFreshnessUnverified,
                          isSimulated: esp32.isDemoMode,
                          lastUpdated: esp32.lastUpdated,
                        ),
                      ),
                    ],
                  )
                else ...[
                  WeatherMonitoringSection(
                    reading: reading,
                    useMetricUnits: settings.useMetricUnits,
                    isConnected: esp32.isConnected,
                    isStale: isStale,
                    isFreshnessUnverified: isFreshnessUnverified,
                    isSimulated: esp32.isDemoMode,
                    lastUpdated: esp32.lastUpdated,
                  ),
                  const SizedBox(height: 16),
                  SolarPerformanceSection(
                    reading: reading,
                    capacityKwp: settings.capacityKwp,
                    isConnected: esp32.isConnected,
                    isStale: isStale,
                    isFreshnessUnverified: isFreshnessUnverified,
                    isSimulated: esp32.isDemoMode,
                    lastUpdated: esp32.lastUpdated,
                  ),
                ],
                const SizedBox(height: 16),
                _PanelTemperatureCard(
                  reading: reading,
                  useMetricUnits: settings.useMetricUnits,
                  isConnected: esp32.isConnected,
                  isStale: isStale,
                  isFreshnessUnverified: isFreshnessUnverified,
                  isSimulated: esp32.isDemoMode,
                  lastUpdated: esp32.lastUpdated,
                ),
                const SizedBox(height: 16),
                ArrayAuxiliarySection(
                  reading: reading,
                  ratedCapacityKwp: settings.capacityKwp,
                  isConnected: esp32.isConnected,
                  isFreshnessUnverified: isFreshnessUnverified,
                  isSimulated: esp32.isDemoMode,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('readings_open_analytics_button'),
                    onPressed: () {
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
                    icon: const Icon(Icons.analytics_outlined, size: 18),
                    label: const Text('View Historical Analytics'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primaryDarkBlue,
                      side: const BorderSide(color: AppTheme.primaryDarkBlue),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PanelTemperatureCard extends StatelessWidget {
  final SensorReading? reading;
  final bool useMetricUnits;
  final bool isConnected;
  final bool isStale;
  final bool isFreshnessUnverified;
  final bool isSimulated;
  final DateTime? lastUpdated;

  const _PanelTemperatureCard({
    required this.reading,
    required this.useMetricUnits,
    required this.isConnected,
    required this.isStale,
    this.isFreshnessUnverified = false,
    this.isSimulated = false,
    required this.lastUpdated,
  });

  String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'No sample recorded';
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year} · $hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    // CRITICAL: Never substitute ambientTemperature for missing panel surface temp.
    final double? panelTempC = reading?.panelTemperature;
    final bool hasValue = panelTempC != null;

    final String formattedTemp;
    if (!hasValue) {
      formattedTemp = 'Unavailable';
    } else if (useMetricUnits) {
      formattedTemp = '${panelTempC.toStringAsFixed(1)} °C';
    } else {
      final f = (panelTempC * 9 / 5) + 32;
      formattedTemp = '${f.toStringAsFixed(1)} °F';
    }

    final String statusLabel;
    final Color statusColor;
    if (isSimulated) {
      statusLabel = 'Simulated';
      statusColor = AppTheme.accentAmber;
    } else if (isFreshnessUnverified && hasValue) {
      statusLabel = 'Unverified';
      statusColor = AppTheme.accentAmber;
    } else if (!isConnected) {
      statusLabel = 'Offline';
      statusColor = AppTheme.textSecond;
    } else if (isStale) {
      statusLabel = 'Stale';
      statusColor = AppTheme.accentAmber;
    } else if (!hasValue) {
      statusLabel = 'Sensor Not Connected';
      statusColor = AppTheme.textSecond;
    } else {
      statusLabel = 'Live';
      statusColor = AppTheme.accentGreen;
    }

    return Container(
      key: const Key('panel_temperature_card'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: AppTheme.accentOrange.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppTheme.accentOrange.withValues(alpha: 0.25),
                  ),
                ),
                child: const Icon(
                  Icons.thermostat_auto_rounded,
                  color: AppTheme.accentOrange,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Solar Panel Temperature',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Dedicated Module Surface Sensor',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                key: const Key('panel_temperature_status_badge'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: statusColor.withValues(alpha: 0.3)),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          DataSourceTag(isSimulated: isSimulated),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppTheme.bgDeep,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'PANEL SURFACE TEMPERATURE',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.9,
                          color: AppTheme.textSecond,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        formattedTemp,
                        key: const Key('panel_temperature_value'),
                        style: TextStyle(
                          fontSize: hasValue ? 28 : 20,
                          fontWeight: FontWeight.w800,
                          color: hasValue
                              ? AppTheme.textPrimary
                              : AppTheme.textSecond,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text(
                        'LAST UPDATED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: AppTheme.textSecond,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isFreshnessUnverified
                            ? 'Freshness unverified'
                            : _formatTimestamp(lastUpdated),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!hasValue) ...[
            const SizedBox(height: 10),
            const Text(
              'No dedicated PV module surface thermometer reading is currently reported. Ambient air temperature is never substituted.',
              style: TextStyle(
                fontSize: 11,
                color: AppTheme.textSecond,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
