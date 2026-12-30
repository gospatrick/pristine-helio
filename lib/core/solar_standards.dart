import 'package:flutter/material.dart';

import 'theme.dart';

/// Status of a live solar panel voltage reading compared against the
/// configured nominal reference voltage (default 12 V).
enum VoltageComparisonStatus {
  unavailable,
  belowStandard,
  nearStandard,
  aboveStandard,
}

/// Centralized nominal voltage reference configuration for Pristine Helio.
///
/// The actual live reading from Firebase/ESP32 is NEVER overwritten with
/// [nominalVoltageV]; this helper only compares a measured reading against
/// the configured standard and returns a clear, plain-language status.
class SolarVoltageStandard {
  SolarVoltageStandard._();

  /// Nominal reference voltage standard in Volts (configurable in one place).
  static const double nominalVoltageV = 12.0;

  /// Tolerance band (±V) considered "Near standard" around [nominalVoltageV].
  static const double toleranceV = 1.5;

  /// Short label describing the configured nominal reference.
  static const String label = 'Nominal voltage: 12 V';

  /// Compares an actual measured [voltageV] against [nominalVoltageV].
  static VoltageComparisonStatus compare(
    double? voltageV, {
    double nominalV = nominalVoltageV,
    double tolerance = toleranceV,
  }) {
    if (voltageV == null || !voltageV.isFinite) {
      return VoltageComparisonStatus.unavailable;
    }
    if (voltageV < nominalV - tolerance) {
      return VoltageComparisonStatus.belowStandard;
    }
    if (voltageV > nominalV + tolerance) {
      return VoltageComparisonStatus.aboveStandard;
    }
    return VoltageComparisonStatus.nearStandard;
  }

  /// Plain-language status text for UI badges.
  static String statusText(VoltageComparisonStatus status) {
    switch (status) {
      case VoltageComparisonStatus.unavailable:
        return 'Waiting for device data';
      case VoltageComparisonStatus.belowStandard:
        return 'Below standard';
      case VoltageComparisonStatus.nearStandard:
        return 'Near standard';
      case VoltageComparisonStatus.aboveStandard:
        return 'Above standard';
    }
  }

  /// Accessible badge color strictly from the approved Pristine palette.
  static Color statusColor(VoltageComparisonStatus status) {
    switch (status) {
      case VoltageComparisonStatus.unavailable:
        return AppTheme.sageGrey;
      case VoltageComparisonStatus.belowStandard:
        return AppTheme.secondaryBlue;
      case VoltageComparisonStatus.nearStandard:
        return AppTheme.accentGreen;
      case VoltageComparisonStatus.aboveStandard:
        return AppTheme.primaryDarkBlue;
    }
  }
}
