import 'package:flutter/material.dart';
import '../core/theme.dart';
import 'circular_gauge.dart';
import 'label_value_row.dart';
import 'status_chip.dart';

/// BatteryStatusCard — circular battery state-of-charge indicator.
///
/// Shows battery charge (not solar generation) inside the ring, with battery
/// voltage beneath it and the charging status alongside.
class BatteryStatusCard extends StatelessWidget {
  final double? chargePct; // 0–100
  final double? voltage;
  final String status; // Charging | Discharging | Standby | Unavailable
  final double? currentA;
  final String? bankDescription;

  const BatteryStatusCard({
    super.key,
    required this.chargePct,
    required this.voltage,
    required this.status,
    this.currentA,
    this.bankDescription,
  });

  Color get _color {
    final pct = chargePct;
    if (pct == null) return AppTheme.iconInactive;
    if (pct > 60) return AppTheme.accentGreen;
    if (pct > 30) return AppTheme.accentSolar;
    return AppTheme.accentRed;
  }

  IconData get _icon {
    final pct = chargePct;
    if (pct == null) return Icons.battery_unknown_rounded;
    if (status.toLowerCase() == 'charging') return Icons.battery_charging_full_rounded;
    if (pct >= 95) return Icons.battery_full_rounded;
    if (pct > 60) return Icons.battery_5_bar_rounded;
    if (pct > 30) return Icons.battery_3_bar_rounded;
    return Icons.battery_1_bar_rounded;
  }

  String? get _currentText {
    final a = currentA;
    if (a == null) return null;
    switch (status.toLowerCase()) {
      case 'charging':
        return '+${a.abs().toStringAsFixed(1)} A in';
      case 'discharging':
        return '${a.abs().toStringAsFixed(1)} A out';
      default:
        return '0.0 A';
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _color;
    final pct = chargePct;
    final v = voltage;
    final pctText = pct == null ? '—' : '${pct.clamp(0, 100).toStringAsFixed(0)}%';
    final voltageText = v == null ? 'Unavailable' : '${v.toStringAsFixed(1)} V';
    final currentText = _currentText;

    final gauge = CircularGauge(
      size: 148,
      fraction: pct == null ? 0 : pct / 100,
      color: color,
      strokeWidth: 11,
      semanticsLabel: pct == null
          ? 'Battery status unavailable'
          : 'Battery charge $pctText, ${v?.toStringAsFixed(1) ?? "unknown"} volts, $status',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(_icon, size: 20, color: color),
          const SizedBox(height: 2),
          Text(
            pctText,
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w900,
              color: pct == null ? AppTheme.textSecond : color,
              height: 1.0,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            voltageText,
            style: TextStyle(
              fontSize: v == null ? 11 : 13,
              fontWeight: FontWeight.w700,
              color: v == null ? AppTheme.textSecond : AppTheme.textPrimary,
            ),
          ),
          const Text(
            'battery voltage',
            style: TextStyle(fontSize: 9, color: AppTheme.textSecond, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          'BATTERY CHARGE',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: AppTheme.forestGreen,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 10),
        StatusChip.fromString(status),
        const SizedBox(height: 8),
        if (bankDescription != null)
          LabelValueRow(label: 'Bank', value: bankDescription!),
        LabelValueRow(
          label: 'Voltage',
          value: voltageText,
          valueColor: v == null ? AppTheme.textSecond : null,
        ),
        LabelValueRow(
          label: 'Current',
          value: currentText ?? 'Unavailable',
          valueColor: currentText == null ? AppTheme.textSecond : null,
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.bgCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.2)),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.05),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (!constraints.maxWidth.isFinite || constraints.maxWidth <= 0) {
                return const SizedBox.shrink();
              }
              if (constraints.maxWidth < 330) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [gauge, const SizedBox(height: 18), details],
                );
              }
              return Row(
                children: [gauge, const SizedBox(width: 20), Expanded(child: details)],
              );
            },
          ),
          const SizedBox(height: 12),
          const Text(
            'Battery state of charge — measured separately from solar generation.',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecond),
          ),
        ],
      ),
    );
  }
}
