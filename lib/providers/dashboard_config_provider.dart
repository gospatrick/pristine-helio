import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/dashboard_options.dart';

/// DashboardConfigProvider — customer's dashboard layout preferences.
///
/// Stores widget order, hidden widgets and selected live metrics in
/// SharedPreferences so the layout survives app restarts.
class DashboardConfigProvider extends ChangeNotifier {
  static const String _kOrder = 'dashboard.widgetOrder';
  static const String _kHidden = 'dashboard.hiddenWidgets';
  static const String _kMetrics = 'dashboard.enabledMetrics';

  List<DashboardWidgetType> _order = List.of(DashboardWidgetType.values);
  Set<DashboardWidgetType> _hidden = <DashboardWidgetType>{};
  Set<LiveMetric> _metrics = LiveMetric.values.toSet();
  bool _loaded = false;
  bool _disposed = false;

  /// All widgets in the customer's chosen order (including hidden ones).
  List<DashboardWidgetType> get order => List.unmodifiable(_order);

  /// Widgets to render on the dashboard, in order.
  List<DashboardWidgetType> get visibleWidgets =>
      _order.where((w) => !_hidden.contains(w)).toList();

  /// Enabled live metrics, in their canonical display order.
  List<LiveMetric> get enabledMetrics =>
      LiveMetric.values.where(_metrics.contains).toList();

  bool get isLoaded => _loaded;

  bool isWidgetEnabled(DashboardWidgetType w) => !_hidden.contains(w);

  bool isMetricEnabled(LiveMetric m) => _metrics.contains(m);

  /// Loads saved preferences. Unknown or stale values are ignored.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final storedOrder = prefs.getStringList(_kOrder);
      if (storedOrder != null) {
        final parsed = _parse(storedOrder, DashboardWidgetType.values);
        // Append any widgets added in newer app versions.
        for (final w in DashboardWidgetType.values) {
          if (!parsed.contains(w)) parsed.add(w);
        }
        _order = parsed;
      }

      final storedHidden = prefs.getStringList(_kHidden);
      if (storedHidden != null) {
        _hidden = _parse(storedHidden, DashboardWidgetType.values).toSet();
      }

      final storedMetrics = prefs.getStringList(_kMetrics);
      if (storedMetrics != null) {
        _metrics = _parse(storedMetrics, LiveMetric.values).toSet();
      }
    } catch (e) {
      debugPrint('DashboardConfigProvider: could not load preferences: $e');
    }
    _loaded = true;
    _notify();
  }

  Future<void> setWidgetEnabled(DashboardWidgetType w, bool enabled) {
    if (enabled) {
      _hidden.remove(w);
    } else {
      _hidden.add(w);
    }
    return _persist();
  }

  Future<void> setMetricEnabled(LiveMetric m, bool enabled) {
    if (enabled) {
      _metrics.add(m);
    } else {
      _metrics.remove(m);
    }
    return _persist();
  }

  /// Moves a widget; indices follow [ReorderableListView.onReorder] semantics.
  Future<void> reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _order.length) return Future.value();
    if (newIndex > oldIndex) newIndex -= 1;
    newIndex = newIndex.clamp(0, _order.length - 1);
    final item = _order.removeAt(oldIndex);
    _order.insert(newIndex, item);
    return _persist();
  }

  /// Restores the default layout and clears saved preferences.
  Future<void> restoreDefaults() async {
    _order = List.of(DashboardWidgetType.values);
    _hidden = <DashboardWidgetType>{};
    _metrics = LiveMetric.values.toSet();
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kOrder);
      await prefs.remove(_kHidden);
      await prefs.remove(_kMetrics);
    } catch (e) {
      debugPrint('DashboardConfigProvider: could not reset preferences: $e');
    }
  }

  Future<void> _persist() async {
    _notify();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kOrder, _order.map((w) => w.name).toList());
      await prefs.setStringList(_kHidden, _hidden.map((w) => w.name).toList());
      await prefs.setStringList(_kMetrics, _metrics.map((m) => m.name).toList());
    } catch (e) {
      debugPrint('DashboardConfigProvider: could not save preferences: $e');
    }
  }

  static List<T> _parse<T extends Enum>(List<String> names, List<T> values) {
    final byName = {for (final v in values) v.name: v};
    final result = <T>[];
    for (final n in names) {
      final v = byName[n];
      if (v != null && !result.contains(v)) result.add(v);
    }
    return result;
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
