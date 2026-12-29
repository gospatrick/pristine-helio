import 'dart:async';

import '../models/sensor_reading.dart';
import '../services/demo_data_generator.dart';

/// Source of *simulated* readings for Demo Mode.
///
/// Deliberately separate from the Firebase/HTTP code path: it has no network
/// dependency at all, so it cannot write to the production sensor path.
class DemoDataProvider {
  final Duration tickInterval;
  final DemoDataGenerator _generator;
  final DateTime Function() _clock;

  Timer? _timer;
  void Function(SensorReading reading)? _onReading;

  DemoDataProvider({
    this.tickInterval = const Duration(seconds: 3),
    double ratedCapacityKwp = 5.0,
    DateTime Function()? clock,
  })  : _generator = DemoDataGenerator(ratedCapacityKwp: ratedCapacityKwp),
        _clock = clock ?? DateTime.now;

  bool get isRunning => _timer?.isActive ?? false;

  /// Simulated history (all `isSimulated == true`) for the analytics views.
  List<SensorReading> buildHistory() => _generator.generateHistory(_clock());

  SensorReading nextReading() =>
      _generator.generate(_clock(), now: _clock());

  /// Emits one reading immediately, then one every [tickInterval].
  void start(void Function(SensorReading reading) onReading) {
    stop();
    _onReading = onReading;
    onReading(nextReading());
    _timer = Timer.periodic(tickInterval, (_) {
      final cb = _onReading;
      if (cb != null) cb(nextReading());
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _onReading = null;
  }
}
