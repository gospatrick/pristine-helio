import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Lightweight 2D vector animation of a friendly solar service technician
/// walking horizontally past a small solar panel.
///
/// Respects system reduced-motion settings via
/// [MediaQuery.maybeDisableAnimationsOf] and occupies a fixed height so it
/// never causes layout shifts or blocks dashboard cards.
class ServiceTechnicianBanner extends StatefulWidget {
  const ServiceTechnicianBanner({super.key});

  @override
  State<ServiceTechnicianBanner> createState() =>
      _ServiceTechnicianBannerState();
}

class _ServiceTechnicianBannerState extends State<ServiceTechnicianBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    )..repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disableAnimations) {
      if (_controller.isAnimating) {
        _controller.stop();
        _controller.value = 0.25;
      }
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      label: 'Solar panel care tip animation showing a walking technician',
      child: Container(
        key: const Key('service_technician_banner'),
        width: double.infinity,
        height: 76,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [
              AppTheme.veryLightSky,
              Color(0xFFD6EEF9),
              AppTheme.veryLightSky,
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.lightSkyBlue),
        ),
        clipBehavior: Clip.antiAlias,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return CustomPaint(
              painter: _TechnicianWalkerPainter(
                progress: reducedMotion ? 0.28 : _controller.value,
                walkPhase: reducedMotion ? 0.0 : _controller.value * 14 * math.pi,
              ),
              child: const SizedBox.expand(),
            );
          },
        ),
      ),
    );
  }
}

class _TechnicianWalkerPainter extends CustomPainter {
  final double progress;
  final double walkPhase;

  const _TechnicianWalkerPainter({
    required this.progress,
    required this.walkPhase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final groundY = size.height - 13.0;

    // Subtle distant sun disc in upper-left corner
    final sunGlow = Paint()
      ..color = AppTheme.sunriseYellow.withValues(alpha: 0.22);
    canvas.drawCircle(const Offset(34, 22), 18, sunGlow);
    final sunCore = Paint()..color = AppTheme.sunriseYellow;
    canvas.drawCircle(const Offset(34, 22), 9, sunCore);

    // Gentle cloud silhouettes
    final cloudPaint = Paint()
      ..color = AppTheme.pureWhite.withValues(alpha: 0.85);
    _drawMiniCloud(canvas, Offset(size.width * 0.28, 22), 1.0, cloudPaint);
    _drawMiniCloud(canvas, Offset(size.width * 0.66, 18), 0.8, cloudPaint);

    // Ground strip
    final groundPaint = Paint()
      ..color = AppTheme.lightSkyBlue.withValues(alpha: 0.65);
    canvas.drawRect(
      Rect.fromLTWH(0, groundY, size.width, size.height - groundY),
      groundPaint,
    );
    final groundLine = Paint()
      ..color = AppTheme.secondaryBlue.withValues(alpha: 0.35)
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(0, groundY),
      Offset(size.width, groundY),
      groundLine,
    );

    // Small tilted 6-cell solar panel on the right side
    final panelAnchorX = (size.width - 78.0).clamp(110.0, size.width - 52.0);
    _drawSolarPanel(canvas, panelAnchorX, groundY);

    // Subtle friendly caption on the far left (only when wide enough)
    if (size.width >= 300) {
      final tp = TextPainter(
        text: const TextSpan(
          text: 'Regular checks keep panels bright',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppTheme.secondaryBlue,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width * 0.45);
      tp.paint(canvas, Offset(54, 14));
    }

    // Horizontal travel bounds so technician never overlaps the panel
    final minX = 36.0;
    final maxX = math.max(minX + 10.0, panelAnchorX - 42.0);
    final walkerX = minX + (maxX - minX) * progress;

    // Gentle vertical bob tied to stride cycle
    final bob = -math.sin(walkPhase).abs() * 2.2;
    _drawTechnician(canvas, Offset(walkerX, groundY + bob), walkPhase);
  }

  void _drawMiniCloud(Canvas canvas, Offset center, double scale, Paint paint) {
    canvas.drawCircle(center, 7 * scale, paint);
    canvas.drawCircle(center + Offset(8 * scale, 1 * scale), 5.5 * scale, paint);
    canvas.drawCircle(center + Offset(-7 * scale, 2 * scale), 5 * scale, paint);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: center + Offset(0.5 * scale, 3.5 * scale),
          width: 22 * scale,
          height: 7 * scale,
        ),
        Radius.circular(4 * scale),
      ),
      paint,
    );
  }

  void _drawSolarPanel(Canvas canvas, double centerX, double groundY) {
    final standPaint = Paint()
      ..color = AppTheme.secondaryBlue
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;

    // Vertical support stand & horizontal base
    canvas.drawLine(
      Offset(centerX, groundY - 22),
      Offset(centerX, groundY - 1),
      standPaint,
    );
    canvas.drawLine(
      Offset(centerX - 13, groundY - 1),
      Offset(centerX + 13, groundY - 1),
      standPaint,
    );

    // Tilted rectangular panel (2 rows x 3 cols)
    final path = Path()
      ..moveTo(centerX - 18, groundY - 38)
      ..lineTo(centerX + 20, groundY - 40)
      ..lineTo(centerX + 26, groundY - 20)
      ..lineTo(centerX - 24, groundY - 20)
      ..close();

    canvas.drawPath(path, Paint()..color = AppTheme.primaryDarkBlue);
    canvas.drawPath(
      path,
      Paint()
        ..color = AppTheme.lightSkyBlue
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    // Subtle cell dividers (2 rows x 3 columns)
    final gridPaint = Paint()
      ..color = AppTheme.daylightBlue.withValues(alpha: 0.75)
      ..strokeWidth = 1.0;

    // Horizontal middle line
    canvas.drawLine(
      Offset(centerX - 21, groundY - 29.5),
      Offset(centerX + 23, groundY - 30),
      gridPaint,
    );
    // Two vertical column lines
    canvas.drawLine(
      Offset(centerX - 5.5, groundY - 38.6),
      Offset(centerX - 7.5, groundY - 20),
      gridPaint,
    );
    canvas.drawLine(
      Offset(centerX + 7.5, groundY - 39.3),
      Offset(centerX + 9.2, groundY - 20),
      gridPaint,
    );
  }

  void _drawTechnician(Canvas canvas, Offset footPos, double phase) {
    final swing = math.sin(phase) * 0.55;
    final legLen = 15.0;
    final hipY = footPos.dy - legLen;
    final hip = Offset(footPos.dx, hipY);
    final shoulder = Offset(footPos.dx, hipY - 14.0);
    final headCenter = Offset(footPos.dx + 0.5, hipY - 21.5);

    // Soft ground shadow beneath boots
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(footPos.dx, footPos.dy + 1.5),
        width: 22,
        height: 4.5,
      ),
      Paint()..color = AppTheme.primaryDarkBlue.withValues(alpha: 0.14),
    );

    final legPaint = Paint()
      ..color = AppTheme.secondaryBlue
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;
    final bootPaint = Paint()
      ..color = AppTheme.primaryDarkBlue
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    // Back leg
    final backFoot = Offset(
      hip.dx + math.sin(-swing) * legLen,
      hip.dy + math.cos(-swing) * legLen,
    );
    canvas.drawLine(hip, backFoot, legPaint);
    canvas.drawLine(backFoot, backFoot + const Offset(3.5, 0), bootPaint);

    // Back arm
    final backArmPaint = Paint()
      ..color = AppTheme.secondaryBlue
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    final backHand = Offset(
      shoulder.dx + math.sin(swing) * 11.0,
      shoulder.dy + math.cos(swing) * 11.0,
    );
    canvas.drawLine(shoulder, backHand, backArmPaint);

    // Front leg
    final frontFoot = Offset(
      hip.dx + math.sin(swing) * legLen,
      hip.dy + math.cos(swing) * legLen,
    );
    canvas.drawLine(hip, frontFoot, legPaint);
    canvas.drawLine(frontFoot, frontFoot + const Offset(3.5, 0), bootPaint);

    // Torso (dark-blue work shirt)
    final torsoRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(footPos.dx, hipY - 7.5),
        width: 11.0,
        height: 15.5,
      ),
      const Radius.circular(4.5),
    );
    canvas.drawRRect(torsoRect, Paint()..color = AppTheme.primaryDarkBlue);

    // Subtle yellow safety stripe on shirt
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(footPos.dx, hipY - 5.0),
        width: 10.6,
        height: 2.3,
      ),
      Paint()..color = AppTheme.sunriseYellow,
    );

    // Head
    canvas.drawCircle(
      headCenter,
      5.2,
      Paint()..color = const Color(0xFFF3CFAF),
    );

    // Sunrise-yellow hard hat
    final hatRect = Rect.fromCenter(
      center: headCenter + const Offset(0, -1.8),
      width: 12.2,
      height: 10.0,
    );
    canvas.drawArc(
      hatRect,
      math.pi,
      math.pi,
      true,
      Paint()..color = AppTheme.sunriseYellow,
    );
    // Hat brim
    canvas.drawLine(
      headCenter + const Offset(-6.8, -1.8),
      headCenter + const Offset(7.2, -1.8),
      Paint()
        ..color = AppTheme.sunriseYellow
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // Front arm holding a cleaning brush / squeegee
    final frontHand = Offset(
      shoulder.dx + math.sin(-swing) * 11.0 + 1.0,
      shoulder.dy + math.cos(-swing) * 11.0,
    );
    canvas.drawLine(
      shoulder,
      frontHand,
      Paint()
        ..color = AppTheme.primaryDarkBlue
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round,
    );
    // Squeegee handle & head
    final handleTop = frontHand + const Offset(9.0, -7.5);
    canvas.drawLine(
      frontHand,
      handleTop,
      Paint()
        ..color = AppTheme.sageGrey
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      handleTop + const Offset(-2.5, -3.5),
      handleTop + const Offset(3.5, 3.0),
      Paint()
        ..color = AppTheme.daylightBlue
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _TechnicianWalkerPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.walkPhase != walkPhase;
  }
}
