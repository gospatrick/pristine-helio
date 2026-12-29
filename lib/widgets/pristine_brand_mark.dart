import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../core/theme.dart';

/// PristineBrandMark — bespoke commercial Pristine Helio emblem matching the
/// Android and Windows application launcher icon (Deep Burgundy #590907 badge,
/// Warm Cream Beige #E8D2B5 radiant sun & solar panel array, and Muted Sage
/// Grey #A5A79B horizon accent).
class PristineBrandMark extends StatelessWidget {
  final double size;
  final bool muted;

  const PristineBrandMark({
    super.key,
    this.size = 36,
    this.muted = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _PristineBrandPainter(muted: muted),
      ),
    );
  }
}

class _PristineBrandPainter extends CustomPainter {
  final bool muted;

  const _PristineBrandPainter({required this.muted});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final radius = Radius.circular(w * 0.24);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    // 1. Badge background: Warm off-white with subtle border
    final bgPaint = Paint()
      ..color = muted ? AppTheme.bgCard : AppTheme.bgDeep
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, bgPaint);

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, w * 0.025)
      ..color = AppTheme.divider;
    canvas.drawRRect(rrect.deflate(w * 0.015), borderPaint);

    final cx = w * 0.5;
    final horizonY = h * 0.50;

    // 2. Horizon bar in Muted Sage Grey
    final horizonPaint = Paint()
      ..color = AppTheme.sageGrey
      ..strokeWidth = math.max(1.2, h * 0.035)
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(w * 0.23, horizonY),
      Offset(w * 0.77, horizonY),
      horizonPaint,
    );

    // 3. Rising half-sun & rays in Warm Cream Beige
    final sunCy = horizonY - h * 0.025;
    final sunRadius = w * 0.115;
    final beigePaint = Paint()
      ..color = AppTheme.warmBeige
      ..style = PaintingStyle.fill;

    canvas.drawArc(
      Rect.fromCircle(center: Offset(cx, sunCy), radius: sunRadius),
      math.pi,
      math.pi,
      true,
      beigePaint,
    );

    final rayPaint = Paint()
      ..color = AppTheme.warmBeige
      ..strokeWidth = math.max(1.2, w * 0.034)
      ..strokeCap = StrokeCap.round;

    for (final deg in const [-60.0, -30.0, 0.0, 30.0, 60.0]) {
      final rad = deg * math.pi / 180.0;
      final ux = math.sin(rad);
      final uy = -math.cos(rad);
      canvas.drawLine(
        Offset(cx + ux * (w * 0.145), sunCy + uy * (w * 0.145)),
        Offset(cx + ux * (w * 0.220), sunCy + uy * (w * 0.220)),
        rayPaint,
      );
    }

    // 4. Perspective solar panel array below horizon
    final pTop = h * 0.55;
    final pBot = h * 0.78;
    final topHalfW = w * 0.185;
    final botHalfW = w * 0.27;

    // Outer panel background in Beige grid
    final panelPath = Path()
      ..moveTo(cx - topHalfW, pTop)
      ..lineTo(cx + topHalfW, pTop)
      ..lineTo(cx + botHalfW, pBot)
      ..lineTo(cx - botHalfW, pBot)
      ..close();
    canvas.drawPath(panelPath, beigePaint);

    // Photovoltaic cells in Deep Burgundy #590907
    final cellPaint = Paint()
      ..color = muted ? AppTheme.textSecond : AppTheme.deepBurgundy
      ..style = PaintingStyle.fill;

    // Draw 6 perspective cell rectangles (2 rows, 3 columns)
    final vSplit = (pTop + pBot) * 0.5;
    final padY = (pBot - pTop) * 0.04;

    for (var row = 0; row < 2; row++) {
      final rTop = row == 0 ? pTop + padY : vSplit + padY;
      final rBot = row == 0 ? vSplit - padY : pBot - padY;

      final vTopNorm = (rTop - pTop) / (pBot - pTop);
      final vBotNorm = (rBot - pTop) / (pBot - pTop);
      final rowTopHalfW = topHalfW + (botHalfW - topHalfW) * vTopNorm;
      final rowBotHalfW = topHalfW + (botHalfW - topHalfW) * vBotNorm;

      for (var col = 0; col < 3; col++) {
        final u1 = -0.90 + col * 0.62;
        final u2 = u1 + 0.56;

        final cellPath = Path()
          ..moveTo(cx + rowTopHalfW * u1, rTop)
          ..lineTo(cx + rowTopHalfW * u2, rTop)
          ..lineTo(cx + rowBotHalfW * u2, rBot)
          ..lineTo(cx + rowBotHalfW * u1, rBot)
          ..close();
        canvas.drawPath(cellPath, cellPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PristineBrandPainter oldDelegate) =>
      oldDelegate.muted != muted;
}
