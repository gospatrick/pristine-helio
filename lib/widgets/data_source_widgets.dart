import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/data_source_mode.dart';
import '../providers/esp32_provider.dart';

/// Persistent, tappable header chip that always states the data source.
class DataSourceChip extends StatelessWidget {
  final DataSourceMode mode;
  final VoidCallback? onTap;
  final bool onDarkSurface;

  const DataSourceChip({
    super.key,
    required this.mode,
    this.onTap,
    this.onDarkSurface = false,
  });

  @override
  Widget build(BuildContext context) {
    final demo = mode.isDemo;
    final color = onDarkSurface
        ? (demo ? AppTheme.sunriseYellow : AppTheme.lightSkyBlue)
        : (demo ? AppTheme.accentAmber : AppTheme.primaryDarkBlue);
    return Semantics(
      button: onTap != null,
      label: demo
          ? 'Data source: demo data. Tap to change.'
          : 'Data source: real hardware. Tap to change.',
      child: InkWell(
        key: const Key('data_source_chip'),
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: onDarkSurface
                ? color.withValues(alpha: 0.16)
                : color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: onDarkSurface
                  ? color.withValues(alpha: 0.55)
                  : color.withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                demo ? Icons.science_outlined : Icons.sensors_rounded,
                size: 13,
                color: color,
              ),
              const SizedBox(width: 4),
              Text(
                demo ? 'DEMO DATA' : 'HARDWARE',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-width banner shown on dashboard screens while Demo Mode is active.
class DemoDataBanner extends StatelessWidget {
  const DemoDataBanner({super.key});

  @override
  Widget build(BuildContext context) {
    const color = AppTheme.accentAmber;
    return Container(
      key: const Key('demo_data_banner'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          const Icon(Icons.science_outlined, size: 18, color: color),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'DEMO DATA — these readings are simulated. They are not from '
              'your ESP32 and are never sent to Firebase.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
                height: 1.35,
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const Key('demo_banner_exit_button'),
            onPressed: () => context
                .read<Esp32Provider>()
                .setDataSourceMode(DataSourceMode.realHardware),
            child: const Text('Use real data'),
          ),
        ],
      ),
    );
  }
}

/// Small "Source: …" tag for chart and card headers.
class DataSourceTag extends StatelessWidget {
  final bool isSimulated;

  const DataSourceTag({super.key, required this.isSimulated});

  @override
  Widget build(BuildContext context) {
    final color = isSimulated ? AppTheme.accentAmber : AppTheme.textSecond;
    return Container(
      key: const Key('data_source_tag'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        isSimulated ? 'Source: DEMO (simulated)' : 'Source: real hardware',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

/// Dialog that lets the user switch data source safely.
Future<void> showDataSourceDialog(BuildContext context) {
  final esp32 = context.read<Esp32Provider>();
  return showDialog<void>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: const Text('Data source'),
      children: [
        for (final mode in DataSourceMode.values)
          SimpleDialogOption(
            key: Key('data_source_option_${mode.name}'),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await esp32.setDataSourceMode(mode);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    esp32.dataSourceMode == mode
                        ? Icons.check_circle_rounded
                        : Icons.circle_outlined,
                    size: 20,
                    color: AppTheme.primaryDarkBlue,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          mode.label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mode.description,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecond,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    ),
  );
}

/// Profile-screen card with a segmented switch between data sources.
class DataSourceSelectorCard extends StatelessWidget {
  const DataSourceSelectorCard({super.key});

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final mode = esp32.dataSourceMode;
    return Container(
      key: const Key('data_source_card'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<DataSourceMode>(
            key: const Key('data_source_segmented'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: DataSourceMode.realHardware,
                label: Text('Real hardware'),
                icon: Icon(Icons.sensors_rounded, size: 18),
              ),
              ButtonSegment(
                value: DataSourceMode.demo,
                label: Text('Demo data'),
                icon: Icon(Icons.science_outlined, size: 18),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => esp32.setDataSourceMode(s.first),
          ),
          const SizedBox(height: 10),
          Text(
            mode.description,
            key: const Key('data_source_description'),
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.textSecond,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

/// Explicit provenance pill badge separating the 3 PRISTINE data sources:
///   - `LIVE HARDWARE DATA` (ESP32 -> Firebase)
///   - `WEATHER DATA` (Open-Meteo Weather API)
///   - `MODEL-BASED AIR QUALITY DATA` (Open-Meteo Air Quality API)
///   - `MODEL ESTIMATE` (Derived baseline/diagnosis calculation)
///   - `HARDWARE UNAVAILABLE` / `DEMO DATA`
class SourceOriginBadge extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final Color? backgroundColor;

  const SourceOriginBadge({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    this.backgroundColor,
  });

  factory SourceOriginBadge.liveHardware({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'LIVE HARDWARE DATA',
        icon: Icons.sensors_rounded,
        color: AppTheme.accentGreen,
      );

  factory SourceOriginBadge.hardwareUnavailable({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'HARDWARE UNAVAILABLE',
        icon: Icons.sensors_off_rounded,
        color: AppTheme.secondaryBlue,
      );

  factory SourceOriginBadge.weather({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'WEATHER DATA',
        icon: Icons.cloud_outlined,
        color: AppTheme.primaryDarkBlue,
        backgroundColor: AppTheme.lightSkyBlue.withValues(alpha: 0.45),
      );

  factory SourceOriginBadge.airQuality({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'MODEL-BASED AIR QUALITY DATA',
        icon: Icons.air_rounded,
        color: AppTheme.secondaryBlue,
        backgroundColor: AppTheme.bgSubtle,
      );

  factory SourceOriginBadge.modelEstimate({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'MODEL ESTIMATE',
        icon: Icons.auto_graph_rounded,
        color: AppTheme.secondaryBlue,
        backgroundColor: AppTheme.veryLightSky,
      );

  factory SourceOriginBadge.demo({Key? key}) => SourceOriginBadge(
        key: key,
        label: 'DEMO DATA',
        icon: Icons.science_outlined,
        color: AppTheme.primaryDarkBlue,
        backgroundColor: AppTheme.sunriseYellow.withValues(alpha: 0.32),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: backgroundColor ?? color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.55,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
