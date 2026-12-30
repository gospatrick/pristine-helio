import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/weather_provider.dart';
import '../screens/weather_screen.dart';
import 'data_source_widgets.dart';

/// Dedicated Cloud Coverage card backed exclusively by Open-Meteo regional
/// weather data for Hosur, Tamil Nadu.
///
/// Strictly separate from ESP32 hardware readings; displays `"Not available"`
/// whenever the API does not return a cloud-cover value (never fabricates one).
class CloudCoverageCard extends StatelessWidget {
  final VoidCallback? onOpenAirQuality;
  final VoidCallback? onOpenWeather;

  const CloudCoverageCard({
    super.key,
    this.onOpenAirQuality,
    this.onOpenWeather,
  });

  static String _formatUpdated(DateTime? dt) {
    if (dt == null) return 'Not updated yet';
    final local = dt.toLocal();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} · $hh:$mm';
  }

  static String _skyLabel(double? pct) {
    if (pct == null) return 'Not available';
    if (pct < 20) return 'Clear sky';
    if (pct < 50) return 'Partly cloudy';
    if (pct < 80) return 'Mostly cloudy';
    return 'Very cloudy';
  }

  static IconData _skyIcon(double? pct) {
    if (pct == null) return Icons.cloud_off_rounded;
    if (pct < 20) return Icons.wb_sunny_rounded;
    if (pct < 60) return Icons.wb_cloudy_rounded;
    return Icons.cloud_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final weather = context.watch<WeatherProvider>();
    final snap = weather.snapshot;
    final cloudPct = snap?.cloudCoverPct;
    final clamped = cloudPct == null ? 0.0 : (cloudPct / 100.0).clamp(0.0, 1.0);
    final skyColor = cloudPct == null
        ? AppTheme.sageGrey
        : (cloudPct < 25 ? AppTheme.primaryDarkBlue : AppTheme.secondaryBlue);

    return Container(
      key: const Key('cloud_coverage_card'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(
        borderColor: AppTheme.lightSkyBlue,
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
                      color: AppTheme.veryLightSky,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.lightSkyBlue),
                    ),
                    child: Icon(
                      _skyIcon(cloudPct),
                      size: 22,
                      color: cloudPct != null && cloudPct < 25
                          ? AppTheme.sunriseYellow
                          : AppTheme.primaryDarkBlue,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'CLOUD COVERAGE',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.0,
                          color: AppTheme.textSecond,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Hosur, Tamil Nadu',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SourceOriginBadge(
                label: 'Estimated weather data · Open-Meteo',
                icon: Icons.cloud_outlined,
                color: AppTheme.secondaryBlue,
                backgroundColor: AppTheme.veryLightSky,
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                cloudPct == null
                    ? 'Not available'
                    : '${cloudPct.round()}%',
                key: const Key('cloud_coverage_value'),
                style: TextStyle(
                  fontSize: cloudPct == null ? 22 : 36,
                  fontWeight: FontWeight.w800,
                  color: cloudPct == null
                      ? AppTheme.sageGrey
                      : AppTheme.primaryDarkBlue,
                  height: 1.0,
                ),
              ),
              if (cloudPct != null) ...[
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.lightSkyBlue),
                    ),
                    child: Text(
                      _skyLabel(cloudPct),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: skyColor,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          // Simple visual cloud coverage indicator bar
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              key: const Key('cloud_coverage_bar'),
              value: clamped,
              minHeight: 10,
              backgroundColor: AppTheme.veryLightSky,
              valueColor: AlwaysStoppedAnimation<Color>(
                cloudPct == null ? AppTheme.sageGrey : AppTheme.secondaryBlue,
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '0% Clear sun',
                style: TextStyle(fontSize: 10.5, color: AppTheme.textSecond),
              ),
              Text(
                '100% Full clouds',
                style: TextStyle(fontSize: 10.5, color: AppTheme.textSecond),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.veryLightSky,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.divider),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.lightbulb_outline_rounded,
                  size: 16,
                  color: AppTheme.primaryDarkBlue,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'More clouds can mean less sunlight reaches your solar panel.',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (weather.error != null) ...[
            const SizedBox(height: 8),
            Text(
              weather.isShowingCachedData
                  ? 'Showing saved weather data (connection issue).'
                  : 'Weather update unavailable right now. Live hardware readings are unaffected.',
              style: const TextStyle(
                fontSize: 11.5,
                color: AppTheme.secondaryBlue,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 13,
                    color: AppTheme.textSecond,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    'Updated: ${_formatUpdated(weather.lastUpdated)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.textSecond,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('open_weather_screen_button'),
                    onPressed: onOpenWeather ??
                        () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const WeatherMonitoringScreen(),
                            ),
                          );
                        },
                    icon: const Icon(Icons.wb_sunny_outlined, size: 16),
                    label: const Text('Weather Details'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primaryDarkBlue,
                      side: const BorderSide(color: AppTheme.lightSkyBlue),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                  ),
                  if (onOpenAirQuality != null)
                    OutlinedButton.icon(
                      key: const Key('open_air_quality_button'),
                      onPressed: onOpenAirQuality,
                      icon: const Icon(Icons.air_rounded, size: 16),
                      label: const Text('Air Quality'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryDarkBlue,
                        side: const BorderSide(color: AppTheme.lightSkyBlue),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}
