import 'package:flutter/material.dart';
import '../core/theme.dart';
import '../providers/esp32_provider.dart';

/// StatusChip — colored badge for device/battery status display.
enum StatusType { online, offline, warning, charging, full, discharging, standby }

class StatusChip extends StatelessWidget {
  final String label;
  final StatusType type;

  const StatusChip({super.key, required this.label, required this.type});

  factory StatusChip.fromString(String status) {
    final s = status.trim().toLowerCase();
    StatusType type;
    if (s == 'online' ||
        s == 'connected' ||
        s == 'active' ||
        s == 'normal' ||
        s == 'optimal' ||
        s == 'ok' ||
        s == 'good' ||
        s == 'generating' ||
        s == 'operational') {
      type = StatusType.online;
    } else if (s == 'offline' ||
        s == 'error' ||
        s == 'fault' ||
        s == 'critical' ||
        s == 'connection failed' ||
        s == 'registration error') {
      type = StatusType.offline;
    } else if (s == 'partial') {
      type = StatusType.warning;
    } else if (s == 'waiting for data') {
      type = StatusType.standby;
    } else if (s == 'charging') {
      type = StatusType.charging;
    } else if (s == 'full') {
      type = StatusType.full;
    } else if (s == 'discharging') {
      type = StatusType.discharging;
    } else if (s == 'standby' ||
        s == 'idle' ||
        s == 'unavailable' ||
        s == 'disconnected' ||
        s == 'not connected') {
      type = StatusType.standby;
    } else {
      type = StatusType.warning;
    }
    return StatusChip(label: status, type: type);
  }

  Color get _color {
    switch (type) {
      case StatusType.online:
      case StatusType.charging:
      case StatusType.full:
        return AppTheme.accentGreen;
      case StatusType.offline:
        return AppTheme.accentRed;
      case StatusType.warning:
        return AppTheme.accentAmber;
      case StatusType.discharging:
        return AppTheme.accentBlue;
      case StatusType.standby:
        return AppTheme.textSecond;
    }
  }

  IconData get _icon {
    switch (type) {
      case StatusType.online:        return Icons.wifi_rounded;
      case StatusType.offline:       return Icons.wifi_off_rounded;
      case StatusType.charging:      return Icons.bolt_rounded;
      case StatusType.full:          return Icons.battery_full_rounded;
      case StatusType.discharging:   return Icons.battery_3_bar_rounded;
      case StatusType.standby:       return Icons.pause_circle_outline_rounded;
      case StatusType.warning:       return Icons.warning_amber_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: _color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _color.withValues(alpha: 0.4), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: _color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Icon(_icon, size: 13, color: _color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _color,
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Renders explicit telemetry state banners for ownership blocks, connection
/// errors, unverified-freshness initial snapshots, and verified `LIVE DATA`.
class TelemetryStatusBanners extends StatelessWidget {
  final String? ownershipBlockedNotice;
  final String? quotaExceededNotice;
  final String? connectionError;
  final bool isConnected;
  final bool isFreshnessUnverified;
  final bool hasVerifiedLiveUpdates;
  final DeviceHealthStatus? deviceHealthStatus;

  const TelemetryStatusBanners({
    super.key,
    this.ownershipBlockedNotice,
    this.quotaExceededNotice,
    this.connectionError,
    required this.isConnected,
    required this.isFreshnessUnverified,
    required this.hasVerifiedLiveUpdates,
    this.deviceHealthStatus,
  });

  Widget _banner({
    required Key key,
    required Color color,
    required IconData icon,
    required String message,
  }) {
    return Container(
      key: key,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ownershipNotice = ownershipBlockedNotice?.trim();
    final quotaNotice = quotaExceededNotice?.trim();
    final err = (!isConnected && connectionError != null)
        ? connectionError!.trim()
        : null;

    final hasOwnership = ownershipNotice != null && ownershipNotice.isNotEmpty;
    final hasQuota = quotaNotice != null && quotaNotice.isNotEmpty;
    final hasError =
        err != null && err.isNotEmpty && (!hasQuota || err != quotaNotice);
    final showWaitingBanner =
        deviceHealthStatus == DeviceHealthStatus.waitingForData &&
            !hasOwnership &&
            !hasQuota &&
            !hasError;
    final showPartialBanner =
        deviceHealthStatus == DeviceHealthStatus.partial &&
            !hasOwnership &&
            !hasError;

    if (!hasOwnership &&
        !hasQuota &&
        !hasError &&
        !isFreshnessUnverified &&
        !hasVerifiedLiveUpdates &&
        !showWaitingBanner &&
        !showPartialBanner) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (hasOwnership)
          _banner(
            key: const Key('ownership_blocked_banner'),
            color: AppTheme.accentRed,
            icon: Icons.lock_outline_rounded,
            message: ownershipNotice,
          ),
        if (hasQuota)
          _banner(
            key: const Key('firebase_quota_banner'),
            color: AppTheme.accentAmber,
            icon: Icons.data_usage_rounded,
            message: quotaNotice,
          ),
        if (hasError)
          _banner(
            key: const Key('firebase_error_banner'),
            color: AppTheme.accentRed,
            icon: Icons.error_outline_rounded,
            message: err,
          ),
        if (showWaitingBanner)
          _banner(
            key: const Key('waiting_for_data_banner'),
            color: AppTheme.primaryDarkBlue,
            icon: Icons.hourglass_top_rounded,
            message:
                'WAITING FOR DATA — Ownership verified. Listening for live ESP32 telemetry…',
          ),
        if (showPartialBanner)
          _banner(
            key: const Key('partial_telemetry_banner'),
            color: AppTheme.accentAmber,
            icon: Icons.info_outline_rounded,
            message:
                'PARTIAL — Only a subset of ESP32 sensor channels is currently reporting.',
          ),
        if (isFreshnessUnverified)
          _banner(
            key: const Key('freshness_unverified_banner'),
            color: AppTheme.accentAmber,
            icon: Icons.schedule_rounded,
            message: 'Data available — freshness unverified',
          ),
        if (hasVerifiedLiveUpdates)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              key: const Key('live_data_indicator'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppTheme.accentGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppTheme.accentGreen.withValues(alpha: 0.4),
                ),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.sensors_rounded,
                    size: 14,
                    color: AppTheme.accentGreen,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'LIVE DATA',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.7,
                      color: AppTheme.accentGreen,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
