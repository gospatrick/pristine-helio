import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../core/units.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/cloud_coverage_card.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/label_value_row.dart';
import '../widgets/section_header.dart';
import 'air_quality_screen.dart';
import 'weather_screen.dart';

/// EnvironmentScreen — Cloud Coverage first (from Open-Meteo regional weather),
/// strictly separated from live ESP32 hardware temperature & humidity readings.
///
/// Missing fields always display `"Not available"`.
class EnvironmentScreen extends StatelessWidget {
  const EnvironmentScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final reading = esp32.currentReading;
    final ambientC = reading?.ambientTemperature;
    final humidity = reading?.humidity;
    final panelTempC = reading?.panelTemperature;

    final ambientText = ambientC == null
        ? 'Not available'
        : () {
            final f = formatTemperature(ambientC, metric: settings.useMetricUnits);
            return '${f.value} ${f.unit}';
          }();
    final panelText = panelTempC == null
        ? 'Not available'
        : () {
            final f =
                formatTemperature(panelTempC, metric: settings.useMetricUnits);
            return '${f.value} ${f.unit}';
          }();
    final humidityText =
        humidity == null ? 'Not available' : '${humidity.toStringAsFixed(0)}%';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cloud Coverage',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'See how clouds may affect sunlight reaching your solar panel.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
              ),
              const SizedBox(height: 16),
              CloudCoverageCard(
                onOpenWeather: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const WeatherMonitoringScreen(),
                    ),
                  );
                },
                onOpenAirQuality: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => Scaffold(
                        backgroundColor: AppTheme.bgDeep,
                        appBar: AppBar(title: const Text('Air Quality')),
                        body: const AirQualityScreen(),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 20),
              const SectionHeader(
                title: 'Hardware Sensors (ESP32)',
                icon: Icons.sensors_rounded,
              ),
              const SizedBox(height: 6),
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: SourceOriginBadge(
                  label: 'LIVE HARDWARE DATA (SEPARATE FROM WEATHER)',
                  icon: Icons.sensors_rounded,
                  color: AppTheme.primaryDarkBlue,
                  backgroundColor: AppTheme.veryLightSky,
                ),
              ),
              Container(
                decoration: AppTheme.cardDecoration(),
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    LabelValueRow(
                      icon: Icons.thermostat_rounded,
                      label: 'Air temperature (sensor)',
                      value: ambientText,
                      valueColor: ambientC == null
                          ? AppTheme.sageGrey
                          : AppTheme.textPrimary,
                    ),
                    LabelValueRow(
                      icon: Icons.water_drop_rounded,
                      label: 'Humidity (sensor)',
                      value: humidityText,
                      valueColor: humidity == null
                          ? AppTheme.sageGrey
                          : AppTheme.textPrimary,
                    ),
                    LabelValueRow(
                      icon: Icons.solar_power_rounded,
                      label: 'Panel surface temperature',
                      value: panelText,
                      valueColor: panelTempC == null
                          ? AppTheme.sageGrey
                          : AppTheme.textPrimary,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
