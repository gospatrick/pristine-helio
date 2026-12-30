import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'circular_gauge.dart';
import 'label_value_row.dart';

/// GenerationIndicator — circular solar generation gauge and DC electrical summary.
/// Displays Unavailable when solar power/voltage/current sensors are not connected.
class GenerationIndicator extends StatelessWidget {
  final double? powerKw;
  final double? powerWatts;
  final double? voltageV;
  final double? currentA;
  final double? dailyEnergyKwh;
  final double capacityKwp;

  const GenerationIndicator({
    super.key,
    required this.powerKw,
    this.powerWatts,
    this.voltageV,
    this.currentA,
    required this.dailyEnergyKwh,
    required this.capacityKwp,
  });

  double? get _effectivePowerKw =>
      powerKw ?? (powerWatts != null ? powerWatts! / 1000.0 : null);

  double get fraction {
    final p = _effectivePowerKw;
    if (p == null || capacityKwp <= 0) return 0;
    return (p / capacityKwp).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final p = _effectivePowerKw;
    final pw = powerWatts;
    final hasPower = pw != null || p != null;
    final pct = (p != null && capacityKwp > 0) ? (fraction * 100).round() : null;
    final displayValue = pw != null
        ? ((pw * 10) % 1 == 0 ? pw.toStringAsFixed(1) : pw.toStringAsFixed(2))
        : (p != null ? p.toStringAsFixed(2) : '—');
    final displayUnit = pw != null ? ' W' : ' kW';

    final gauge = CircularGauge(
      size: 152,
      fraction: fraction,
      color: !hasPower ? AppTheme.disabled : AppTheme.primaryDarkBlue,
      strokeWidth: 11,
      semanticsLabel: !hasPower
          ? 'Solar generation unavailable'
          : (pw != null
              ? 'Solar generation $displayValue watts'
              : 'Solar generation ${p!.toStringAsFixed(2)} kilowatts'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.solar_power_rounded,
            size: 20,
            color: !hasPower ? AppTheme.disabled : AppTheme.primaryDarkBlue,
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                displayValue,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  color: !hasPower ? AppTheme.textSecond : AppTheme.textPrimary,
                  height: 1.0,
                ),
              ),
              if (hasPower)
                Text(
                  displayUnit,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textSecond,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: p == null ? AppTheme.bgDeep : AppTheme.accentSolarLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Text(
              pct == null ? 'Unavailable' : '$pct%',
              style: TextStyle(
                fontSize: pct == null ? 11 : 12,
                fontWeight: FontWeight.w700,
                color: pct == null ? AppTheme.textSecond : AppTheme.primaryDarkBlue,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            p == null ? 'not connected' : 'of rated kWp',
            style: const TextStyle(
              fontSize: 10,
              color: AppTheme.textSecond,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'SOLAR GENERATION',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: AppTheme.primaryDarkBlue,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 8),
        LabelValueRow(
          label: 'Panel voltage',
          value: voltageV == null
              ? 'Unavailable'
              : '${voltageV!.toStringAsFixed(1)} V',
          valueColor: voltageV == null ? AppTheme.textSecond : null,
        ),
        LabelValueRow(
          label: 'Panel current',
          value: currentA == null
              ? 'Unavailable'
              : '${currentA!.toStringAsFixed(2)} A',
          valueColor: currentA == null ? AppTheme.textSecond : null,
        ),
        LabelValueRow(
          label: 'Daily energy',
          value: dailyEnergyKwh == null
              ? 'Unavailable'
              : '${dailyEnergyKwh!.toStringAsFixed(2)} kWh',
          valueColor: dailyEnergyKwh == null ? AppTheme.textSecond : null,
        ),
        LabelValueRow(
          label: 'Array rating',
          value: capacityKwp > 0
              ? '${capacityKwp.toStringAsFixed(1)} kWp'
              : 'Not configured',
          valueColor: capacityKwp > 0 ? null : AppTheme.textSecond,
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.maxWidth.isFinite || constraints.maxWidth <= 0) {
            return const SizedBox.shrink();
          }
          if (constraints.maxWidth < 330) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [gauge, const SizedBox(height: 16), details],
            );
          }
          return Row(
            children: [gauge, const SizedBox(width: 18), Expanded(child: details)],
          );
        },
      ),
    );
  }
}
