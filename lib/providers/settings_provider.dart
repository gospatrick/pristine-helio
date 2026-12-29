import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/customer_account.dart';
import '../models/customer_profile.dart';
import '../models/maintenance_record.dart';

/// SettingsProvider — persists user preferences, site profile, and actual
/// maintenance/cleaning records in [SharedPreferences].
class SettingsProvider extends ChangeNotifier {
  static const String _kNotifications = 'settings.notificationsEnabled';
  static const String _kMetricUnits = 'settings.useMetricUnits';
  static const String _kProfile = 'settings.customerProfile';
  static const String _kMaintenanceLog = 'settings.maintenanceRecords';
  static const String _kChecklistDone = 'settings.checklistCompleted';

  bool _notificationsEnabled = true;
  bool _useMetricUnits = true;
  bool _disposed = false;

  CustomerProfile _profile = const CustomerProfile(
    name: 'Site Operator',
    phone: 'Not configured',
    email: 'Not configured',
    location: 'Not configured',
    capacityKwp: 5.0,
    panelCount: 16,
    installDate: 'Not configured',
  );

  final List<MaintenanceRecord> _maintenanceRecords = <MaintenanceRecord>[];
  final Set<int> _completedChecklistSteps = <int>{};

  CustomerProfile get profile => _profile;
  String get installDate => _profile.installDate;
  String get location => _profile.location;
  int get panelCount => _profile.panelCount;
  double get capacityKwp => _profile.capacityKwp;

  bool get notificationsEnabled => _notificationsEnabled;
  bool get useMetricUnits => _useMetricUnits;

  List<MaintenanceRecord> get maintenanceRecords =>
      List.unmodifiable(_maintenanceRecords);

  MaintenanceRecord? get latestMaintenanceRecord =>
      _maintenanceRecords.isEmpty ? null : _maintenanceRecords.first;

  bool isChecklistStepDone(int index) =>
      _completedChecklistSteps.contains(index);

  /// Days elapsed since the most recent logged cleaning/maintenance event, or
  /// `null` when no maintenance record has been logged yet.
  int? daysSinceLastCleaning({DateTime? now}) {
    final latest = latestMaintenanceRecord;
    if (latest == null) return null;
    final ref = now ?? DateTime.now();
    final diff = ref.difference(latest.timestamp).inDays;
    return diff < 0 ? 0 : diff;
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedNotif = prefs.getBool(_kNotifications);
      final savedMetric = prefs.getBool(_kMetricUnits);
      final savedProfile = prefs.getString(_kProfile);
      final savedLog = prefs.getStringList(_kMaintenanceLog);
      final savedChecklist = prefs.getStringList(_kChecklistDone);

      if (savedNotif != null) _notificationsEnabled = savedNotif;
      if (savedMetric != null) _useMetricUnits = savedMetric;

      if (savedProfile != null) {
        final map = jsonDecode(savedProfile);
        if (map is Map<String, dynamic>) {
          _profile = CustomerProfile(
            name: (map['name'] as String?) ?? _profile.name,
            phone: (map['phone'] as String?) ?? _profile.phone,
            email: (map['email'] as String?) ?? _profile.email,
            location: (map['location'] as String?) ?? _profile.location,
            capacityKwp:
                (map['capacityKwp'] as num?)?.toDouble() ?? _profile.capacityKwp,
            panelCount:
                (map['panelCount'] as num?)?.toInt() ?? _profile.panelCount,
            installDate:
                (map['installDate'] as String?) ?? _profile.installDate,
          );
        }
      }

      if (savedLog != null) {
        _maintenanceRecords.clear();
        for (final raw in savedLog) {
          try {
            final map = jsonDecode(raw);
            if (map is Map<String, dynamic>) {
              _maintenanceRecords.add(MaintenanceRecord.fromJson(map));
            }
          } catch (_) {}
        }
        _maintenanceRecords.sort((a, b) => b.timestamp.compareTo(a.timestamp));
      }

      if (savedChecklist != null) {
        _completedChecklistSteps
          ..clear()
          ..addAll(savedChecklist.map(int.tryParse).whereType<int>());
      }
      _notify();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[SettingsProvider] Failed to load settings: $e');
      }
    }
  }

  Future<void> toggleNotifications() async {
    _notificationsEnabled = !_notificationsEnabled;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kNotifications, _notificationsEnabled);
    } catch (_) {}
  }

  Future<void> toggleUnits() async {
    _useMetricUnits = !_useMetricUnits;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kMetricUnits, _useMetricUnits);
    } catch (_) {}
  }

  Future<void> updateProfile(CustomerProfile updated) async {
    _profile = updated;
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kProfile,
        jsonEncode({
          'name': updated.name,
          'phone': updated.phone,
          'email': updated.email,
          'location': updated.location,
          'capacityKwp': updated.capacityKwp,
          'panelCount': updated.panelCount,
          'installDate': updated.installDate,
        }),
      );
    } catch (_) {}
  }

  /// Syncs the authenticated customer's name and email into the in-memory
  /// customer display profile without touching persisted maintenance records.
  void applyAuthenticatedCustomer(CustomerAccount account) {
    _profile = _profile.copyWith(
      name: account.fullName.isNotEmpty ? account.fullName : _profile.name,
      email: account.email.isNotEmpty ? account.email : _profile.email,
    );
    _notify();
  }

  /// Clears sensitive in-memory customer display metadata on logout while
  /// keeping persisted preferences and maintenance records intact.
  void clearInMemorySessionOnLogout() {
    _profile = const CustomerProfile(
      name: 'Site Operator',
      phone: 'Not configured',
      email: 'Not configured',
      location: 'Not configured',
      capacityKwp: 5.0,
      panelCount: 16,
      installDate: 'Not configured',
    );
    _notify();
  }

  Future<void> logMaintenance({
    required String action,
    String notes = '',
    DateTime? timestamp,
  }) async {
    final ts = timestamp ?? DateTime.now();
    final record = MaintenanceRecord(
      id: '${ts.microsecondsSinceEpoch}',
      timestamp: ts,
      action: action.trim().isEmpty ? 'Panel Cleaning' : action.trim(),
      notes: notes.trim(),
    );
    _maintenanceRecords.insert(0, record);
    _notify();
    await _persistMaintenance();
  }

  Future<void> deleteMaintenanceRecord(String id) async {
    _maintenanceRecords.removeWhere((r) => r.id == id);
    _notify();
    await _persistMaintenance();
  }

  Future<void> toggleChecklistStep(int index) async {
    if (_completedChecklistSteps.contains(index)) {
      _completedChecklistSteps.remove(index);
    } else {
      _completedChecklistSteps.add(index);
    }
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _kChecklistDone,
        _completedChecklistSteps.map((i) => '$i').toList(),
      );
    } catch (_) {}
  }

  Future<void> resetChecklist() async {
    _completedChecklistSteps.clear();
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kChecklistDone);
    } catch (_) {}
  }

  Future<void> _persistMaintenance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _kMaintenanceLog,
        _maintenanceRecords.map((r) => jsonEncode(r.toJson())).toList(),
      );
    } catch (_) {}
  }

  String formatTemp(double celsius) {
    if (_useMetricUnits) return '${celsius.toStringAsFixed(1)} °C';
    final f = celsius * 9 / 5 + 32;
    return '${f.toStringAsFixed(1)} °F';
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
