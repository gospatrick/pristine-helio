import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../core/units.dart';
import 'label_value_row.dart';

/// EnvironmentOverviewCard — displays live ambient temperature, relative humidity,
/// and panel surface temperature when connected, or Unavailable when offline.
class EnvironmentOverviewCard extends StatelessWidget {
  final double? ambientTempC;
  final double? humidityPct;
  final double? panelTempC;
  final bool useMetricUnits;
  final bool isConnected;

  const EnvironmentOverviewCard({
    super.key,
    required this.ambientTempC,
    required this.humidityPct,
    this.panelTempC,
    this.useMetricUnits = true,
    this.isConnected = false,
  });

  static String _tempCaption(double c) {
    if (c < 25) return 'Optimal';
    if (c < 35) return 'Warm';
    return 'High';
  }

  static Color _tempColor(double c) {
    if (c < 25) return AppTheme.accentGreen;
    if (c < 35) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  static String _humidCaption(double h) {
    if (h < 60) return 'Comfortable';
    if (h < 80) return 'Moderate';
    return 'High';
  }

  static Color _humidColor(double h) {
    if (h < 60) return AppTheme.accentGreen;
    if (h < 80) return AppTheme.accentAmber;
    return AppTheme.accentRed;
  }

  @override
  Widget build(BuildContext context) {
    final tempC = ambientTempC;
    final humid = humidityPct;
    final pTempC = panelTempC;
    final temp = tempC == null
        ? null
        : formatTemperature(tempC, metric: useMetricUnits);
    final panelTemp = pTempC == null
        ? null
        : formatTemperature(pTempC, metric: useMetricUnits);
    final unavailableLabel = isConnected ? 'Unavailable' : 'Not connected';

    return Container(
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _EnvTile(
                  icon: Icons.thermostat_rounded,
                  color: tempC == null ? AppTheme.disabled : AppTheme.accentOrange,
                  label: 'AMBIENT TEMP',
                  value: temp?.value ?? 'Unavailable',
                  unit: temp?.unit ?? '',
                  available: tempC != null,
                  caption: tempC == null ? unavailableLabel : _tempCaption(tempC),
                  captionColor:
                      tempC == null ? AppTheme.textSecond : _tempColor(tempC),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _EnvTile(
                  icon: Icons.water_drop_rounded,
                  color: humid == null ? AppTheme.disabled : AppTheme.accentCyan,
                  label: 'HUMIDITY',
                  value: humid == null ? 'Unavailable' : humid.toStringAsFixed(1),
                  unit: humid == null ? '' : '%',
                  available: humid != null,
                  caption: humid == null ? unavailableLabel : _humidCaption(humid),
                  captionColor:
                      humid == null ? AppTheme.textSecond : _humidColor(humid),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(height: 1, color: AppTheme.divider),
          const SizedBox(height: 6),
          LabelValueRow(
            icon: Icons.solar_power_rounded,
            label: 'Panel surface temp',
            value: panelTemp == null
                ? 'Unavailable'
                : '${panelTemp.value} ${panelTemp.unit}',
            valueColor: panelTemp == null ? AppTheme.textSecond : null,
          ),
          LabelValueRow(
            icon: Icons.sensors_rounded,
            label: 'DHT11 sensor feed',
            value: (tempC != null || humid != null) ? 'Active' : unavailableLabel,
            valueColor: (tempC != null || humid != null)
                ? AppTheme.accentGreen
                : AppTheme.textSecond,
          ),
        ],
      ),
    );
  }
}

class _EnvTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String unit;
  final bool available;
  final String caption;
  final Color captionColor;

  const _EnvTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.unit,
    required this.available,
    required this.caption,
    required this.captionColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: available ? color.withValues(alpha: 0.08) : AppTheme.bgDeep,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: available ? color.withValues(alpha: 0.22) : AppTheme.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecond,
                    letterSpacing: 0.9,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: available ? 22 : 15,
                    fontWeight: available ? FontWeight.w800 : FontWeight.w600,
                    color: available ? AppTheme.textPrimary : AppTheme.textSecond,
                  ),
                ),
                if (unit.isNotEmpty)
                  Text(
                    ' $unit',
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecond),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 3),
          Text(
            caption,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: captionColor,
            ),
          ),
        ],
      ),
    );
  }
}
