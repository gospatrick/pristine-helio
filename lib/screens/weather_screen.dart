import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/chart_axis_helper.dart';
import '../core/theme.dart';
import '../models/weather_data.dart';
import '../providers/settings_provider.dart';
import '../providers/weather_provider.dart';
import '../widgets/data_source_widgets.dart';

/// Dedicated Open-Meteo Weather Monitoring screen for Hosur, Tamil Nadu.
///
/// Displays strictly regional weather-model data — never mixed with physical
/// ESP32 sensor readings.
class WeatherMonitoringScreen extends StatelessWidget {
  const WeatherMonitoringScreen({super.key});

  String _formatTime(DateTime? dt) {
    if (dt == null) return 'Unavailable';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatUpdated(DateTime? dt) {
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

  String _formatTemp(double? c, bool metric) {
    if (c == null) return '--';
    if (metric) return '${c.toStringAsFixed(1)} °C';
    return '${(c * 9 / 5 + 32).toStringAsFixed(1)} °F';
  }

  @override
  Widget build(BuildContext context) {
    final weatherProv = context.watch<WeatherProvider>();
    final settings = context.watch<SettingsProvider>();
    final snap = weatherProv.snapshot;
    final metric = settings.useMetricUnits;

    return Scaffold(
      key: const Key('weather_monitoring_screen'),
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        title: const Text('Hosur Weather Forecast'),
        actions: [
          IconButton(
            key: const Key('weather_refresh_button'),
            tooltip: 'Refresh weather data',
            onPressed:
                weatherProv.isRefreshing ? null : () => weatherProv.refresh(),
            icon: weatherProv.isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppTheme.sunriseYellow,
                    ),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppTheme.primaryDarkBlue,
        onRefresh: () => weatherProv.refresh(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SourceOriginBadge.weather(),
                      if (weatherProv.isShowingCachedData)
                        const SourceOriginBadge(
                          label: 'CACHED RESPONSE',
                          icon: Icons.history_rounded,
                          color: AppTheme.secondaryBlue,
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (weatherProv.error != null) ...[
                    _NoticeBanner(
                      message: weatherProv.isShowingCachedData
                          ? '${weatherProv.error!} Showing last cached weather snapshot.'
                          : weatherProv.error!,
                      onRetry: () => weatherProv.refresh(),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (weatherProv.isLoading && snap == null)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 64),
                        child: CircularProgressIndicator(),
                      ),
                    )
                  else if (snap == null)
                    _EmptyStateCard(
                      title: 'Weather data unavailable',
                      message:
                          'Unable to load Open-Meteo weather data for Hosur, Tamil Nadu. Hardware ESP32 monitoring remains unaffected.',
                      onRetry: () => weatherProv.refresh(),
                    )
                  else ...[
                    _WeatherHeroCard(
                      snapshot: snap,
                      metric: metric,
                      formatTemp: (c) => _formatTemp(c, metric),
                      formatTime: _formatTime,
                      updatedLabel: _formatUpdated(weatherProv.lastUpdated),
                    ),
                    const SizedBox(height: 16),
                    _MetricsGrid(
                      items: [
                        _WeatherMetricTile(
                          icon: Icons.water_drop_outlined,
                          label: 'RELATIVE HUMIDITY',
                          value: snap.relativeHumidityPct != null
                              ? '${snap.relativeHumidityPct!.toStringAsFixed(0)} %'
                              : 'Unavailable',
                        ),
                        _WeatherMetricTile(
                          icon: Icons.wb_sunny_outlined,
                          label: 'SOLAR RADIATION',
                          value: snap.shortwaveRadiationWm2 != null
                              ? '${snap.shortwaveRadiationWm2!.toStringAsFixed(0)} W/m²'
                              : 'Unavailable',
                          highlight: true,
                        ),
                        _WeatherMetricTile(
                          icon: Icons.wb_iridescent_outlined,
                          label: 'UV INDEX',
                          value: snap.uvIndex != null
                              ? snap.uvIndex!.toStringAsFixed(1)
                              : 'Unavailable',
                          subtitle: snap.uvIndexMax != null
                              ? 'Max ${snap.uvIndexMax!.toStringAsFixed(1)}'
                              : null,
                        ),
                        _WeatherMetricTile(
                          icon: Icons.air_rounded,
                          label: 'WIND SPEED',
                          value: snap.windSpeedKmh != null
                              ? '${snap.windSpeedKmh!.toStringAsFixed(1)} km/h'
                              : 'Unavailable',
                          subtitle: snap.windDirectionLabel,
                        ),
                        _WeatherMetricTile(
                          icon: Icons.cloud_outlined,
                          label: 'CLOUD COVER',
                          value: snap.cloudCoverPct != null
                              ? '${snap.cloudCoverPct!.toStringAsFixed(0)} %'
                              : 'Unavailable',
                        ),
                        _WeatherMetricTile(
                          icon: Icons.grain_rounded,
                          label: 'PRECIPITATION',
                          value: snap.precipitationMm != null
                              ? '${snap.precipitationMm!.toStringAsFixed(2)} mm'
                              : 'Unavailable',
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    _HourlyChartCard(
                      title: 'Hourly Temperature & Humidity (Next 24h)',
                      subtitle: metric
                          ? 'Temperature (°C) vs Relative Humidity (%)'
                          : 'Temperature (°F) vs Relative Humidity (%)',
                      points: snap.upcomingHours(count: 24),
                      primaryLabel: metric ? 'Temp (°C)' : 'Temp (°F)',
                      secondaryLabel: 'Humidity (%)',
                      primaryValue: (p) => p.temperatureC == null
                          ? null
                          : (metric
                              ? p.temperatureC!
                              : p.temperatureC! * 9 / 5 + 32),
                      secondaryValue: (p) => p.humidityPct,
                      primaryColor: AppTheme.primaryDarkBlue,
                      secondaryColor: AppTheme.daylightBlue,
                    ),
                    const SizedBox(height: 16),
                    _HourlyChartCard(
                      title: 'Hourly Solar Radiation & Cloud Cover (Next 24h)',
                      subtitle: 'Shortwave radiation (W/m²) · Cloud cover (%)',
                      points: snap.upcomingHours(count: 24),
                      primaryLabel: 'Radiation (W/m²)',
                      secondaryLabel: 'Clouds (%)',
                      primaryValue: (p) => p.shortwaveRadiationWm2,
                      secondaryValue: (p) => p.cloudCoverPct,
                      primaryColor: AppTheme.sunriseYellow,
                      secondaryColor: AppTheme.secondaryBlue,
                      scaleSecondaryToPrimary: true,
                    ),
                    const SizedBox(height: 16),
                    _HourlyChartCard(
                      title: 'Hourly Wind & Rainfall Probability (Next 24h)',
                      subtitle: 'Wind speed (km/h) · Rain probability (%)',
                      points: snap.upcomingHours(count: 24),
                      primaryLabel: 'Wind (km/h)',
                      secondaryLabel: 'Rain Prob (%)',
                      primaryValue: (p) => p.windSpeedKmh,
                      secondaryValue: (p) => p.precipitationProbabilityPct,
                      primaryColor: AppTheme.primaryDarkBlue,
                      secondaryColor: const Color(0xFF2B6F8A),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const _AttributionFooter(
                    text:
                        'Data by Open-Meteo.com · Regional weather-model forecast for Hosur, Tamil Nadu (12.735°N, 77.829°E). Not a physical reading from your solar panel.',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WeatherHeroCard extends StatelessWidget {
  final WeatherSnapshot snapshot;
  final bool metric;
  final String Function(double?) formatTemp;
  final String Function(DateTime?) formatTime;
  final String updatedLabel;

  const _WeatherHeroCard({
    required this.snapshot,
    required this.metric,
    required this.formatTemp,
    required this.formatTime,
    required this.updatedLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: AppTheme.primaryGradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryDarkBlue.withValues(alpha: 0.14),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                    Icons.location_on_outlined,
                    size: 16,
                    color: AppTheme.sunriseYellow,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    snapshot.locationName,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.pureWhite,
                    ),
                  ),
                ],
              ),
              Text(
                'Updated $updatedLabel',
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.lightSkyBlue.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.sunriseYellow.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  snapshot.conditionIcon,
                  size: 38,
                  color: AppTheme.sunriseYellow,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatTemp(snapshot.temperatureC),
                      style: const TextStyle(
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.pureWhite,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      snapshot.conditionLabel,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.lightSkyBlue,
                      ),
                    ),
                    if (snapshot.apparentTemperatureC != null)
                      Text(
                        'Feels like ${formatTemp(snapshot.apparentTemperatureC)}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.lightSkyBlue.withValues(alpha: 0.85),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _HeroChip(
                icon: Icons.thermostat_rounded,
                text:
                    'High ${formatTemp(snapshot.tempMaxC)} · Low ${formatTemp(snapshot.tempMinC)}',
              ),
              _HeroChip(
                icon: Icons.wb_twilight_rounded,
                text: 'Sunrise ${formatTime(snapshot.sunrise)}',
              ),
              _HeroChip(
                icon: Icons.nights_stay_outlined,
                text: 'Sunset ${formatTime(snapshot.sunset)}',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  final IconData icon;
  final String text;

  const _HeroChip({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.pureWhite.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.lightSkyBlue.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.sunriseYellow),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.pureWhite,
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricsGrid extends StatelessWidget {
  final List<_WeatherMetricTile> items;

  const _MetricsGrid({required this.items});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 780
            ? 3
            : (constraints.maxWidth >= 460 ? 2 : 1);
        final spacing = 12.0;
        final itemWidth =
            (constraints.maxWidth - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: items
              .map((item) => SizedBox(width: itemWidth, child: item))
              .toList(growable: false),
        );
      },
    );
  }
}

class _WeatherMetricTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String? subtitle;
  final bool highlight;

  const _WeatherMetricTile({
    required this.icon,
    required this.label,
    required this.value,
    this.subtitle,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(
        color: highlight ? AppTheme.bgSubtle : AppTheme.bgCard,
        borderColor: highlight ? AppTheme.daylightBlue : AppTheme.divider,
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: highlight
                  ? AppTheme.sunriseYellow.withValues(alpha: 0.25)
                  : AppTheme.veryLightSky,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 20, color: AppTheme.primaryDarkBlue),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.7,
                    color: AppTheme.textSecond,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.textSecond,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HourlyChartCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<HourlyWeatherPoint> points;
  final String primaryLabel;
  final String secondaryLabel;
  final double? Function(HourlyWeatherPoint) primaryValue;
  final double? Function(HourlyWeatherPoint) secondaryValue;
  final Color primaryColor;
  final Color secondaryColor;
  final bool scaleSecondaryToPrimary;

  const _HourlyChartCard({
    required this.title,
    required this.subtitle,
    required this.points,
    required this.primaryLabel,
    required this.secondaryLabel,
    required this.primaryValue,
    required this.secondaryValue,
    required this.primaryColor,
    required this.secondaryColor,
    this.scaleSecondaryToPrimary = false,
  });

  @override
  Widget build(BuildContext context) {
    final pSpots = <FlSpot>[];
    final sSpots = <FlSpot>[];
    final rawValues = <double>[];

    double maxPrimary = 100.0;
    if (scaleSecondaryToPrimary) {
      final pVals = points.map(primaryValue).whereType<double>().toList();
      if (pVals.isNotEmpty) {
        maxPrimary = math.max(100.0, pVals.reduce(math.max));
      }
    }

    for (var i = 0; i < points.length; i++) {
      final pv = primaryValue(points[i]);
      final sv = secondaryValue(points[i]);
      if (pv != null) {
        pSpots.add(FlSpot(i.toDouble(), pv));
        rawValues.add(pv);
      }
      if (sv != null) {
        final mapped =
            scaleSecondaryToPrimary ? (sv / 100.0) * maxPrimary : sv;
        sSpots.add(FlSpot(i.toDouble(), mapped));
        rawValues.add(mapped);
      }
    }

    final axis = NiceAxisRange.compute(rawValues, clampZero: true, targetTicks: 4);

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              _LegendDot(color: primaryColor, label: primaryLabel),
              _LegendDot(color: secondaryColor, label: secondaryLabel),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 200,
            child: (pSpots.isEmpty && sSpots.isEmpty)
                ? const Center(
                    child: Text(
                      'No hourly forecast points available.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  )
                : LineChart(
                    LineChartData(
                      minX: 0,
                      maxX: math.max(1, points.length - 1).toDouble(),
                      minY: axis.minY,
                      maxY: axis.maxY,
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        horizontalInterval: axis.interval,
                        getDrawingHorizontalLine: (_) => const FlLine(
                          color: AppTheme.divider,
                          strokeWidth: 1,
                        ),
                      ),
                      borderData: FlBorderData(
                        show: true,
                        border: const Border(
                          left: BorderSide(color: AppTheme.divider),
                          bottom: BorderSide(color: AppTheme.divider),
                        ),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        rightTitles: const AxisTitles(
                          sideTitles: SideTitles(showTitles: false),
                        ),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 44,
                            interval: axis.interval,
                            getTitlesWidget: (v, meta) {
                              if (NiceAxisRange.shouldSkipEdge(v, meta)) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Text(
                                  NiceAxisRange.formatLabel(v),
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    color: AppTheme.textSecond,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 26,
                            interval: 6,
                            getTitlesWidget: (v, _) {
                              final idx = v.round();
                              if (idx < 0 || idx >= points.length) {
                                return const SizedBox.shrink();
                              }
                              final hh = points[idx]
                                  .time
                                  .hour
                                  .toString()
                                  .padLeft(2, '0');
                              return Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  '$hh:00',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textSecond,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      lineBarsData: [
                        if (pSpots.isNotEmpty)
                          LineChartBarData(
                            spots: pSpots,
                            isCurved: true,
                            curveSmoothness: 0.25,
                            color: primaryColor,
                            barWidth: 2.5,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(
                              show: true,
                              color: primaryColor.withValues(alpha: 0.10),
                            ),
                          ),
                        if (sSpots.isNotEmpty)
                          LineChartBarData(
                            spots: sSpots,
                            isCurved: true,
                            curveSmoothness: 0.25,
                            color: secondaryColor,
                            barWidth: 2.0,
                            dashArray: const [6, 4],
                            dotData: const FlDotData(show: false),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecond,
          ),
        ),
      ],
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _NoticeBanner({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.bgSubtle,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.secondaryBlue.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 18,
            color: AppTheme.secondaryBlue,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textPrimary,
                height: 1.35,
              ),
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ),
    );
  }
}

class _EmptyStateCard extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const _EmptyStateCard({
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 38,
            color: AppTheme.sageGrey,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppTheme.textSecond,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _AttributionFooter extends StatelessWidget {
  final String text;

  const _AttributionFooter({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.pureWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.divider),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.public_rounded,
            size: 16,
            color: AppTheme.secondaryBlue,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 11,
                color: AppTheme.textSecond,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
