import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/dashboard_options.dart';
import '../providers/dashboard_config_provider.dart';
import '../widgets/section_header.dart';

/// DashboardCustomizationScreen — allows toggling, reordering and resetting
/// dashboard widgets and selecting which live readings appear.
class DashboardCustomizationScreen extends StatelessWidget {
  const DashboardCustomizationScreen({super.key});

  Future<void> _restoreDefaults(
    BuildContext context,
    DashboardConfigProvider config,
  ) async {
    await config.restoreDefaults();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Default dashboard layout restored')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<DashboardConfigProvider>();

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        title: const Text('Customize Dashboard'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppTheme.sunriseYellow),
            onPressed: () => _restoreDefaults(context, config),
            child: const Text('Reset'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SectionHeader(
            title: 'Dashboard Widgets',
            subtitle: 'Toggle visibility or drag to reorder',
            icon: Icons.widgets_rounded,
          ),
          Container(
            decoration: AppTheme.cardDecoration(),
            clipBehavior: Clip.antiAlias,
            child: ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              proxyDecorator: (child, index, animation) => Material(
                color: AppTheme.bgCard,
                elevation: 6,
                borderRadius: BorderRadius.circular(14),
                child: child,
              ),
              itemCount: config.order.length,
              onReorder: config.reorder,
              itemBuilder: (context, index) {
                final widgetType = config.order[index];
                final enabled = config.isWidgetEnabled(widgetType);
                return Column(
                  key: ValueKey(widgetType.name),
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: Icon(
                                Icons.drag_handle_rounded,
                                color: AppTheme.textSecond,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.all(7),
                            decoration: BoxDecoration(
                              color: AppTheme.lightSkyBlue.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              widgetType.icon,
                              size: 16,
                              color: AppTheme.primaryDarkBlue,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widgetType.label,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                Text(
                                  widgetType.description,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.textSecond,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: enabled,
                            onChanged: (v) =>
                                config.setWidgetEnabled(widgetType, v),
                            activeThumbColor: Colors.white,
                            trackColor: WidgetStateProperty.resolveWith((states) {
                              if (states.contains(WidgetState.selected)) {
                                return AppTheme.primaryDarkBlue;
                              }
                              return AppTheme.divider;
                            }),
                          ),
                        ],
                      ),
                    ),
                    if (index < config.order.length - 1)
                      const Divider(height: 1, color: AppTheme.divider),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 22),
          const SectionHeader(
            title: 'Additional Readings Metrics',
            subtitle: 'Temperature, Humidity, V, I & Power appear in combined cards',
            icon: Icons.electric_bolt_rounded,
          ),
          Container(
            decoration: AppTheme.cardDecoration(),
            child: Column(
              children: [
                for (var i = 0; i < 2; i++) ...[
                  () {
                    const supplementary = [
                      LiveMetric.dailyEnergy,
                      LiveMetric.panelTemp,
                    ];
                    final m = supplementary[i];
                    return _MetricToggleTile(
                      metric: m,
                      enabled: config.isMetricEnabled(m),
                      onChanged: (v) => config.setMetricEnabled(m, v),
                    );
                  }(),
                  if (i == 0) const Divider(height: 1, color: AppTheme.divider),
                ],
              ],
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _restoreDefaults(context, config),
              icon: const Icon(Icons.restore_rounded, size: 18),
              label: const Text('Restore Default Layout'),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _MetricToggleTile extends StatelessWidget {
  final LiveMetric metric;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  const _MetricToggleTile({
    required this.metric,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              metric.label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Switch(
            value: enabled,
            onChanged: onChanged,
            activeThumbColor: Colors.white,
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return AppTheme.primaryDarkBlue;
              }
              return AppTheme.divider;
            }),
          ),
        ],
      ),
    );
  }
}
