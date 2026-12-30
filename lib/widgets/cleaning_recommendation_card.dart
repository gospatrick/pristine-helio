import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../models/sensor_reading.dart';
import 'data_source_widgets.dart';

/// Strict 4-state solar panel cleaning evaluation outcome.
enum CleaningStatus {
  cleaningRequired,
  cleaningNotRequired,
  monitoring,
  insufficientData,
}

/// Deterministic evaluation details derived strictly from real telemetry.
class CleaningEvaluationResult {
  final CleaningStatus status;
  final String label;
  final String simpleHeadline;
  final String explanation;
  final Color color;
  final IconData icon;

  const CleaningEvaluationResult({
    required this.status,
    required this.label,
    required this.simpleHeadline,
    required this.explanation,
    required this.color,
    required this.icon,
  });
}

/// CleaningRecommendationCard — presents genuine solar panel surface/cleaning
/// status (`CLEANING REQUIRED`, `CLEANING NOT REQUIRED`, `MONITORING`, or
/// `INSUFFICIENT DATA`) strictly from live connected hardware telemetry.
class CleaningRecommendationCard extends StatelessWidget {
  final double? panelPowerKw;
  final double ratedCapacityKwp;
  final int? daysSinceCleaned;
  final String? lastCleanedLabel;
  final bool isEsp32Connected;
  final String? connectionError;
  final int activeChannels;
  final VoidCallback? onLogCleaning;
  final VoidCallback? onViewCleaningServices;

  // Extended telemetry channels for Overview diagnostics.
  final double? panelVoltage;
  final double? panelCurrent;
  final double? irradianceWm2;
  final double? ambientTemperature;
  final double? humidity;
  final double? panelTemperature;
  final double? dustLevel;
  final double? cloudCoverPct;
  final double? openMeteoRadiationWm2;
  final List<SensorReading>? history;
  final DateTime? lastEvaluatedAt;
  final bool? soilingDetected;
  final bool electricalUnitsUnverified;
  final bool isFreshnessUnverified;
  final bool isSimulated;

  const CleaningRecommendationCard({
    super.key,
    required this.panelPowerKw,
    required this.ratedCapacityKwp,
    required this.daysSinceCleaned,
    this.lastCleanedLabel,
    this.isEsp32Connected = false,
    this.connectionError,
    this.activeChannels = 0,
    this.onLogCleaning,
    this.onViewCleaningServices,
    this.panelVoltage,
    this.panelCurrent,
    this.irradianceWm2,
    this.ambientTemperature,
    this.humidity,
    this.panelTemperature,
    this.dustLevel,
    this.cloudCoverPct,
    this.openMeteoRadiationWm2,
    this.history,
    this.lastEvaluatedAt,
    this.soilingDetected,
    this.electricalUnitsUnverified = false,
    this.isFreshnessUnverified = false,
    this.isSimulated = false,
  });

  static CleaningEvaluationResult evaluate({
    required double? panelPowerKw,
    required double ratedCapacityKwp,
    required int? daysSinceCleaned,
    required bool isEsp32Connected,
    required int activeChannels,
    String? connectionError,
    double? panelVoltage,
    double? panelCurrent,
    double? irradianceWm2,
    double? ambientTemperature,
    double? humidity,
    double? panelTemperature,
    double? dustLevel,
    double? cloudCoverPct,
    double? openMeteoRadiationWm2,
    List<SensorReading>? history,
    bool? soilingDetected,
    bool electricalUnitsUnverified = false,
    bool isFreshnessUnverified = false,
  }) {
    if (electricalUnitsUnverified) {
      return const CleaningEvaluationResult(
        status: CleaningStatus.insufficientData,
        label: 'INSUFFICIENT DATA',
        simpleHeadline: 'Not enough data to make a recommendation.',
        explanation:
            'Waiting to check the electrical sensor units before deciding if cleaning is needed.',
        color: AppTheme.textSecond,
        icon: Icons.info_outline_rounded,
      );
    }

    if (isFreshnessUnverified || !isEsp32Connected || activeChannels == 0) {
      final hasErr = connectionError != null && connectionError.trim().isNotEmpty;
      return CleaningEvaluationResult(
        status: CleaningStatus.insufficientData,
        label: 'INSUFFICIENT DATA',
        simpleHeadline: 'Not enough data to make a recommendation.',
        explanation: isFreshnessUnverified
            ? 'Waiting for fresh live readings from your solar panel before making a recommendation.'
            : (hasErr
                ? 'Could not reach your device ($connectionError). Live readings are needed first.'
                : 'Waiting for device data. Connect your ESP32 sensor to check if cleaning is needed.'),
        color: AppTheme.textSecond,
        icon: Icons.sensors_off_rounded,
      );
    }

    if (soilingDetected == true || (dustLevel != null && dustLevel >= 75)) {
      return CleaningEvaluationResult(
        status: CleaningStatus.cleaningRequired,
        label: 'CLEANING REQUIRED',
        simpleHeadline: 'Cleaning may be needed.',
        explanation: dustLevel != null && dustLevel >= 75
            ? 'Your physical dust sensor shows a high dust level (${dustLevel.toStringAsFixed(0)}). A gentle wash may help.'
            : 'Your physical dust sensor indicates dust buildup on the panel. Inspect and clean when cool.',
        color: AppTheme.accentRed,
        icon: Icons.cleaning_services_rounded,
      );
    }

    final derivedPowerKw = panelPowerKw ??
        ((panelVoltage != null && panelCurrent != null)
            ? (panelVoltage * panelCurrent) / 1000.0
            : null);

    final hasElectricalPower = derivedPowerKw != null;
    final hasVoltageOnly =
        panelVoltage != null && panelCurrent == null && panelPowerKw == null;

    final cloudyNow = cloudCoverPct != null && cloudCoverPct >= 60;
    final lowExternalSun =
        openMeteoRadiationWm2 != null && openMeteoRadiationWm2 < 200;

    if (irradianceWm2 != null) {
      if (irradianceWm2 < 150) {
        if (cloudyNow) {
          return CleaningEvaluationResult(
            status: CleaningStatus.monitoring,
            label: 'MONITORING',
            simpleHeadline: 'Clouds may be reducing sunlight.',
            explanation:
                'Cloud cover is around ${cloudCoverPct.round()}%, so less sunlight is reaching your panel right now. No cleaning is suggested from low sunlight alone.',
            color: AppTheme.secondaryBlue,
            icon: Icons.cloud_rounded,
          );
        }
        if (daysSinceCleaned != null && daysSinceCleaned >= 21) {
          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            simpleHeadline: 'Cleaning may be needed.',
            explanation:
                'It has been $daysSinceCleaned days since your last recorded cleaning. Check the glass when the panel is cool.',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }
        return const CleaningEvaluationResult(
          status: CleaningStatus.monitoring,
          label: 'MONITORING',
          simpleHeadline: 'Not enough data to make a recommendation.',
          explanation:
              'Sunlight is low right now (below 150 W/m²). Check again during bright daytime hours.',
          color: AppTheme.accentAmber,
          icon: Icons.visibility_rounded,
        );
      }

      if (hasElectricalPower && ratedCapacityKwp > 0) {
        final expectedKw = ratedCapacityKwp * (irradianceWm2 / 1000.0);
        final ratio = expectedKw > 0 ? derivedPowerKw / expectedKw : 1.0;

        if (ratio < 0.65 ||
            (daysSinceCleaned != null && daysSinceCleaned >= 14 && ratio < 0.78)) {
          // Do not recommend cleaning solely because of low power under heavy clouds.
          if (cloudyNow && dustLevel == null) {
            return CleaningEvaluationResult(
              status: CleaningStatus.monitoring,
              label: 'MONITORING',
              simpleHeadline: 'Clouds may be reducing sunlight.',
              explanation:
                  'Output is lower, and cloud cover is about ${cloudCoverPct.round()}%. Wait for clearer skies before deciding to clean.',
              color: AppTheme.secondaryBlue,
              icon: Icons.cloud_rounded,
            );
          }

          final pct = (ratio * 100).clamp(0, 100).toStringAsFixed(0);
          final verifiedIrrSamples = (history ?? const <SensorReading>[])
              .where((r) =>
                  !r.hasUnverifiedElectricalUnits &&
                  r.solarIrradianceWm2 != null &&
                  r.solarIrradianceWm2! >= 150 &&
                  r.effectivePowerKw != null)
              .toList();
          final recentLowCount = verifiedIrrSamples.where((r) {
            final exp = ratedCapacityKwp * (r.solarIrradianceWm2! / 1000.0);
            return exp > 0 && (r.effectivePowerKw! / exp) < 0.78;
          }).length;
          final hasHealthyBaseline = verifiedIrrSamples.any((r) {
            final exp = ratedCapacityKwp * (r.solarIrradianceWm2! / 1000.0);
            return exp > 0 && (r.effectivePowerKw! / exp) >= 0.78;
          });

          if (verifiedIrrSamples.isNotEmpty &&
              hasHealthyBaseline &&
              recentLowCount < 2) {
            return CleaningEvaluationResult(
              status: CleaningStatus.monitoring,
              label: 'MONITORING',
              simpleHeadline: 'Not enough data to make a recommendation.',
              explanation:
                  'Only one low reading ($pct% compared with sunlight) was seen. Watching for more readings before suggesting a wash.',
              color: AppTheme.accentAmber,
              icon: Icons.visibility_rounded,
            );
          }

          final contextNotes = <String>[];
          if (panelTemperature != null && panelTemperature >= 45) {
            contextNotes.add(
              'warm panel (${panelTemperature.toStringAsFixed(0)} °C) can also lower output',
            );
          }
          if (humidity != null && humidity >= 75) {
            contextNotes.add('high humidity (${humidity.toStringAsFixed(0)}%)');
          }
          final extra =
              contextNotes.isEmpty ? '' : ' Also note: ${contextNotes.join(', ')}.';

          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            simpleHeadline: 'Cleaning may be needed.',
            explanation: dustLevel == null
                ? 'Output is around $pct% under good sunlight (${irradianceWm2.toStringAsFixed(0)} W/m²).$extra Dust sensor data is unavailable, so inspect the glass before washing.'
                : 'Output is around $pct% under good sunlight (${irradianceWm2.toStringAsFixed(0)} W/m²).$extra',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }

        if (daysSinceCleaned != null && daysSinceCleaned >= 21) {
          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            simpleHeadline: 'Cleaning may be needed.',
            explanation:
                'It has been $daysSinceCleaned days since the last recorded cleaning. A routine check is advised.',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }

        return const CleaningEvaluationResult(
          status: CleaningStatus.cleaningNotRequired,
          label: 'CLEANING NOT REQUIRED',
          simpleHeadline: 'Panel performance looks normal.',
          explanation:
              'Your panel output matches the available sunlight. No cleaning is needed right now.',
          color: AppTheme.accentGreen,
          icon: Icons.verified_rounded,
        );
      }

      return CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        simpleHeadline: cloudyNow
            ? 'Clouds may be reducing sunlight.'
            : 'Not enough data to make a recommendation.',
        explanation: cloudyNow
            ? 'Cloud cover is around ${cloudCoverPct.round()}%. Waiting for matching voltage and current readings too.'
            : 'Light reading is active, waiting for matching voltage and current readings.',
        color: AppTheme.accentAmber,
        icon: cloudyNow ? Icons.cloud_rounded : Icons.visibility_rounded,
      );
    }

    // No pyranometer/irradiance sensor connected.
    if (hasElectricalPower && ratedCapacityKwp > 0) {
      if (daysSinceCleaned != null && daysSinceCleaned >= 14 && !cloudyNow) {
        return CleaningEvaluationResult(
          status: CleaningStatus.cleaningRequired,
          label: 'CLEANING REQUIRED',
          simpleHeadline: 'Cleaning may be needed.',
          explanation:
              'It has been $daysSinceCleaned days since the last recorded wash. Consider inspecting your solar panel.',
          color: AppTheme.accentRed,
          icon: Icons.cleaning_services_rounded,
        );
      }

      if (derivedPowerKw >= ratedCapacityKwp * 0.60) {
        return const CleaningEvaluationResult(
          status: CleaningStatus.cleaningNotRequired,
          label: 'CLEANING NOT REQUIRED',
          simpleHeadline: 'Panel performance looks normal.',
          explanation:
              'Your panel is generating steady power (over 60% of its rated capacity).',
          color: AppTheme.accentGreen,
          icon: Icons.verified_rounded,
        );
      }

      if (cloudyNow || lowExternalSun) {
        return CleaningEvaluationResult(
          status: CleaningStatus.monitoring,
          label: 'MONITORING',
          simpleHeadline: 'Clouds may be reducing sunlight.',
          explanation: cloudyNow
              ? 'Weather data shows about ${cloudCoverPct.round()}% cloud cover, so lower power may be from clouds rather than dirt.'
              : 'Estimated sunlight outside is low right now, so low power does not mean the panel is dirty.',
          color: AppTheme.secondaryBlue,
          icon: Icons.cloud_rounded,
        );
      }

      return const CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        simpleHeadline: 'Not enough data to make a recommendation.',
        explanation:
            'Power is active, but a sunlight or dust sensor is not connected yet to check if the panel needs cleaning.',
        color: AppTheme.accentAmber,
        icon: Icons.visibility_rounded,
      );
    }

    if (cloudyNow || lowExternalSun) {
      return CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        simpleHeadline: 'Clouds may be reducing sunlight.',
        explanation: cloudyNow
            ? 'Open-Meteo shows about ${cloudCoverPct.round()}% cloud cover right now. More clouds can mean less sunlight.'
            : 'Estimated sunlight is low right now.',
        color: AppTheme.secondaryBlue,
        icon: Icons.cloud_rounded,
      );
    }

    if (hasVoltageOnly) {
      return const CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        simpleHeadline: 'Not enough data to make a recommendation.',
        explanation:
            'Voltage is reporting, but current and sunlight readings are needed before recommending cleaning.',
        color: AppTheme.accentAmber,
        icon: Icons.visibility_rounded,
      );
    }

    return const CleaningEvaluationResult(
      status: CleaningStatus.insufficientData,
      label: 'INSUFFICIENT DATA',
      simpleHeadline: 'Not enough data to make a recommendation.',
      explanation:
          'Weather sensors are connected, but solar power and dust readings are not available yet.',
      color: AppTheme.textSecond,
      icon: Icons.info_outline_rounded,
    );
  }

  static String _formatTimestamp(DateTime? dt) {
    if (dt == null) return 'Awaiting telemetry';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '${local.day} ${months[local.month - 1]} ${local.year} · $hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final result = evaluate(
      panelPowerKw: panelPowerKw,
      ratedCapacityKwp: ratedCapacityKwp,
      daysSinceCleaned: daysSinceCleaned,
      isEsp32Connected: isEsp32Connected,
      activeChannels: activeChannels,
      connectionError: connectionError,
      panelVoltage: panelVoltage,
      panelCurrent: panelCurrent,
      irradianceWm2: irradianceWm2,
      ambientTemperature: ambientTemperature,
      humidity: humidity,
      panelTemperature: panelTemperature,
      dustLevel: dustLevel,
      cloudCoverPct: cloudCoverPct,
      openMeteoRadiationWm2: openMeteoRadiationWm2,
      history: history,
      soilingDetected: soilingDetected,
      electricalUnitsUnverified: electricalUnitsUnverified,
      isFreshnessUnverified: isFreshnessUnverified,
    );

    final hasVoltage = !electricalUnitsUnverified && panelVoltage != null;
    final hasCurrent = !electricalUnitsUnverified && panelCurrent != null;
    final hasPower = !electricalUnitsUnverified &&
        (panelPowerKw != null || (panelVoltage != null && panelCurrent != null));
    final hasIrradiance = irradianceWm2 != null;
    final hasEnvironment = ambientTemperature != null || humidity != null;

    return Container(
      key: const Key('cleaning_status_card'),
      decoration: AppTheme.cardDecoration(
        borderColor: result.status == CleaningStatus.cleaningRequired
            ? AppTheme.accentRed.withValues(alpha: 0.45)
            : AppTheme.divider,
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: result.color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: result.color.withValues(alpha: 0.25),
                  ),
                ),
                child: Icon(result.icon, color: result.color, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'SOLAR PANEL CLEANING STATUS',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: AppTheme.textSecond,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          key: const Key('cleaning_status_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: result.color.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: result.color.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            result.label,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: result.color,
                            ),
                          ),
                        ),
                        DataSourceTag(isSimulated: isSimulated),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            result.simpleHeadline,
            key: const Key('cleaning_simple_headline'),
            style: const TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            result.explanation,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textSecond,
              height: 1.45,
            ),
          ),
          if (dustLevel == null) ...[
            const SizedBox(height: 10),
            Container(
              key: const Key('dust_unavailable_note'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppTheme.veryLightSky,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.divider),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.sensors_off_rounded,
                    size: 14,
                    color: AppTheme.secondaryBlue,
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Dust information is unavailable.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.secondaryBlue,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.bgDeep,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    _AvailabilityItem(
                      label: 'Voltage',
                      available: hasVoltage,
                    ),
                    _AvailabilityItem(
                      label: 'Current',
                      available: hasCurrent,
                    ),
                    _AvailabilityItem(
                      label: 'Power',
                      available: hasPower,
                    ),
                    _AvailabilityItem(
                      label: 'Irradiance',
                      available: hasIrradiance,
                    ),
                    _AvailabilityItem(
                      label: 'Environment',
                      available: hasEnvironment,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: AppTheme.divider),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 6,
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
                        Flexible(
                          child: Text(
                            'Last evaluation: ${_formatTimestamp(lastEvaluatedAt)}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppTheme.textSecond,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (lastCleanedLabel != null)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.history_rounded,
                            size: 13,
                            color: AppTheme.textSecond,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              'Last clean: $lastCleanedLabel',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppTheme.textSecond,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (result.status == CleaningStatus.cleaningRequired) ...[
            const SizedBox(height: 14),
            Container(
              key: const Key('cleaning_services_callout'),
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.accentRed.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppTheme.accentRed.withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Icon(
                    Icons.cleaning_services_rounded,
                    size: 18,
                    color: AppTheme.accentRed,
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Cleaning recommended. Explore verified solar cleaning companies in Services.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (onLogCleaning != null ||
              (result.status == CleaningStatus.cleaningRequired &&
                  onViewCleaningServices != null)) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.end,
              children: [
                if (result.status == CleaningStatus.cleaningRequired &&
                    onViewCleaningServices != null)
                  FilledButton.icon(
                    key: const Key('view_cleaning_services_button'),
                    onPressed: onViewCleaningServices,
                    icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                    label: const Text('View Cleaning Services'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primaryDarkBlue,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                  ),
                if (onLogCleaning != null)
                  OutlinedButton.icon(
                    key: const Key('log_cleaning_button'),
                    onPressed: onLogCleaning,
                    icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                    label: const Text('Record Panel Cleaning'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.primaryDarkBlue,
                      side: const BorderSide(color: AppTheme.divider),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AvailabilityItem extends StatelessWidget {
  final String label;
  final bool available;

  const _AvailabilityItem({
    required this.label,
    required this.available,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          available ? Icons.check_circle_rounded : Icons.remove_circle_outline,
          size: 13,
          color: available ? AppTheme.accentGreen : AppTheme.disabled,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: available ? AppTheme.textPrimary : AppTheme.textSecond,
          ),
        ),
      ],
    );
  }
}
