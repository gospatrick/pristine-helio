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
  final String explanation;
  final Color color;
  final IconData icon;

  const CleaningEvaluationResult({
    required this.status,
    required this.label,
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
    List<SensorReading>? history,
    bool? soilingDetected,
    bool electricalUnitsUnverified = false,
    bool isFreshnessUnverified = false,
  }) {
    if (electricalUnitsUnverified) {
      return const CleaningEvaluationResult(
        status: CleaningStatus.insufficientData,
        label: 'INSUFFICIENT DATA',
        explanation:
            'INA226 electrical unit verification is pending. Unverified electrical readings are not used to calculate cleaning status.',
        color: AppTheme.textSecond,
        icon: Icons.info_outline_rounded,
      );
    }

    if (isFreshnessUnverified || !isEsp32Connected || activeChannels == 0) {
      final hasErr = connectionError != null && connectionError.trim().isNotEmpty;
      return CleaningEvaluationResult(
        status: CleaningStatus.insufficientData,
        label: 'INSUFFICIENT DATA',
        explanation: isFreshnessUnverified
            ? 'Data available — freshness unverified. Waiting for observed live updates and verified channels before evaluating cleaning need.'
            : (hasErr
                ? 'Device node unreachable ($connectionError). Live array electrical and surface channels are required to evaluate cleaning need.'
                : 'Device node offline or awaiting live sensor stream. Connect telemetry hardware to evaluate panel cleanliness.'),
        color: AppTheme.textSecond,
        icon: Icons.sensors_off_rounded,
      );
    }

    if (soilingDetected == true) {
      return const CleaningEvaluationResult(
        status: CleaningStatus.cleaningRequired,
        label: 'CLEANING REQUIRED',
        explanation:
            'Hardware soiling threshold triggered. Inspect array glass and wash panel surface to restore rated output.',
        color: AppTheme.accentRed,
        icon: Icons.cleaning_services_rounded,
      );
    }

    final derivedPowerKw = panelPowerKw ??
        ((panelVoltage != null && panelCurrent != null)
            ? (panelVoltage * panelCurrent) / 1000.0
            : null);

    final hasElectricalPower = derivedPowerKw != null;
    final hasVoltageOnly = panelVoltage != null && panelCurrent == null && panelPowerKw == null;

    if (irradianceWm2 != null) {
      if (irradianceWm2 < 150) {
        if (daysSinceCleaned != null && daysSinceCleaned >= 21) {
          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            explanation:
                '$daysSinceCleaned days elapsed since the last logged wash. Schedule surface cleaning once panels cool.',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }
        return const CleaningEvaluationResult(
          status: CleaningStatus.monitoring,
          label: 'MONITORING',
          explanation:
              'Solar irradiance is below 150 W/m². Continuing telemetry monitoring until sufficient daylight allows performance comparison.',
          color: AppTheme.accentAmber,
          icon: Icons.visibility_rounded,
        );
      }

      if (hasElectricalPower && ratedCapacityKwp > 0) {
        final expectedKw = ratedCapacityKwp * (irradianceWm2 / 1000.0);
        final ratio = expectedKw > 0 ? derivedPowerKw / expectedKw : 1.0;

        if (ratio < 0.65 ||
            (daysSinceCleaned != null && daysSinceCleaned >= 14 && ratio < 0.78)) {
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

          // Never trigger CLEANING REQUIRED on a single unexplained transient dip
          // when recent historical samples show healthy output.
          if (verifiedIrrSamples.isNotEmpty &&
              hasHealthyBaseline &&
              recentLowCount < 2) {
            return CleaningEvaluationResult(
              status: CleaningStatus.monitoring,
              label: 'MONITORING',
              explanation:
                  'Single-sample output dip ($pct% of expected yield under ${irradianceWm2.toStringAsFixed(0)} W/m² light) detected against healthy recent history. Monitoring for repeated confirmation before recommending cleaning.',
              color: AppTheme.accentAmber,
              icon: Icons.visibility_rounded,
            );
          }

          final contextNotes = <String>[];
          if (panelTemperature != null && panelTemperature >= 45) {
            contextNotes.add(
              'module temp ${panelTemperature.toStringAsFixed(1)} °C adds thermal derating',
            );
          } else if (ambientTemperature != null) {
            contextNotes.add(
              'ambient ${ambientTemperature.toStringAsFixed(1)} °C',
            );
          }
          if (humidity != null && humidity >= 75) {
            contextNotes.add(
              'high humidity (${humidity.toStringAsFixed(0)}%) increases dust adhesion risk',
            );
          }
          final extra =
              contextNotes.isEmpty ? '' : ' (${contextNotes.join('; ')})';

          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            explanation:
                'Measured PV output is at $pct% of expected yield under ${irradianceWm2.toStringAsFixed(0)} W/m² light$extra. Estimated soiling loss from output vs irradiance trend (no direct dust sensor).',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }

        if (daysSinceCleaned != null && daysSinceCleaned >= 21) {
          return CleaningEvaluationResult(
            status: CleaningStatus.cleaningRequired,
            label: 'CLEANING REQUIRED',
            explanation:
                'Scheduled maintenance interval reached ($daysSinceCleaned days since last wash). Cleaning is advised.',
            color: AppTheme.accentRed,
            icon: Icons.cleaning_services_rounded,
          );
        }

        return const CleaningEvaluationResult(
          status: CleaningStatus.cleaningNotRequired,
          label: 'CLEANING NOT REQUIRED',
          explanation:
              'Array electrical output aligns with live solar irradiance. Panel surface efficiency appears nominal.',
          color: AppTheme.accentGreen,
          icon: Icons.verified_rounded,
        );
      }

      return const CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        explanation:
            'Irradiance channel active, waiting for matching panel voltage and current readings to quantify surface losses.',
        color: AppTheme.accentAmber,
        icon: Icons.visibility_rounded,
      );
    }

    // No pyranometer/irradiance sensor connected.
    if (hasElectricalPower && ratedCapacityKwp > 0) {
      if (daysSinceCleaned != null && daysSinceCleaned >= 14) {
        return CleaningEvaluationResult(
          status: CleaningStatus.cleaningRequired,
          label: 'CLEANING REQUIRED',
          explanation:
              '$daysSinceCleaned days elapsed since the last logged wash. Routine array cleaning recommended.',
          color: AppTheme.accentRed,
          icon: Icons.cleaning_services_rounded,
        );
      }

      if (derivedPowerKw >= ratedCapacityKwp * 0.60) {
        return const CleaningEvaluationResult(
          status: CleaningStatus.cleaningNotRequired,
          label: 'CLEANING NOT REQUIRED',
          explanation:
              'Measured array power exceeds 60% of rated capacity with no overdue maintenance interval.',
          color: AppTheme.accentGreen,
          icon: Icons.verified_rounded,
        );
      }

      return const CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        explanation:
            'Electrical telemetry is active. Without an irradiance sensor, awaiting peak daytime generation before flagging surface cleaning.',
        color: AppTheme.accentAmber,
        icon: Icons.visibility_rounded,
      );
    }

    if (hasVoltageOnly) {
      return const CleaningEvaluationResult(
        status: CleaningStatus.monitoring,
        label: 'MONITORING',
        explanation:
            'Panel voltage telemetry is active, while current and irradiance sensors are missing for full soiling analysis.',
        color: AppTheme.accentAmber,
        icon: Icons.visibility_rounded,
      );
    }

    return const CleaningEvaluationResult(
      status: CleaningStatus.insufficientData,
      label: 'INSUFFICIENT DATA',
      explanation:
          'Environmental node is connected, but solar electrical (V/I) and irradiance sensors are unavailable to assess panel cleanliness.',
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
            result.explanation,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textPrimary,
              height: 1.45,
            ),
          ),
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
                      backgroundColor: AppTheme.deepBurgundy,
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
                      foregroundColor: AppTheme.deepBurgundy,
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
