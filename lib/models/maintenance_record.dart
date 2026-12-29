/// MaintenanceRecord — user-recorded cleaning or inspection entry.
class MaintenanceRecord {
  final String id;
  final DateTime timestamp;
  final String action;
  final String notes;

  const MaintenanceRecord({
    required this.id,
    required this.timestamp,
    required this.action,
    this.notes = '',
  });

  factory MaintenanceRecord.fromJson(Map<String, dynamic> json) {
    final id = json['id'] as String?;
    final tsRaw = json['timestamp'] as String?;
    final action = json['action'] as String?;
    final notes = (json['notes'] as String?) ?? '';
    if (id == null || tsRaw == null || action == null) {
      throw const FormatException('Invalid maintenance record.');
    }
    final ts = DateTime.parse(tsRaw);
    return MaintenanceRecord(
      id: id,
      timestamp: ts,
      action: action,
      notes: notes,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'timestamp': timestamp.toIso8601String(),
        'action': action,
        'notes': notes,
      };
}
