import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/cleaning_recommendation_card.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/label_value_row.dart';
import '../widgets/section_header.dart';

class MaintenanceScreen extends StatelessWidget {
  const MaintenanceScreen({super.key});

  static const List<String> _checklistItems = [
    'Isolate DC array and inverter before washing panels',
    'Use soft brush or microfiber pad with clean water only',
    'Avoid detergents or abrasive cleaners on glass coating',
    'Clean early morning or evening while modules are cool',
    'Inspect junction boxes, cabling and glass for micro-cracks',
    'Restore system power and verify ESP32 telemetry resumes',
  ];

  static String _formatDateTime(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${months[dt.month - 1]} ${dt.year} · $hh:$mm';
  }

  Future<void> _showLogMaintenanceDialog(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final actionCtrl = TextEditingController(text: 'Panel Cleaning');
    final notesCtrl = TextEditingController();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record Maintenance'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('maintenance_action_field'),
                controller: actionCtrl,
                decoration: const InputDecoration(
                  labelText: 'Maintenance Action',
                  hintText: 'Panel Cleaning',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('maintenance_notes_field'),
                controller: notesCtrl,
                decoration: const InputDecoration(
                  labelText: 'Notes (optional)',
                  hintText: 'Rinsed dust from array',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('save_maintenance_record_button'),
            onPressed: () async {
              await settings.logMaintenance(
                action: actionCtrl.text,
                notes: notesCtrl.text,
              );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Save Record'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final reading = esp32.currentReading;
    final records = settings.maintenanceRecords;
    final latest = settings.latestMaintenanceRecord;
    final daysSince = settings.daysSinceLastCleaning();

    final lastCleanedText = latest == null
        ? null
        : '${_formatDateTime(latest.timestamp)} (${daysSince ?? 0}d ago)';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (esp32.isDemoMode) const DemoDataBanner(),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Maintenance',
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              DataSourceTag(isSimulated: esp32.isDemoMode),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'Sensor fault diagnostics, cleaning guidance & maintenance log',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
          ),
          const SizedBox(height: 20),
          const SectionHeader(
            title: 'Maintenance Recommendation',
            icon: Icons.cleaning_services_rounded,
          ),
          CleaningRecommendationCard(
            panelPowerKw: reading?.effectivePowerKw,
            ratedCapacityKwp: settings.capacityKwp,
            daysSinceCleaned: daysSince,
            lastCleanedLabel: lastCleanedText,
            isEsp32Connected: esp32.isConnected,
            connectionError: esp32.lastError,
            activeChannels: reading?.activeChannelCount ?? 0,
            panelVoltage: reading?.panelVoltage,
            panelCurrent: reading?.panelCurrent,
            irradianceWm2: reading?.solarIrradianceWm2,
            ambientTemperature: reading?.ambientTemperature,
            humidity: reading?.humidity,
            panelTemperature: reading?.panelTemperature,
            history: esp32.history,
            electricalUnitsUnverified:
                reading?.hasUnverifiedElectricalUnits ?? false,
            isFreshnessUnverified: esp32.selectedSession.isFreshnessUnverified,
            isSimulated: esp32.isDemoMode,
            lastEvaluatedAt: esp32.lastUpdated,
            onLogCleaning: () => _showLogMaintenanceDialog(context, settings),
          ),
          const SizedBox(height: 18),
          const SectionHeader(
            title: 'Sensor & Hardware Status',
            icon: Icons.sensors_rounded,
          ),
          Container(
            decoration: AppTheme.cardDecoration(),
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                LabelValueRow(
                  icon: Icons.wifi_rounded,
                  label: 'ESP32 telemetry link',
                  value: esp32.connectionLabel,
                  valueColor: esp32.isConnected
                      ? AppTheme.accentGreen
                      : (esp32.lastError != null
                          ? AppTheme.accentRed
                          : AppTheme.textSecond),
                ),
                LabelValueRow(
                  icon: Icons.thermostat_rounded,
                  label: 'Ambient temp & humidity',
                  value: (reading?.ambientTemperature != null ||
                          reading?.humidity != null)
                      ? 'Available'
                      : 'Unavailable',
                  valueColor: (reading?.ambientTemperature != null ||
                          reading?.humidity != null)
                      ? AppTheme.accentGreen
                      : AppTheme.textSecond,
                ),
                LabelValueRow(
                  icon: Icons.device_thermostat_rounded,
                  label: 'Module surface temp (DS18B20)',
                  value: reading?.panelTemperature != null
                      ? 'Available'
                      : 'Unavailable',
                  valueColor: reading?.panelTemperature != null
                      ? AppTheme.accentGreen
                      : AppTheme.textSecond,
                ),
                LabelValueRow(
                  icon: Icons.solar_power_rounded,
                  label: 'DC solar array sensors',
                  value: (reading?.hasUnverifiedElectricalUnits ?? false)
                      ? 'Unit check pending'
                      : (reading?.effectivePowerKw != null
                          ? 'Available'
                          : 'Unavailable'),
                  valueColor: (reading?.hasUnverifiedElectricalUnits ?? false)
                      ? AppTheme.accentAmber
                      : (reading?.effectivePowerKw != null
                          ? AppTheme.accentGreen
                          : AppTheme.textSecond),
                ),
                LabelValueRow(
                  icon: Icons.battery_charging_full_rounded,
                  label: 'Battery telemetry sensors',
                  value: reading?.batteryVoltage != null
                      ? 'Available'
                      : 'Unavailable',
                  valueColor: reading?.batteryVoltage != null
                      ? AppTheme.accentGreen
                      : AppTheme.textSecond,
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          SectionHeader(
            title: 'Pre-Cleaning Safety Checklist',
            icon: Icons.checklist_rounded,
            trailing: TextButton(
              onPressed: settings.resetChecklist,
              child: const Text('Reset'),
            ),
          ),
          Container(
            decoration: AppTheme.cardDecoration(),
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (var i = 0; i < _checklistItems.length; i++)
                    CheckboxListTile(
                      dense: true,
                      activeColor: AppTheme.primaryDarkBlue,
                      value: settings.isChecklistStepDone(i),
                      onChanged: (_) => settings.toggleChecklistStep(i),
                      title: Text(
                        _checklistItems[i],
                        style: TextStyle(
                          fontSize: 13,
                          color: settings.isChecklistStepDone(i)
                              ? AppTheme.textSecond
                              : AppTheme.textPrimary,
                          decoration: settings.isChecklistStepDone(i)
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          SectionHeader(
            title: 'Maintenance History',
            icon: Icons.history_rounded,
            trailing: TextButton.icon(
              key: const Key('record_cleaning_button'),
              onPressed: () => _showLogMaintenanceDialog(context, settings),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const Text('Add Entry'),
            ),
          ),
          if (records.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(20),
              decoration: AppTheme.cardDecoration(),
              child: const Column(
                children: [
                  Icon(
                    Icons.event_note_rounded,
                    size: 28,
                    color: AppTheme.disabled,
                  ),
                  SizedBox(height: 8),
                  Text(
                    'No maintenance records logged yet',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Use "Log Panel Cleaning" or "Add Entry" to record actual panel cleanings and inspections.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecond),
                  ),
                ],
              ),
            )
          else
            Container(
              decoration: AppTheme.cardDecoration(),
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  for (var i = 0; i < records.length; i++) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: BoxDecoration(
                            color: AppTheme.lightSkyBlue.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(
                            Icons.cleaning_services_rounded,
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
                                records[i].action,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              Text(
                                _formatDateTime(records[i].timestamp),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecond,
                                ),
                              ),
                              if (records[i].notes.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  records[i].notes,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete record',
                          visualDensity: VisualDensity.compact,
                          onPressed: () =>
                              settings.deleteMaintenanceRecord(records[i].id),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      ],
                    ),
                    if (i < records.length - 1)
                      const Divider(height: 16, color: AppTheme.divider),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
