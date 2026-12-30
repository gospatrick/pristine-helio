import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/weather_data.dart';
import '../services/open_meteo_weather_service.dart';

/// Independent provider for Open-Meteo regional weather data (Hosur, TN).
///
/// Caches the most recent successful snapshot in [SharedPreferences] and never
/// blocks or modifies physical ESP32/Firebase telemetry.
class WeatherProvider extends ChangeNotifier {
  static const String _kCacheKey = 'openmeteo.hosur.weather.cache.v1';
  static const Duration defaultRefreshInterval = Duration(minutes: 15);
  static const Duration minAutoRefreshCooldown = Duration(seconds: 30);

  final OpenMeteoWeatherService _service;
  final Duration _refreshInterval;
  final bool _autoFetch;

  WeatherSnapshot? _snapshot;
  bool _isLoading = false;
  bool _isRefreshing = false;
  String? _error;
  bool _disposed = false;
  Timer? _refreshTimer;
  DateTime? _lastFetchAttempt;

  WeatherProvider({
    OpenMeteoWeatherService? service,
    Duration refreshInterval = defaultRefreshInterval,
    bool autoFetch = true,
  })  : _service = service ?? const HttpOpenMeteoWeatherService(),
        _refreshInterval = refreshInterval,
        _autoFetch = autoFetch;

  WeatherSnapshot? get snapshot => _snapshot;
  bool get isLoading => _isLoading;
  bool get isRefreshing => _isRefreshing;
  String? get error => _error;
  DateTime? get lastUpdated => _snapshot?.fetchedAt;
  bool get isShowingCachedData => _snapshot?.isFromCache ?? false;
  bool get hasData => _snapshot != null;

  Future<void> load() async {
    await _loadCache();
    if (_autoFetch && !_disposed) {
      await refresh(isAuto: true);
      _startAutoRefresh();
    }
  }

  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(_refreshInterval, (_) {
      if (_disposed) return;
      unawaited(refresh(isAuto: true));
    });
  }

  Future<void> refresh({bool isAuto = false}) async {
    if (_disposed || _isRefreshing) return;
    if (isAuto && _lastFetchAttempt != null) {
      if (DateTime.now().difference(_lastFetchAttempt!) <
          minAutoRefreshCooldown) {
        return;
      }
    }
    _lastFetchAttempt = DateTime.now();

    if (_snapshot == null) {
      _isLoading = true;
    }
    _isRefreshing = true;
    _notify();

    try {
      final fresh = await _service.fetchWeather();
      if (_disposed) return;
      _snapshot = fresh.copyWith(isFromCache: false);
      _error = null;
      await _saveCache(_snapshot!);
    } on OpenMeteoException catch (e) {
      if (_disposed) return;
      _error = e.message;
      if (_snapshot != null) {
        _snapshot = _snapshot!.copyWith(isFromCache: true);
      }
    } catch (e) {
      if (_disposed) return;
      _error = 'Weather update failed: $e';
      if (_snapshot != null) {
        _snapshot = _snapshot!.copyWith(isFromCache: true);
      }
    } finally {
      _isLoading = false;
      _isRefreshing = false;
      _notify();
    }
  }

  Future<void> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kCacheKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _snapshot = WeatherSnapshot.fromCacheJson(decoded);
        _notify();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[WeatherProvider] Failed to load cache: $e');
      }
    }
  }

  Future<void> _saveCache(WeatherSnapshot snap) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCacheKey, jsonEncode(snap.toCacheJson()));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[WeatherProvider] Failed to save cache: $e');
      }
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    super.dispose();
  }
}
