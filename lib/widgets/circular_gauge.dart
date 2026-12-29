import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../core/theme.dart';

/// CircularGauge — ring progress indicator with content centred inside.
///
/// The child is padded clear of the ring and scaled down if needed, so the
/// centre text never overlaps the progress stroke, even with large font sizes.
class CircularGauge extends StatelessWidget {
  final double size;
  final double fraction; // 0–1
  final Color color;
  final double strokeWidth;
  final Widget child;
  final String? semanticsLabel;

  const CircularGauge({
    super.key,
    required this.size,
    required this.fraction,
    required this.color,
    required this.child,
    this.strokeWidth = 10,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    final value = fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.0;
    return Semantics(
      label: semanticsLabel,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(
            value: value,
            color: color,
            trackColor: AppTheme.divider,
            strokeWidth: strokeWidth,
          ),
          child: Padding(
            padding: EdgeInsets.all(strokeWidth + size * 0.12),
            child: Center(
              child: FittedBox(fit: BoxFit.scaleDown, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double value;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  const _RingPainter({
    required this.value,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (radius <= 0) return;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (value > 0) {
      final arcPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * value, false, arcPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.color != color ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.strokeWidth != strokeWidth;
}
