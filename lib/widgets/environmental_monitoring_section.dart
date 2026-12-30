import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/air_quality_provider.dart';
import '../providers/settings_provider.dart';
import '../providers/weather_provider.dart';
import '../screens/weather_screen.dart';
import 'data_source_widgets.dart';

/// Dashboard section summarizing Open-Meteo regional weather & air quality
/// for Hosur, Tamil Nadu — kept strictly separate from ESP32 hardware sensors.
class EnvironmentalMonitoringSection extends StatelessWidget {
  final VoidCallback? onOpenAirQuality;

  const EnvironmentalMonitoringSection({
    super.key,
    this.onOpenAirQuality,
  });

  String _formatUpdated(DateTime? dt) {
    if (dt == null) return 'Not updated';
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    final weatherProv = context.watch<WeatherProvider>();
    final aqProv = context.watch<AirQualityProvider>();
    final settings = context.watch<SettingsProvider>();
    final w = weatherProv.snapshot;
    final aq = aqProv.snapshot;
    final std = aqProv.selectedStandard;
    final aqiVal = aqProv.currentAqi;
    final aqiClass = aqProv.currentClassification;
    final refreshing = weatherProv.isRefreshing || aqProv.isRefreshing;

    String tempText;
    if (w?.temperatureC == null) {
      tempText = 'Unavailable';
    } else if (settings.useMetricUnits) {
      tempText = '${w!.temperatureC!.toStringAsFixed(1)} °C';
    } else {
      tempText = '${(w!.temperatureC! * 9 / 5 + 32).toStringAsFixed(1)} °F';
    }

    final latestDt = _latestTime(weatherProv.lastUpdated, aqProv.lastUpdated);

    return Container(
      key: const Key('environmental_monitoring_section'),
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
                  color: AppTheme.daylightBlue.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.lightSkyBlue),
                ),
                child: const Icon(
                  Icons.wb_sunny_outlined,
                  color: AppTheme.primaryDarkBlue,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ENVIRONMENTAL MONITORING',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: AppTheme.primaryDarkBlue,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Hosur, Tamil Nadu · Open-Meteo regional model',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('env_monitoring_refresh_button'),
                tooltip: 'Refresh weather and air quality',
                onPressed: refreshing
                    ? null
                    : () {
                        weatherProv.refresh();
                        aqProv.refresh();
                      },
                icon: refreshing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(
                        Icons.refresh_rounded,
                        size: 19,
                        color: AppTheme.primaryDarkBlue,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              SourceOriginBadge.weather(),
              SourceOriginBadge.airQuality(),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 700
                  ? 4
                  : (constraints.maxWidth >= 420 ? 2 : 1);
              const spacing = 10.0;
              final tileW =
                  (constraints.maxWidth - spacing * (cols - 1)) / cols;
              final tiles = [
                _EnvTile(
                  icon: w?.conditionIcon ?? Icons.cloud_outlined,
                  label: 'WEATHER / TEMP',
                  value: tempText,
                  sub: w?.conditionLabel ?? (weatherProv.error ?? 'Waiting'),
                ),
                _EnvTile(
                  icon: Icons.water_drop_outlined,
                  label: 'HUMIDITY',
                  value: w?.relativeHumidityPct != null
                      ? '${w!.relativeHumidityPct!.toStringAsFixed(0)} %'
                      : 'Unavailable',
                  sub: w?.windSpeedKmh != null
                      ? 'Wind ${w!.windSpeedKmh!.toStringAsFixed(1)} km/h'
                      : 'Wind unavailable',
                ),
                _EnvTile(
                  icon: Icons.wb_sunny_rounded,
                  label: 'SOLAR RADIATION',
                  value: w?.shortwaveRadiationWm2 != null
                      ? '${w!.shortwaveRadiationWm2!.toStringAsFixed(0)} W/m²'
                      : 'Unavailable',
                  sub: w?.cloudCoverPct != null
                      ? 'Clouds ${w!.cloudCoverPct!.toStringAsFixed(0)}%'
                      : 'Model estimate',
                  accentColor: AppTheme.sunriseYellow,
                ),
                _EnvTile(
                  icon: Icons.air_rounded,
                  label: '${std.shortLabel} AQI · NOT CPCB',
                  value: aqiVal != null ? '${aqiVal.round()}' : 'Unavailable',
                  sub: aq != null
                      ? '${aqiClass.categoryLabel} · PM2.5 ${aq.pm25?.toStringAsFixed(1) ?? '--'} · PM10 ${aq.pm10?.toStringAsFixed(1) ?? '--'}'
                      : (aqProv.error ?? 'Waiting'),
                  badgeColor: aqiClass.color,
                ),
              ];
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: tiles
                    .map((t) => SizedBox(width: tileW, child: t))
                    .toList(growable: false),
              );
            },
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Updated ${_formatUpdated(latestDt)} · Data by Open-Meteo.com',
                style: const TextStyle(
                  fontSize: 11,
                  color: AppTheme.textSecond,
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('open_weather_screen_button'),
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const WeatherMonitoringScreen(),
                        ),
                      );
                    },
                    icon: const Icon(Icons.cloud_outlined, size: 16),
                    label: const Text('Weather Details'),
                  ),
                  FilledButton.icon(
                    key: const Key('open_air_quality_button'),
                    onPressed: onOpenAirQuality,
                    icon: const Icon(Icons.air_rounded, size: 16),
                    label: const Text('Air Quality'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  DateTime? _latestTime(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }
}

class _EnvTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String sub;
  final Color? accentColor;
  final Color? badgeColor;

  const _EnvTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.sub,
    this.accentColor,
    this.badgeColor,
  });

  @override
  Widget build(BuildContext context) {
    final color = badgeColor ?? AppTheme.primaryDarkBlue;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: badgeColor != null
              ? badgeColor!.withValues(alpha: 0.4)
              : AppTheme.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 15,
                color: accentColor == AppTheme.sunriseYellow
                    ? AppTheme.primaryDarkBlue
                    : color,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.6,
                    color: AppTheme.textSecond,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            sub,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 10.5,
              color: AppTheme.textSecond,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
