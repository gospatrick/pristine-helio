/// Returns `'°C'` for metric mode or `'°F'` for imperial mode.
String temperatureUnit({required bool metric}) => metric ? '°C' : '°F';

/// Formats a Celsius reading in the user's preferred unit system.
({String value, String unit}) formatTemperature(double celsius, {required bool metric}) {
  if (metric) return (value: celsius.toStringAsFixed(1), unit: '°C');
  return (value: (celsius * 9 / 5 + 32).toStringAsFixed(1), unit: '°F');
}
