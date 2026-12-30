import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../core/theme.dart';

/// PristineBrandMark — unified Sunrise Solar emblem matching the animated
/// splash screen and Android/Windows/Web platform launcher icons:
/// - Daylight-blue sky badge (#87CEEB -> #B8E3F5 -> #EAF7FF) with crisp blue border
/// - Bright sunrise-yellow sun (#FFD43B) with 6 slender rays at upper-left
/// - Rich dark-blue (#102A43) diagonally tilted rectangular solar panel with
///   6 clearly recognizable cells (2 rows x 3 columns) and light-sky edge trim
/// - Clean dark-blue inverted-T support stand & horizontal base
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

  static const Offset _sunCenter = Offset(102.5, 67.0);
  static const double _sunRadius = 32.0;

  static const List<(Offset, Offset)> _rays = [
    (Offset(72.5, 95.5), Offset(58.0, 101.5)),
    (Offset(56.5, 69.5), Offset(42.5, 68.0)),
    (Offset(64.5, 48.0), Offset(51.5, 38.5)),
    (Offset(95.5, 27.0), Offset(95.5, 14.0)),
    (Offset(131.0, 34.0), Offset(143.0, 21.0)),
    (Offset(146.0, 60.5), Offset(162.0, 51.5)),
  ];

  static const List<Offset> _panelQuad = [
    Offset(104.0, 76.5),
    Offset(248.5, 76.5),
    Offset(279.5, 196.0),
    Offset(73.0, 196.0),
  ];

  static const List<List<Offset>> _cells = [
    [Offset(104.0, 76.5), Offset(146.5, 76.5), Offset(140.5, 129.0), Offset(90.5, 129.0)],
    [Offset(154.5, 76.5), Offset(197.5, 76.5), Offset(201.5, 129.0), Offset(151.5, 129.0)],
    [Offset(206.0, 76.5), Offset(248.5, 76.5), Offset(261.5, 129.0), Offset(211.5, 129.0)],
    [Offset(87.0, 138.0), Offset(139.5, 138.0), Offset(133.5, 196.0), Offset(73.0, 196.0)],
    [Offset(150.0, 138.0), Offset(202.5, 138.0), Offset(206.5, 196.0), Offset(146.0, 196.0)],
    [Offset(213.5, 138.0), Offset(265.5, 138.0), Offset(279.5, 196.0), Offset(219.5, 196.0)],
  ];

  Path _buildQuad(List<Offset> pts) {
    final p = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (var i = 1; i < pts.length; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(w * 0.22));

    // 1. Daylight-blue sky badge background.
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          AppTheme.daylightBlue,
          AppTheme.lightSkyBlue,
          AppTheme.veryLightSky,
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, bgPaint);

    // Clip emblem artwork cleanly inside the rounded badge.
    canvas.save();
    canvas.clipRRect(rrect);

    const refW = 320.0;
    const refH = 264.0;
    final s = math.min(w * 0.88 / refW, h * 0.88 / refH);
    final ox = (w - refW * s) * 0.5;
    final oy = (h - refH * s) * 0.5 + h * 0.015;

    canvas.translate(ox, oy);
    canvas.scale(s, s);

    // 2. Soft warm sunlight glow around the sun.
    if (!muted) {
      final glowRect = Rect.fromCircle(center: _sunCenter, radius: 74.0);
      canvas.drawCircle(
        _sunCenter,
        74.0,
        Paint()
          ..shader = RadialGradient(
            colors: [
              AppTheme.sunriseYellow.withValues(alpha: 0.44),
              AppTheme.sunriseYellow.withValues(alpha: 0.14),
              Colors.transparent,
            ],
            stops: const [0.0, 0.52, 1.0],
          ).createShader(glowRect),
      );
    }

    // 3. Tilted dark-blue solar panel backing & light-sky trim.
    final panelColor = muted ? AppTheme.sageGrey : AppTheme.primaryDarkBlue;
    final panelPath = _buildQuad(_panelQuad);
    canvas.drawPath(
      panelPath,
      Paint()
        ..color = muted ? AppTheme.secondaryBlue : const Color(0xFF0B1E33)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      panelPath,
      Paint()
        ..color = muted ? AppTheme.sageGrey : AppTheme.lightSkyBlue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5.0
        ..strokeJoin = StrokeJoin.miter,
    );

    // 4. Six crisp rectangular solar cells (2 rows x 3 cols).
    for (final cell in _cells) {
      final cellPath = _buildQuad(cell);
      final bounds = cellPath.getBounds();
      canvas.drawPath(
        cellPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: muted
                ? [AppTheme.secondaryBlue, AppTheme.sageGrey]
                : [const Color(0xFF1F4D78), panelColor],
          ).createShader(bounds),
      );
      canvas.drawPath(
        cellPath,
        Paint()
          ..color = muted ? AppTheme.pureWhite : AppTheme.daylightBlue.withValues(alpha: 0.68)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeJoin = StrokeJoin.miter,
      );
    }

    // 5. Inverted-T support stand & horizontal base.
    final standPath = Path()
      ..moveTo(167.5, 202.0)
      ..lineTo(185.5, 202.0)
      ..lineTo(185.5, 234.0)
      ..lineTo(226.5, 234.0)
      ..lineTo(226.5, 247.0)
      ..lineTo(126.0, 247.0)
      ..lineTo(126.0, 234.0)
      ..lineTo(167.5, 234.0)
      ..close();
    canvas.drawPath(
      standPath,
      Paint()
        ..color = panelColor
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      standPath,
      Paint()
        ..color = muted ? AppTheme.sageGrey : AppTheme.lightSkyBlue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeJoin = StrokeJoin.miter,
    );

    // 6. Bright sunrise-yellow circular sun & 6 slender rays at upper-left.
    final sunColor = muted ? AppTheme.lightSkyBlue : AppTheme.sunriseYellow;
    final sunRect = Rect.fromCircle(center: _sunCenter, radius: _sunRadius);
    canvas.drawCircle(
      _sunCenter,
      _sunRadius,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.22, -0.22),
          colors: [
            muted ? AppTheme.sageGrey : const Color(0xFFFFEC8B),
            sunColor,
          ],
        ).createShader(sunRect),
    );
    canvas.drawCircle(
      _sunCenter,
      _sunRadius,
      Paint()
        ..color = muted ? AppTheme.sageGrey : AppTheme.secondaryBlue.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    final rayPaint = Paint()
      ..color = sunColor
      ..strokeWidth = 8.4
      ..strokeCap = StrokeCap.round;
    for (final (p1, p2) in _rays) {
      canvas.drawLine(p1, p2, rayPaint);
    }

    canvas.restore();

    // 7. Whisper-thin outer blue hairline around badge.
    canvas.drawRRect(
      rrect.deflate(math.max(0.5, w * 0.012)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, w * 0.016)
        ..color = muted ? AppTheme.sageGrey : AppTheme.secondaryBlue.withValues(alpha: 0.45),
    );
  }

  @override
  bool shouldRepaint(covariant _PristineBrandPainter oldDelegate) =>
      oldDelegate.muted != muted;
}
