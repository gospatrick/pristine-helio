import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'app_providers.dart';
import 'core/theme.dart';
import 'providers/customer_auth_provider.dart';
import 'providers/esp32_provider.dart';
import 'screens/customer_auth_gate.dart';
import 'screens/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final isMobile = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  if (isMobile) {
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);

    SystemChrome.setSystemUIOverlayStyle(
      const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.dark,
        systemNavigationBarColor: AppTheme.bgCard,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
    );
  }

  runApp(const AppProviders(child: PristineHelioApp()));
}

class _DesktopAndTouchScrollBehavior extends MaterialScrollBehavior {
  const _DesktopAndTouchScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.unknown,
      };
}

class PristineHelioApp extends StatelessWidget {
  final bool requireAuthGate;

  const PristineHelioApp({super.key, this.requireAuthGate = true});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Pristine',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _DesktopAndTouchScrollBehavior(),
      theme: AppTheme.theme,
      home: _StartupBrandGate(
        requireAuthGate: requireAuthGate,
        child: requireAuthGate ? const CustomerAuthGate() : const HomeShell(),
      ),
    );
  }
}

/// Animated startup splash screen that coordinates the 7-stage solar panel
/// entrance with ESP32 provider and authentication readiness before revealing
/// the application workspace or login gate.
class _StartupBrandGate extends StatefulWidget {
  static const Duration sequenceDuration = Duration(milliseconds: 2400);
  static const Duration fadeDuration = Duration(milliseconds: 420);

  final Widget child;
  final bool requireAuthGate;

  const _StartupBrandGate({
    required this.child,
    this.requireAuthGate = true,
  });

  @override
  State<_StartupBrandGate> createState() => _StartupBrandGateState();
}

class _StartupBrandGateState extends State<_StartupBrandGate>
    with TickerProviderStateMixin {
  late final AnimationController _sequenceController;
  late final AnimationController _loaderController;
  late final AnimationController _fadeController;

  late final Animation<double> _titleProgress;
  late final Animation<double> _subtitleProgress;
  late final Animation<double> _loaderOpacity;
  late final Animation<double> _fadeOutOpacity;

  bool _dependenciesBound = false;
  bool _animationDone = false;
  bool _esp32Ready = false;
  bool _authReady = false;
  bool _fadingOut = false;
  bool _dismissed = false;

  CustomerAuthProvider? _authProvider;
  StreamSubscription<CustomerAuthStatus>? _authSub;

  @override
  void initState() {
    super.initState();

    _sequenceController = AnimationController(
      vsync: this,
      duration: _StartupBrandGate.sequenceDuration,
    );
    _loaderController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _fadeController = AnimationController(
      vsync: this,
      duration: _StartupBrandGate.fadeDuration,
    );

    _titleProgress = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.78, 0.90, curve: Curves.easeOutCubic),
    );
    _subtitleProgress = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.84, 0.95, curve: Curves.easeOutCubic),
    );
    _loaderOpacity = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.90, 1.00, curve: Curves.easeOut),
    );
    _fadeOutOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeInOut),
    );

    _sequenceController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _animationDone = true;
        _maybeDismiss();
      }
    });

    _fadeController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _loaderController.stop();
        setState(() => _dismissed = true);
      }
    });

    _sequenceController.forward();
    _loaderController.repeat();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dependenciesBound) return;
    _dependenciesBound = true;

    try {
      final esp32 = context.read<Esp32Provider>();
      esp32.ready.then((_) {
        if (!mounted) return;
        _esp32Ready = true;
        _maybeDismiss();
      }, onError: (_) {
        if (!mounted) return;
        _esp32Ready = true;
        _maybeDismiss();
      });
    } catch (_) {
      _esp32Ready = true;
    }

    if (!widget.requireAuthGate) {
      _authReady = true;
    } else {
      try {
        final auth = context.read<CustomerAuthProvider>();
        _authProvider = auth;
        _authReady = auth.status != CustomerAuthStatus.initializing;
        auth.addListener(_onAuthChanged);
        _authSub = auth.authStateChanges.listen(_onAuthStatus);
      } catch (_) {
        _authReady = true;
      }
    }

    _maybeDismiss();
  }

  void _onAuthChanged() {
    final auth = _authProvider;
    if (auth == null || !mounted) return;
    _onAuthStatus(auth.status);
  }

  void _onAuthStatus(CustomerAuthStatus status) {
    if (!mounted || _authReady) return;
    if (status != CustomerAuthStatus.initializing) {
      _authReady = true;
      _maybeDismiss();
    }
  }

  void _maybeDismiss() {
    if (!mounted || _fadingOut || _dismissed) return;
    if (_animationDone && _esp32Ready && _authReady) {
      setState(() => _fadingOut = true);
      _fadeController.forward();
    }
  }

  @override
  void dispose() {
    _authProvider?.removeListener(_onAuthChanged);
    _authSub?.cancel();
    _sequenceController.dispose();
    _loaderController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return widget.child;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        FadeTransition(
          opacity: _fadeOutOpacity,
          child: AbsorbPointer(
            absorbing: !_fadingOut,
            child: ColoredBox(
              key: const Key('startup_solar_splash'),
              color: AppTheme.bgDeep,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
                    return const SizedBox.shrink();
                  }

                  final isCompact = constraints.maxWidth < 420;
                  final canvasSize = isCompact
                      ? const Size(210, 144)
                      : const Size(240, 164);

                  return SafeArea(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 20 : 32,
                          vertical: 20,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              AnimatedBuilder(
                                animation: _sequenceController,
                                builder: (context, _) {
                                  return CustomPaint(
                                    key: const Key('solar_splash_illustration'),
                                    size: canvasSize,
                                    painter: _SolarSplashPainter(
                                      progress: _sequenceController.value,
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(height: 22),
                              AnimatedBuilder(
                                animation: _titleProgress,
                                builder: (context, child) {
                                  final t = _titleProgress.value;
                                  return Opacity(
                                    opacity: t,
                                    child: Transform.translate(
                                      offset: Offset(0, 8 * (1 - t)),
                                      child: child,
                                    ),
                                  );
                                },
                                child: Text(
                                  'Pristine',
                                  key: const Key('splash_brand_title'),
                                  style: TextStyle(
                                    fontSize: isCompact ? 28 : 32,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.textPrimary,
                                    letterSpacing: 0.6,
                                    height: 1.1,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              AnimatedBuilder(
                                animation: _subtitleProgress,
                                builder: (context, child) {
                                  final t = _subtitleProgress.value;
                                  return Opacity(
                                    opacity: t,
                                    child: Transform.translate(
                                      offset: Offset(0, 6 * (1 - t)),
                                      child: child,
                                    ),
                                  );
                                },
                                child: const Text(
                                  'Solar Monitoring & Maintenance',
                                  key: Key('splash_brand_subtitle'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppTheme.textSecond,
                                    letterSpacing: 0.3,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 26),
                              AnimatedBuilder(
                                animation: Listenable.merge([
                                  _loaderOpacity,
                                  _loaderController,
                                ]),
                                builder: (context, _) {
                                  return Opacity(
                                    opacity: _loaderOpacity.value,
                                    child: _SolarLoadingBar(
                                      key: const Key('splash_loading_indicator'),
                                      width: isCompact ? 148 : 164,
                                      progress: _loaderController.value,
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Sleek horizontal loading bar rendered beneath the Pristine brand subtitle.
class _SolarLoadingBar extends StatelessWidget {
  final double width;
  final double progress;

  const _SolarLoadingBar({
    super.key,
    required this.width,
    required this.progress,
  });

  @override
  Widget build(BuildContext context) {
    const height = 3.5;
    final segmentWidth = width * 0.34;
    final travel = width + segmentWidth;
    final startX = (progress * travel) - segmentWidth;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppTheme.warmBeige.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(height),
        border: Border.all(
          color: AppTheme.sageGrey.withValues(alpha: 0.35),
          width: 0.5,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height),
        child: Stack(
          children: [
            Positioned(
              left: startX,
              top: 0,
              bottom: 0,
              width: segmentWidth,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(height),
                  gradient: const LinearGradient(
                    colors: [
                      AppTheme.deepBurgundy,
                      Color(0xFF7A1815),
                      AppTheme.deepBurgundy,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Paints the Pristine solar illustration in strict sequence:
/// 1. Sun at the top-left corner of the panel (`0.00 -> 0.16`)
/// 2. Rectangular solar panel frame drawn progressively (`0.15 -> 0.34`)
/// 3. 12 photovoltaic cells (3x4) appearing one by one (`0.33 -> 0.68`)
/// 4. Subtle sunlight rays travelling toward the panel + sheen (`0.65 -> 0.85`)
class _SolarSplashPainter extends CustomPainter {
  final double progress;

  static const int _rows = 3;
  static const int _cols = 4;
  static const int _cellCount = _rows * _cols;

  const _SolarSplashPainter({required this.progress});

  double _interval(double start, double end, [Curve curve = Curves.linear]) {
    if (progress <= start) return 0.0;
    if (progress >= end) return 1.0;
    final raw = (progress - start) / (end - start);
    return curve.transform(raw.clamp(0.0, 1.0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final sunCenter = Offset(w * 0.17, h * 0.22);
    final sunRadius = w * 0.082;
    final panelRect = Rect.fromLTRB(w * 0.24, h * 0.28, w * 0.94, h * 0.92);
    final panelRadius = Radius.circular(w * 0.036);
    final panelRRect = RRect.fromRectAndRadius(panelRect, panelRadius);

    // ── Stage 2: Solar panel frame & shadow (`0.15 -> 0.34`) ───────────────
    final frameT = _interval(0.15, 0.34, Curves.easeInOutCubic);
    final backingT = _interval(0.26, 0.38, Curves.easeOut);
    if (frameT > 0) {
      if (backingT > 0) {
        final shadowPaint = Paint()
          ..color = AppTheme.deepBurgundy.withValues(alpha: 0.14 * backingT)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
        canvas.drawRRect(panelRRect.shift(const Offset(0, 5)), shadowPaint);

        final backingPaint = Paint()
          ..color = AppTheme.warmBeige.withValues(alpha: 0.95 * backingT)
          ..style = PaintingStyle.fill;
        canvas.drawRRect(panelRRect.deflate(2.0), backingPaint);

        final innerBezelPaint = Paint()
          ..color = AppTheme.sageGrey.withValues(alpha: 0.72 * backingT)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            panelRect.deflate(5.0),
            Radius.circular(math.max(2.0, w * 0.022)),
          ),
          innerBezelPaint,
        );
      }

      final framePath = Path()..addRRect(panelRRect);
      final framePaint = Paint()
        ..color = AppTheme.deepBurgundy
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      for (final metric in framePath.computeMetrics()) {
        if (metric.length > 0) {
          final drawn = metric.extractPath(0, metric.length * frameT);
          canvas.drawPath(drawn, framePaint);
        }
      }
    }

    // ── Stage 3: 12 photovoltaic cells one by one (`0.33 -> 0.68`) ─────────
    final gridRect = panelRect.deflate(8.5);
    final gap = w * 0.016;
    final cellW = (gridRect.width - gap * (_cols - 1)) / _cols;
    final cellH = (gridRect.height - gap * (_rows - 1)) / _rows;

    for (var i = 0; i < _cellCount; i++) {
      final start = 0.33 + i * 0.024;
      final end = (start + 0.085).clamp(0.0, 1.0);
      final cellT = _interval(start, end, Curves.easeOutCubic);
      if (cellT <= 0) continue;

      final row = i ~/ _cols;
      final col = i % _cols;
      final left = gridRect.left + col * (cellW + gap);
      final top = gridRect.top + row * (cellH + gap);
      final fullCell = Rect.fromLTWH(left, top, cellW, cellH);

      final scale = 0.78 + 0.22 * cellT;
      final scaledCell = Rect.fromCenter(
        center: fullCell.center,
        width: fullCell.width * scale,
        height: fullCell.height * scale,
      );
      final cellRRect = RRect.fromRectAndRadius(
        scaledCell,
        const Radius.circular(2.6),
      );

      final cellPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFF72120F).withValues(alpha: cellT),
            AppTheme.deepBurgundy.withValues(alpha: cellT),
          ],
        ).createShader(scaledCell);
      canvas.drawRRect(cellRRect, cellPaint);

      // Subtle warm beige top-left highlight & sage grey collector hairline.
      final edgeHighlight = Paint()
        ..color = AppTheme.warmBeige.withValues(alpha: 0.22 * cellT)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75;
      canvas.drawLine(
        Offset(scaledCell.left + 2, scaledCell.top + 1.2),
        Offset(scaledCell.right - 2, scaledCell.top + 1.2),
        edgeHighlight,
      );

      final busbarPaint = Paint()
        ..color = AppTheme.sageGrey.withValues(alpha: 0.34 * cellT)
        ..strokeWidth = 0.65;
      final midX = scaledCell.center.dx;
      canvas.drawLine(
        Offset(midX, scaledCell.top + 2),
        Offset(midX, scaledCell.bottom - 2),
        busbarPaint,
      );
    }

    // ── Stage 4: Travelling sunlight rays & diagonal panel sheen (`0.65 -> 0.85`)
    final rayT = _interval(0.65, 0.85, Curves.easeInOutCubic);
    if (rayT > 0 && rayT < 1.0) {
      // Subtle diagonal sheen across completed PV cells.
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(
        gridRect,
        Radius.circular(math.max(2.0, w * 0.018)),
      ));
      final sheenX = gridRect.left - gridRect.height +
          (gridRect.width + gridRect.height * 2) * rayT;
      final sheenW = gridRect.width * 0.24;
      final sheenRect = Rect.fromLTRB(
        sheenX - sheenW,
        gridRect.top - 10,
        sheenX + sheenW,
        gridRect.bottom + 10,
      );
      final sheenPath = Path()
        ..moveTo(sheenX - sheenW * 0.4, gridRect.top)
        ..lineTo(sheenX + sheenW * 0.5, gridRect.top)
        ..lineTo(sheenX - sheenW * 0.1, gridRect.bottom)
        ..lineTo(sheenX - sheenW, gridRect.bottom)
        ..close();
      final sheenAlpha = math.sin(rayT * math.pi) * 0.28;
      canvas.drawPath(
        sheenPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              AppTheme.warmBeige.withValues(alpha: 0.0),
              AppTheme.warmBeige.withValues(alpha: sheenAlpha),
              AppTheme.warmBeige.withValues(alpha: 0.0),
            ],
          ).createShader(sheenRect),
      );
      canvas.restore();
    }

    if (rayT > 0) {
      final dir = const Offset(0.76, 0.65);
      final len = math.sqrt(dir.dx * dir.dx + dir.dy * dir.dy);
      final ux = dir.dx / len;
      final uy = dir.dy / len;
      final px = -uy;
      final py = ux;

      for (var r = -1; r <= 1; r++) {
        final offsetPerp = Offset(px * (r * 9.0), py * (r * 9.0));
        final start = sunCenter +
            Offset(ux * (sunRadius + 6), uy * (sunRadius + 6)) +
            offsetPerp;
        final totalLength = w * 0.34;
        final end = start + Offset(ux * totalLength, uy * totalLength);

        final head = (rayT * 1.15).clamp(0.0, 1.0);
        final tail = (head - 0.38).clamp(0.0, 1.0);
        final segStart = Offset.lerp(start, end, tail)!;
        final segEnd = Offset.lerp(start, end, head)!;
        final fade = rayT < 0.85 ? 1.0 : (1.0 - (rayT - 0.85) / 0.15);

        final travelPaint = Paint()
          ..strokeWidth = r == 0 ? 2.1 : 1.5
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppTheme.warmBeige.withValues(alpha: 0.0),
              AppTheme.warmBeige.withValues(alpha: 0.92 * fade),
              AppTheme.deepBurgundy.withValues(alpha: 0.38 * fade),
            ],
          ).createShader(Rect.fromPoints(segStart, segEnd));
        canvas.drawLine(segStart, segEnd, travelPaint);
      }
    }

    // ── Stage 1: Sun at top-left corner of the panel (`0.00 -> 0.16`) ──────
    final sunScaleT = _interval(0.0, 0.16, Curves.easeOutBack);
    final sunOpacityT = _interval(0.0, 0.12, Curves.easeOut);
    if (sunOpacityT > 0) {
      final r = sunRadius * (0.4 + 0.6 * sunScaleT);

      // Ambient warm beige halo.
      final haloPaint = Paint()
        ..color = AppTheme.warmBeige.withValues(alpha: 0.36 * sunOpacityT)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(sunCenter, r * 1.58, haloPaint);

      // 8 clean geometric rays.
      final rayReach = (0.25 + 0.75 * sunScaleT);
      final innerRay = r * 1.24;
      final outerRay = r * (1.24 + 0.50 * rayReach);
      for (var k = 0; k < 8; k++) {
        final angle = (k * math.pi) / 4.0;
        final isPrimary = k.isEven;
        final rayPaint = Paint()
          ..color = (isPrimary ? AppTheme.deepBurgundy : AppTheme.sageGrey)
              .withValues(alpha: (isPrimary ? 0.85 : 0.75) * sunOpacityT)
          ..strokeWidth = isPrimary ? 2.1 : 1.5
          ..strokeCap = StrokeCap.round;
        final p1 = Offset(
          sunCenter.dx + math.cos(angle) * innerRay,
          sunCenter.dy + math.sin(angle) * innerRay,
        );
        final p2 = Offset(
          sunCenter.dx + math.cos(angle) * outerRay,
          sunCenter.dy + math.sin(angle) * outerRay,
        );
        canvas.drawLine(p1, p2, rayPaint);
      }

      // Warm beige sun disc with crisp deep burgundy rim.
      final discPaint = Paint()
        ..color = AppTheme.warmBeige.withValues(alpha: sunOpacityT)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(sunCenter, r, discPaint);

      final ringPaint = Paint()
        ..color = AppTheme.deepBurgundy.withValues(alpha: sunOpacityT)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4;
      canvas.drawCircle(sunCenter, r, ringPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SolarSplashPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
