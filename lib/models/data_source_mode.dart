/// Where the dashboard readings come from.
///
/// * [realHardware] — only readings received from the user's ESP32 hardware
///   (Firebase Realtime Database or the local HTTP fallback).
/// * [demo] — locally generated *simulated* readings. They are never written to
///   Firebase, never persisted into a real device history, and are always
///   labelled `DEMO DATA` in the UI.
enum DataSourceMode {
  realHardware,
  demo;

  bool get isDemo => this == DataSourceMode.demo;

  String get label {
    switch (this) {
      case DataSourceMode.realHardware:
        return 'Real hardware';
      case DataSourceMode.demo:
        return 'Demo data';
    }
  }

  String get description {
    switch (this) {
      case DataSourceMode.realHardware:
        return 'Readings come only from your ESP32 sensors. Missing sensors '
            'are shown as Unavailable.';
      case DataSourceMode.demo:
        return 'Simulated readings for demonstration. Nothing is read from or '
            'written to your hardware or Firebase.';
    }
  }
}
