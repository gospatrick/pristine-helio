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
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: AppTheme.primaryDarkBlue,
        systemNavigationBarIconBrightness: Brightness.light,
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

/// Animated startup splash screen presenting a complete 5-second cinematic
/// sunrise sequence ending in a permanently colourful daylight state:
///   1. Deep navy night background (#071426).
///   2. Bright sunrise-yellow sun (#FFD43B) rises with 6 rays.
///   3. Sky transitions into clear daylight blue (#87CEEB/#B8E3F5/#EAF7FF).
///   4. Six rich dark-blue (#102A43) rectangular solar cells pop up individually.
///   5. Panel frame, stand, and base illuminate with crisp sky-blue edge highlights.
///   6. Controlled sunlit reflections sweep across the panel.
///   7. Thin blue-and-sky outer border and outlined PRISTINE wordmark reveal.
///   8. All elements settle into their final vivid colours.
///   9. Freeze the completed logo and colourful daylight sky (500 ms).
///  10. Slide the entire completed logo downward as one unified object.
class _StartupBrandGate extends StatefulWidget {
  static const Duration sequenceDuration = Duration(milliseconds: 5000);
  static const Duration freezeDuration = Duration(milliseconds: 500);
  static const Duration exitSlideDuration = Duration(milliseconds: 700);
  static const Duration initFailSafeTimeout = Duration(seconds: 9);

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
  late final AnimationController _exitController;

  late final List<Animation<double>> _cellMoveAnimations;
  late final List<Animation<double>> _cellScaleAnimations;
  late final Animation<double> _titleProgress;
  late final Animation<double> _subtitleProgress;
  late final Animation<double> _loaderOpacity;

  late final Animation<double> _exitSlideCurve;
  late final Animation<double> _exitBgOpacity;

  bool _dependenciesBound = false;
  bool _animationDone = false;
  bool _freezeElapsed = false;
  bool _esp32Ready = false;
  bool _authReady = false;
  bool _exiting = false;
  bool _dismissed = false;

  CustomerAuthProvider? _authProvider;
  StreamSubscription<CustomerAuthStatus>? _authSub;
  Timer? _initTimeoutTimer;
  Timer? _freezeTimer;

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
    _exitController = AnimationController(
      vsync: this,
      duration: _StartupBrandGate.exitSlideDuration,
    );

    // Staggered one-by-one pop-up animations for the 6 solar cells (1.5–3.2 s).
    _cellMoveAnimations = List<Animation<double>>.generate(6, (i) {
      final start = 0.30 + i * 0.048;
      final end = (start + 0.095).clamp(0.0, 1.0);
      return CurvedAnimation(
        parent: _sequenceController,
        curve: Interval(start, end, curve: Curves.easeOutCubic),
      );
    });
    _cellScaleAnimations = List<Animation<double>>.generate(6, (i) {
      final start = 0.30 + i * 0.048;
      final end = (start + 0.095).clamp(0.0, 1.0);
      return Tween<double>(begin: 0.72, end: 1.0).animate(
        CurvedAnimation(
          parent: _sequenceController,
          curve: Interval(
            start,
            end,
            curve: const Cubic(0.22, 1.12, 0.36, 1.0),
          ),
        ),
      );
    });

    // Final wordmark, subtitle, and loader reveal (4.0–4.8 s).
    _titleProgress = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.80, 0.94, curve: Curves.easeOutCubic),
    );
    _subtitleProgress = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.84, 0.96, curve: Curves.easeOutCubic),
    );
    _loaderOpacity = CurvedAnimation(
      parent: _sequenceController,
      curve: const Interval(0.86, 0.96, curve: Curves.easeOut),
    );

    // Unified slide-down exit: logo slides completely off at full colour, then
    // the daylight sky fades out smoothly to reveal the underlying screen.
    _exitSlideCurve = CurvedAnimation(
      parent: _exitController,
      curve: const Interval(0.00, 0.80, curve: Curves.easeInOutCubic),
    );
    _exitBgOpacity = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _exitController,
        curve: const Interval(0.74, 1.00, curve: Curves.easeInOutCubic),
      ),
    );

    _sequenceController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _animationDone = true;
        // Hold naturally at 1.0 (never reset or stop early). Keep the loading
        // indicator moving during the freeze / any remaining init wait.
        _freezeTimer?.cancel();
        _freezeTimer = Timer(_StartupBrandGate.freezeDuration, () {
          if (!mounted || _dismissed) return;
          _freezeElapsed = true;
          _maybeStartExit();
        });
      }
    });

    _exitController.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        _loaderController.stop();
        setState(() => _dismissed = true);
      }
    });

    // Fail-safe timeout prevents indefinite waiting if an init service stalls.
    _initTimeoutTimer = Timer(_StartupBrandGate.initFailSafeTimeout, () {
      if (!mounted || _dismissed) return;
      _esp32Ready = true;
      _authReady = true;
      _maybeStartExit();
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
        _maybeStartExit();
      }, onError: (_) {
        if (!mounted) return;
        _esp32Ready = true;
        _maybeStartExit();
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

    _maybeStartExit();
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
      _maybeStartExit();
    }
  }

  void _maybeStartExit() {
    if (!mounted || _exiting || _dismissed) return;
    if (_animationDone && _freezeElapsed && _esp32Ready && _authReady) {
      _initTimeoutTimer?.cancel();
      _freezeTimer?.cancel();
      _loaderController.stop();
      setState(() => _exiting = true);
      _exitController.forward();
    }
  }

  @override
  void dispose() {
    _initTimeoutTimer?.cancel();
    _freezeTimer?.cancel();
    _authProvider?.removeListener(_onAuthChanged);
    _authSub?.cancel();
    _sequenceController.dispose();
    _loaderController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return widget.child;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AbsorbPointer(
          absorbing: !_exiting,
          child: Stack(
            key: const Key('startup_solar_splash'),
            fit: StackFit.expand,
            children: [
              // Atmospheric sunrise backdrop fading naturally during exit slide.
              FadeTransition(
                opacity: _exitBgOpacity,
                child: AnimatedBuilder(
                  animation: _sequenceController,
                  builder: (context, _) {
                    return CustomPaint(
                      painter: _SunriseBackgroundPainter(
                        progress: _sequenceController.value,
                      ),
                      child: const SizedBox.expand(),
                    );
                  },
                ),
              ),
              // Unified completed logo group: freezes, then slides down as ONE object.
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
                    return const SizedBox.shrink();
                  }

                  final isCompact = constraints.maxWidth < 420;
                  final canvasSize = isCompact
                      ? const Size(248, 200)
                      : const Size(292, 236);
                  final logoScale = math.min(
                    canvasSize.width / _SolarSplashPainter._refW,
                    canvasSize.height / _SolarSplashPainter._refH,
                  );
                  // Center PRISTINE directly beneath the panel & support stand (x=176.25).
                  final wordmarkShiftX = 16.25 * logoScale;

                  return SafeArea(
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 20 : 32,
                          vertical: 20,
                        ),
                        child: AnimatedBuilder(
                          animation: _exitController,
                          builder: (context, child) {
                            return Transform.translate(
                              offset: Offset(
                                0,
                                constraints.maxHeight *
                                    0.95 *
                                    _exitSlideCurve.value,
                              ),
                              child: child,
                            );
                          },
                          child: KeyedSubtree(
                            key: const Key('splash_unified_logo_group'),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  AnimatedBuilder(
                                    animation: _sequenceController,
                                    builder: (context, _) {
                                      return CustomPaint(
                                        key: const Key(
                                          'solar_splash_illustration',
                                        ),
                                        size: canvasSize,
                                        painter: _SolarSplashPainter(
                                          progress: _sequenceController.value,
                                          cellMoveValues: _cellMoveAnimations
                                              .map((a) => a.value)
                                              .toList(growable: false),
                                          cellScaleValues: _cellScaleAnimations
                                              .map((a) => a.value)
                                              .toList(growable: false),
                                        ),
                                      );
                                    },
                                  ),
                                  const SizedBox(height: 14),
                                  AnimatedBuilder(
                                    animation: _titleProgress,
                                    builder: (context, child) {
                                      final t = _titleProgress.value;
                                      return Opacity(
                                        opacity: t,
                                        child: Transform.translate(
                                          offset: Offset(
                                            wordmarkShiftX,
                                            10 * (1 - t),
                                          ),
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: Text(
                                      'PRISTINE',
                                      key: const Key('splash_brand_title'),
                                      style: TextStyle(
                                        fontSize: isCompact ? 27 : 31,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 2.2,
                                        height: 1.1,
                                        decoration: TextDecoration.none,
                                        foreground: Paint()
                                          ..style = PaintingStyle.stroke
                                          ..strokeWidth = 1.85
                                          ..strokeJoin = StrokeJoin.miter
                                          ..color = AppTheme.primaryDarkBlue,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  AnimatedBuilder(
                                    animation: _subtitleProgress,
                                    builder: (context, child) {
                                      final t = _subtitleProgress.value;
                                      return Opacity(
                                        opacity: t,
                                        child: Transform.translate(
                                          offset: Offset(
                                            wordmarkShiftX,
                                            6 * (1 - t),
                                          ),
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
                                        fontWeight: FontWeight.w600,
                                        color: AppTheme.secondaryBlue,
                                        letterSpacing: 0.3,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 22),
                                  AnimatedBuilder(
                                    animation: Listenable.merge([
                                      _loaderOpacity,
                                      _loaderController,
                                    ]),
                                    builder: (context, _) {
                                      return Opacity(
                                        opacity: _loaderOpacity.value,
                                        child: Transform.translate(
                                          offset: Offset(wordmarkShiftX, 0),
                                          child: _SolarLoadingBar(
                                            key: const Key(
                                              'splash_loading_indicator',
                                            ),
                                            width: isCompact ? 148 : 164,
                                            progress: _loaderController.value,
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Atmospheric 5-second sunrise background transitioning permanently into a
/// clear daylight sky:
///   Deep Navy (#071426) -> Twilight Blue (#102A43 -> #34516D) ->
///   Daylight Sky (#87CEEB -> #B8E3F5 -> #EAF7FF) with a localized sun glow.
class _SunriseBackgroundPainter extends CustomPainter {
  final double progress;

  static const Color _nightTop = Color(0xFF071426);
  static const Color _nightBottom = Color(0xFF0A1D35);
  static const Color _twilightTop = AppTheme.primaryDarkBlue;
  static const Color _twilightMid = Color(0xFF1E3F60);
  static const Color _twilightBottom = AppTheme.secondaryBlue;
  // Final daylight sky gradient held permanently after completion.
  static const Color _dayTop = AppTheme.daylightBlue;
  static const Color _dayMid = AppTheme.lightSkyBlue;
  static const Color _dayBottom = AppTheme.veryLightSky;
  static const Color _sunYellow = AppTheme.sunriseYellow;
  static const Color _sunGlowSoft = Color(0xFFFFF4B8);

  const _SunriseBackgroundPainter({required this.progress});

  double _interval(double start, double end, [Curve curve = Curves.easeInOut]) {
    if (progress <= start) return 0.0;
    if (progress >= end) return 1.0;
    return curve.transform(((progress - start) / (end - start)).clamp(0.0, 1.0));
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final rect = Offset.zero & size;
    final tNightToTwilight = _interval(0.12, 0.30); // 0.6–1.5 s
    final tTwilightToDay = _interval(0.26, 0.62); // 1.3–3.1 s

    Color top = Color.lerp(_nightTop, _twilightTop, tNightToTwilight)!;
    Color mid = Color.lerp(_nightTop, _twilightMid, tNightToTwilight)!;
    Color bot = Color.lerp(_nightBottom, _twilightBottom, tNightToTwilight)!;

    top = Color.lerp(top, _dayTop, tTwilightToDay)!;
    mid = Color.lerp(mid, _dayMid, tTwilightToDay)!;
    bot = Color.lerp(bot, _dayBottom, tTwilightToDay)!;

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, mid, bot],
          stops: const [0.0, 0.54, 1.0],
        ).createShader(rect),
    );

    // Localized warm sunlight glow around the sun (keeps the surrounding sky
    // pure clear daylight blue without turning muddy or greenish).
    final sunGlowT = _interval(0.12, 0.60, Curves.easeOutCubic);
    if (sunGlowT > 0.001) {
      final glowCenter = Offset(size.width * 0.43, size.height * 0.37);
      final glowRadius = math.min(size.width, size.height) * 0.34;
      canvas.drawCircle(
        glowCenter,
        glowRadius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              _sunGlowSoft.withValues(alpha: 0.26 * sunGlowT),
              _sunYellow.withValues(alpha: 0.08 * sunGlowT),
              Colors.transparent,
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(
            Rect.fromCircle(center: glowCenter, radius: glowRadius),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SunriseBackgroundPainter oldDelegate) =>
      oldDelegate.progress != progress;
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
        color: Colors.white.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(height),
        border: Border.all(
          color: AppTheme.secondaryBlue.withValues(alpha: 0.28),
          width: 0.6,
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
                      AppTheme.primaryDarkBlue,
                      AppTheme.secondaryBlue,
                      AppTheme.sunriseYellow,
                      AppTheme.secondaryBlue,
                      AppTheme.primaryDarkBlue,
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

/// Paints the premium 5-second PRISTINE solar logo sunrise assembly:
/// - Reference space: 320 x 256 (upper-left sun with 6 slender outlined capsule
///   rays, unified tilted rectangular solar panel with 2x3 sharp rectangular
///   cells, vertical support stand with horizontal base, and a thin blue-and-
///   sky outer logo border).
///
/// 0.0–0.7 s (`0.00–0.14`): Quiet deep-navy tilted panel chassis & shadow.
/// 0.7–1.5 s (`0.14–0.30`): Rising sunrise-yellow sun and 6 slender rays appear.
/// 1.5–3.2 s (`0.30–0.64`): Six rectangular glass cells pop up one by one.
/// 3.2–4.2 s (`0.64–0.84`): Illumination, sunlit reflections, stand & base.
/// 4.2–5.0 s (`0.84–1.00`): Clean outer border, specular gleam & soft glow.
class _SolarSplashPainter extends CustomPainter {
  final double progress;
  final List<double> cellMoveValues;
  final List<double> cellScaleValues;

  static const double _refW = 320.0;
  static const double _refH = 256.0;

  static const Offset _sunCenter = Offset(102.5, 67.0);
  static const double _sunRadius = 32.0;
  // Exact arc from bottom-left Cell 1 join (98.29, 98.72) clockwise over
  // upper-left to top-edge Cell 1 join (133.06, 76.50).
  static const double _sunArcStart = 1.7027;
  static const double _sunArcSweep = 4.8819;
  static const double _innerArcStart = _sunArcStart + _sunArcSweep;
  static const double _innerArcSweep = (2 * math.pi) - _sunArcSweep;

  static const Color _chassisFill = Color(0xFF091B32);
  static const Color _chassisFillFinal = Color(0xFF0B1E33);
  static const Color _chassisStroke = Color(0xFF183556);
  static const Color _chassisStrokeFinal = Color(0xFF1D3E5E);
  static const Color _cellBlueMain = AppTheme.primaryDarkBlue;
  static const Color _cellBlueLight = Color(0xFF1B4268);
  static const Color _cellBlueDeep = Color(0xFF0A1D32);
  static const Color _cellBorderBlue = Color(0xFF2A547D);
  static const Color _glassGlintCool = Color(0xFF6EA5D8);

  static const Color _sunYellow = AppTheme.sunriseYellow;
  static const Color _sunYellowSoft = Color(0xFFFFEC8B);
  static const Color _outlineBlue = AppTheme.secondaryBlue;
  static const Color _outlineDark = AppTheme.primaryDarkBlue;
  static const Color _outlineSky = AppTheme.daylightBlue;
  static const Color _outlineLight = AppTheme.lightSkyBlue;
  static const Color _outlineWhite = AppTheme.pureWhite;

  // 6 capsule ray centerlines (inner -> outer) measured from reference logo.
  static const List<(Offset, Offset)> _rays = [
    (Offset(72.5, 95.5), Offset(58.0, 101.5)), // bottom-left
    (Offset(56.5, 69.5), Offset(42.5, 68.0)),  // left
    (Offset(64.5, 48.0), Offset(51.5, 38.5)),  // upper-left
    (Offset(95.5, 27.0), Offset(95.5, 14.0)),  // top
    (Offset(131.0, 34.0), Offset(143.0, 21.0)), // upper-right
    (Offset(146.0, 60.5), Offset(162.0, 51.5)), // right-upper
  ];

  // Unified tilted panel corners (clockwise in screen space).
  static const List<Offset> _panelQuad = [
    Offset(104.0, 76.5),
    Offset(248.5, 76.5),
    Offset(279.5, 196.0),
    Offset(73.0, 196.0),
  ];

  // 6 sharp-cornered rectangular perspective cells (2 rows x 3 cols) lying on
  // one unified tilted panel plane, measured directly from reference image.
  static const List<List<Offset>> _cells = [
    // Row 1 (top): Left, Middle, Right
    [
      Offset(104.0, 76.5),
      Offset(146.5, 76.5),
      Offset(140.5, 129.0),
      Offset(90.5, 129.0),
    ],
    [
      Offset(154.5, 76.5),
      Offset(197.5, 76.5),
      Offset(201.5, 129.0),
      Offset(151.5, 129.0),
    ],
    [
      Offset(206.0, 76.5),
      Offset(248.5, 76.5),
      Offset(261.5, 129.0),
      Offset(211.5, 129.0),
    ],
    // Row 2 (bottom): Left, Middle, Right
    [
      Offset(87.0, 138.0),
      Offset(139.5, 138.0),
      Offset(133.5, 196.0),
      Offset(73.0, 196.0),
    ],
    [
      Offset(150.0, 138.0),
      Offset(202.5, 138.0),
      Offset(206.5, 196.0),
      Offset(146.0, 196.0),
    ],
    [
      Offset(213.5, 138.0),
      Offset(265.5, 138.0),
      Offset(279.5, 196.0),
      Offset(219.5, 196.0),
    ],
  ];

  const _SolarSplashPainter({
    required this.progress,
    required this.cellMoveValues,
    required this.cellScaleValues,
  });

  double _interval(double start, double end, [Curve curve = Curves.linear]) {
    if (progress <= start) return 0.0;
    if (progress >= end) return 1.0;
    final raw = (progress - start) / (end - start);
    return curve.transform(raw.clamp(0.0, 1.0));
  }

  void _drawPartialPath(Canvas canvas, Path path, double t, Paint paint) {
    if (t <= 0.001) return;
    if (t >= 0.999) {
      canvas.drawPath(path, paint);
      return;
    }
    final metrics = path.computeMetrics().toList();
    final total = metrics.fold<double>(0.0, (sum, m) => sum + m.length);
    var remaining = total * t;
    for (final metric in metrics) {
      if (remaining <= 0) break;
      final seg = math.min(remaining, metric.length);
      if (seg > 0) {
        canvas.drawPath(metric.extractPath(0, seg), paint);
      }
      remaining -= seg;
    }
  }

  Path _buildQuadPath(List<Offset> pts) {
    final p = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (var i = 1; i < pts.length; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p..close();
  }

  Offset _cellCenter(List<Offset> pts) {
    var sx = 0.0;
    var sy = 0.0;
    for (final p in pts) {
      sx += p.dx;
      sy += p.dy;
    }
    return Offset(sx / pts.length, sy / pts.length);
  }

  /// Expands a clockwise convex polygon outward by [distance] while keeping
  /// exact edge angles and sharp miter corners.
  Path _offsetClockwisePolygon(List<Offset> pts, double distance) {
    final n = pts.length;
    final lines = <(Offset, Offset)>[];
    for (var i = 0; i < n; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      final d = b - a;
      final len = d.distance;
      final normal = Offset(d.dy / len, -d.dx / len);
      lines.add((a + normal * distance, b + normal * distance));
    }

    Offset intersect((Offset, Offset) l1, (Offset, Offset) l2) {
      final p = l1.$1;
      final r = l1.$2 - l1.$1;
      final q = l2.$1;
      final s = l2.$2 - l2.$1;
      final denom = r.dx * s.dy - r.dy * s.dx;
      if (denom.abs() < 1e-6) return l1.$2;
      final qp = q - p;
      final t = (qp.dx * s.dy - qp.dy * s.dx) / denom;
      return Offset(p.dx + t * r.dx, p.dy + t * r.dy);
    }

    final expanded = <Offset>[];
    for (var i = 0; i < n; i++) {
      expanded.add(intersect(lines[(i - 1 + n) % n], lines[i]));
    }
    return _buildQuadPath(expanded);
  }

  void _drawCapsuleRay(
    Canvas canvas,
    Offset p1,
    Offset p2,
    double halfWidth,
    double alpha,
    Color fillColor,
    Color strokeColor,
  ) {
    final dx = p2.dx - p1.dx;
    final dy = p2.dy - p1.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len <= 0.2) return;

    final angle = math.atan2(dy, dx);
    final corner = math.min(halfWidth, len * 0.48);
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, -halfWidth, len, halfWidth * 2),
      Radius.circular(corner),
    );

    canvas.save();
    canvas.translate(p1.dx, p1.dy);
    canvas.rotate(angle);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = fillColor.withValues(alpha: fillColor.a * alpha)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = strokeColor.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  void _drawRayOuterHighlight(
    Canvas canvas,
    Offset p1,
    Offset p2,
    double halfWidth,
    double alpha,
  ) {
    final dx = p2.dx - p1.dx;
    final dy = p2.dy - p1.dy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len <= 0.2) return;

    final angle = math.atan2(dy, dx);
    const pad = 1.7;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        -pad,
        -(halfWidth + pad),
        len + pad * 2,
        (halfWidth + pad) * 2,
      ),
      Radius.circular(halfWidth + pad),
    );

    canvas.save();
    canvas.translate(p1.dx, p1.dy);
    canvas.rotate(angle);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = _sunYellow.withValues(alpha: 0.55 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.85
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final scale = math.min(size.width / _refW, size.height / _refH);
    final offsetX = (size.width - _refW * scale) / 2.0;
    final offsetY = (size.height - _refH * scale) / 2.0;

    canvas.save();
    canvas.translate(offsetX, offsetY);
    canvas.scale(scale, scale);

    // 5-second timeline signals (elements settle permanently into rich colour).
    final chassisIn = _interval(0.03, 0.14, Curves.easeOutCubic);

    final riseT = _interval(0.12, 0.34, Curves.easeOutCubic);
    final sunDy = 13.0 * (1.0 - riseT);
    final sunDrawT = _interval(0.12, 0.24, Curves.easeInOutCubic);
    final mergeT = _interval(0.30, 0.38, Curves.easeOutCubic);

    final illuminateT = _interval(0.60, 0.78, Curves.easeInOutCubic);
    final beamT = _interval(0.66, 0.82, Curves.easeInOutCubic);

    final stemT = _interval(0.60, 0.70, Curves.easeOutCubic);
    final baseT = _interval(0.68, 0.78, Curves.easeOutCubic);

    final outerOutlineT = _interval(0.78, 0.92, Curves.easeInOutCubic);
    final outlineShimmerT = _interval(0.88, 1.00, Curves.easeInOutCubic);
    final glowT = _interval(0.84, 1.00, Curves.easeOutCubic);

    final currentSunCenter = Offset(_sunCenter.dx, _sunCenter.dy + sunDy);
    final currentSunRect =
        Rect.fromCircle(center: currentSunCenter, radius: _sunRadius);
    final currentSunCirclePath = Path()..addOval(currentSunRect);

    // ── Backdrop: Localized warm sunlit glow around the sun ───────────────
    final firstGlowT = _interval(0.12, 0.34, Curves.easeOutCubic);
    if (firstGlowT > 0.001) {
      final haloRadius = _sunRadius * (2.25 + 0.25 * glowT);
      final haloAlpha = (0.36 * firstGlowT).clamp(0.0, 0.38);
      canvas.drawCircle(
        currentSunCenter,
        haloRadius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              _sunYellow.withValues(alpha: haloAlpha),
              _sunYellow.withValues(alpha: haloAlpha * 0.33),
              Colors.transparent,
            ],
            stops: const [0.0, 0.48, 1.0],
          ).createShader(
            Rect.fromCircle(center: currentSunCenter, radius: haloRadius),
          ),
      );
    }

    // ── Panel backing/frame (stays rich dark blue permanently) ────────────
    if (chassisIn > 0.001) {
      final panelPath = _buildQuadPath(_panelQuad);
      canvas.save();
      canvas.translate(0, 4.0);
      canvas.drawPath(
        panelPath,
        Paint()
          ..color = const Color(0xFF061626).withValues(alpha: 0.20 * chassisIn)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5.0),
      );
      canvas.restore();

      final frameFill = Color.lerp(_chassisFill, _chassisFillFinal, illuminateT)!;
      canvas.drawPath(
        panelPath,
        Paint()
          ..color = frameFill.withValues(alpha: 0.96 * chassisIn)
          ..style = PaintingStyle.fill,
      );
      final frameColor = Color.lerp(
        _chassisStroke,
        _chassisStrokeFinal,
        illuminateT,
      )!;
      canvas.drawPath(
        panelPath,
        Paint()
          ..color = frameColor.withValues(alpha: chassisIn)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeJoin = StrokeJoin.miter,
      );

      // Refined sky-blue edge highlight along the dark-blue panel frame.
      if (illuminateT > 0.001) {
        canvas.drawPath(
          panelPath,
          Paint()
            ..color = _outlineLight.withValues(alpha: 0.72 * illuminateT)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.95
            ..strokeJoin = StrokeJoin.miter,
        );
      }
    }

    // ── Six rich dark-blue (#102A43) rectangular cells popping up 1 by 1 ──
    final unionCellsPath = Path();
    for (var i = 0; i < _cells.length; i++) {
      final moveT = i < cellMoveValues.length ? cellMoveValues[i] : 1.0;
      final cellScale = i < cellScaleValues.length ? cellScaleValues[i] : 1.0;

      final fullQuad = _buildQuadPath(_cells[i]);
      final staticFillPath = i == 0
          ? Path.combine(
              PathOperation.difference,
              fullQuad,
              currentSunCirclePath,
            )
          : fullQuad;
      unionCellsPath.addPath(staticFillPath, Offset.zero);

      if (moveT <= 0.001) continue;

      final center = _cellCenter(_cells[i]);
      final liftY = 11.0 * (1.0 - moveT);
      final cellOpacity = moveT.clamp(0.0, 1.0);

      canvas.save();
      if (i == 0) {
        // Clip out the upper-left sun in panel space so Cell 0 pops up tucked cleanly behind it.
        final clipOutsideSun = Path.combine(
          PathOperation.difference,
          Path()..addRect(const Rect.fromLTWH(50, 50, 250, 180)),
          currentSunCirclePath,
        );
        canvas.clipPath(clipOutsideSun);
      }

      // Uniform pop-up transform around cell centroid (zero skew, zero rotation).
      canvas.translate(center.dx, center.dy + liftY);
      canvas.scale(cellScale, cellScale);
      canvas.translate(-center.dx, -center.dy);

      final cellBounds = fullQuad.getBounds();

      // Permanent rich dark-blue photovoltaic glass (#102A43 with blue highlights).
      canvas.drawPath(
        fullQuad,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _cellBlueLight.withValues(alpha: 0.98 * cellOpacity),
              _cellBlueMain.withValues(alpha: 0.98 * cellOpacity),
              _cellBlueDeep.withValues(alpha: 0.98 * cellOpacity),
            ],
            stops: const [0.0, 0.48, 1.0],
          ).createShader(cellBounds),
      );

      // Subtle diagonal glass specular reflection clipped to this cell.
      canvas.save();
      canvas.clipPath(fullQuad);
      final glintColor = Color.lerp(
        _glassGlintCool.withValues(alpha: 0.20 * cellOpacity),
        _outlineWhite.withValues(alpha: 0.16 * cellOpacity),
        illuminateT,
      )!;
      final glintPath = Path()
        ..moveTo(cellBounds.left - 4, cellBounds.top + cellBounds.height * 0.38)
        ..lineTo(cellBounds.left + cellBounds.width * 0.56, cellBounds.top - 4)
        ..lineTo(cellBounds.left + cellBounds.width * 0.80, cellBounds.top - 4)
        ..lineTo(cellBounds.left - 4, cellBounds.top + cellBounds.height * 0.66)
        ..close();
      canvas.drawPath(glintPath, Paint()..color = glintColor);
      canvas.restore();

      // Crisp rectangular cell border edged subtly with daylight-blue highlight.
      final cellBorderColor = Color.lerp(
        _cellBorderBlue,
        _outlineSky,
        0.55 * illuminateT,
      )!;
      final cellStroke = Paint()
        ..color = cellBorderColor.withValues(alpha: cellOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9
        ..strokeCap = StrokeCap.square
        ..strokeJoin = StrokeJoin.miter;
      if (i == 0) {
        final cell0Outline = Path()
          ..moveTo(133.06, 76.5)
          ..lineTo(146.5, 76.5)
          ..lineTo(140.5, 129.0)
          ..lineTo(90.5, 129.0)
          ..lineTo(98.29, 98.72);
        canvas.drawPath(cell0Outline, cellStroke);
      } else {
        canvas.drawPath(fullQuad, cellStroke);
      }

      canvas.restore();
    }

    // ── Controlled sunlit reflection sweep across the 6 dark-blue cells ───
    if (beamT > 0.001 && beamT < 0.999) {
      final env = math.sin(beamT * math.pi);

      canvas.save();
      canvas.clipPath(unionCellsPath);
      final sweepX = 62.0 + 252.0 * beamT;
      const bandW = 50.0;
      final sheenPath = Path()
        ..moveTo(sweepX - bandW * 0.25, 72.0)
        ..lineTo(sweepX + bandW * 0.75, 72.0)
        ..lineTo(sweepX + bandW * 0.05, 200.0)
        ..lineTo(sweepX - bandW * 0.95, 200.0)
        ..close();
      canvas.drawPath(
        sheenPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.transparent,
              _outlineWhite.withValues(alpha: 0.34 * env),
              _sunYellow.withValues(alpha: 0.16 * env),
              Colors.transparent,
            ],
            stops: const [0.0, 0.48, 0.74, 1.0],
          ).createShader(Rect.fromLTRB(sweepX - bandW, 72, sweepX + bandW, 200)),
      );
      canvas.restore();
    }

    // ── Persistent sunlit upper-left rim sheen across the final cells ─────
    if (illuminateT > 0.001) {
      canvas.save();
      canvas.clipPath(unionCellsPath);
      canvas.drawCircle(
        _sunCenter,
        118.0,
        Paint()
          ..shader = RadialGradient(
            colors: [
              _sunYellow.withValues(alpha: 0.16 * illuminateT),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: _sunCenter, radius: 118.0)),
      );
      canvas.restore();
    }

    // ── Clean dark-blue inverted-T support stand & horizontal base ────────
    if (stemT > 0.001) {
      const stemLeft = 168.5;
      const stemRight = 184.5;
      const stemTop = 202.5;
      final stemBottom = stemTop + (235.0 - stemTop) * stemT;

      final standPath = Path();
      if (baseT <= 0.001) {
        standPath
          ..moveTo(stemLeft, stemTop)
          ..lineTo(stemRight, stemTop)
          ..lineTo(stemRight, stemBottom)
          ..lineTo(stemLeft, stemBottom)
          ..close();
      } else {
        final leftBase = stemLeft - (stemLeft - 127.0) * baseT;
        final rightBase = stemRight + (225.5 - stemRight) * baseT;
        const baseTop = 235.0;
        const baseBottom = 246.0;

        standPath
          ..moveTo(stemLeft, stemTop)
          ..lineTo(stemRight, stemTop)
          ..lineTo(stemRight, baseTop)
          ..lineTo(rightBase, baseTop)
          ..lineTo(rightBase, baseBottom)
          ..lineTo(leftBase, baseBottom)
          ..lineTo(leftBase, baseTop)
          ..lineTo(stemLeft, baseTop)
          ..close();
      }

      // Subtle architectural depth shadow.
      canvas.save();
      canvas.translate(0, 2.0);
      canvas.drawPath(
        standPath,
        Paint()
          ..color = const Color(0xFF061626).withValues(alpha: 0.16 * stemT)
          ..style = PaintingStyle.fill,
      );
      canvas.restore();

      canvas.drawPath(
        standPath,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFF1B3B5A).withValues(alpha: stemT),
              _cellBlueMain.withValues(alpha: stemT),
            ],
          ).createShader(standPath.getBounds()),
      );
      canvas.drawPath(
        standPath,
        Paint()
          ..color = _chassisFill.withValues(alpha: stemT)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeJoin = StrokeJoin.miter,
      );
    }

    // ── Rising bright sunrise-yellow (#FFD43B) sun & 6 rays (permanent) ───
    const activeSunColor = _sunYellow;
    if (sunDrawT > 0.001) {
      final sunFillInner = _sunYellowSoft.withValues(alpha: 0.99 * sunDrawT);
      final sunFillOuter = _sunYellow.withValues(alpha: 0.98 * sunDrawT);

      canvas.drawCircle(
        currentSunCenter,
        _sunRadius,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = RadialGradient(
            center: const Alignment(-0.22, -0.22),
            radius: 0.95,
            colors: [sunFillInner, sunFillOuter],
          ).createShader(currentSunRect),
      );

      final sunStroke = Paint()
        ..color = activeSunColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.miter;

      if (sunDrawT < 0.999) {
        final fullCirclePath = Path()
          ..addArc(currentSunRect, _sunArcStart, 2 * math.pi);
        _drawPartialPath(canvas, fullCirclePath, sunDrawT, sunStroke);
      } else {
        final outerArcPath = Path()
          ..addArc(currentSunRect, _sunArcStart, _sunArcSweep);
        canvas.drawPath(outerArcPath, sunStroke);

        final innerAlpha = 1.0 - mergeT;
        if (innerAlpha > 0.001) {
          final innerArcPath = Path()
            ..addArc(currentSunRect, _innerArcStart, _innerArcSweep);
          canvas.drawPath(
            innerArcPath,
            Paint()
              ..color = activeSunColor.withValues(alpha: innerAlpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.2
              ..strokeCap = StrokeCap.butt,
          );
        }
      }
    }

    final rayFillColor = _sunYellow.withValues(alpha: 0.98);
    for (var k = 0; k < _rays.length; k++) {
      final start = 0.18 + k * 0.018;
      final end = (start + 0.045).clamp(0.0, 1.0);
      final rayT = _interval(start, end, Curves.easeOutCubic);
      if (rayT <= 0.001) continue;

      final (rawP1, rawP2) = _rays[k];
      final p1 = Offset(rawP1.dx, rawP1.dy + sunDy);
      final p2 = Offset(rawP2.dx, rawP2.dy + sunDy);
      final currentP2 = Offset.lerp(p1, p2, rayT)!;
      _drawCapsuleRay(
        canvas,
        p1,
        currentP2,
        2.5,
        rayT,
        rayFillColor,
        activeSunColor,
      );
    }

    // ── 4.2–5.0 s: Thin refined blue-and-sky outer logo border & gleam ───
    if (outerOutlineT > 0.001) {
      final expandedPanel = _offsetClockwisePolygon(_panelQuad, 3.2);
      final expandedSun = Path()
        ..addOval(
          Rect.fromCircle(center: _sunCenter, radius: _sunRadius + 3.2),
        );
      final unifiedOuterContour = Path.combine(
        PathOperation.union,
        expandedPanel,
        expandedSun,
      );

      final outerBounds = unifiedOuterContour.getBounds();
      final shimmerShift = -0.35 + 1.70 * outlineShimmerT;
      final outerBorderPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.miter
        ..shader = LinearGradient(
          begin: Alignment(shimmerShift - 0.85, -1.0),
          end: Alignment(shimmerShift + 0.85, 1.0),
          colors: [
            _outlineDark.withValues(alpha: 0.85),
            _outlineBlue.withValues(alpha: 0.90),
            _outlineWhite.withValues(alpha: 0.96),
            _outlineSky.withValues(alpha: 0.88),
          ],
          stops: const [0.0, 0.34, 0.56, 1.0],
        ).createShader(outerBounds);

      _drawPartialPath(
        canvas,
        unifiedOuterContour,
        outerOutlineT,
        outerBorderPaint,
      );

      // Expanded thin blue-and-sky outline around the T-stand & base.
      final standOuterContour = Path()
        ..moveTo(165.9, 199.9)
        ..lineTo(187.1, 199.9)
        ..lineTo(187.1, 232.4)
        ..lineTo(228.1, 232.4)
        ..lineTo(228.1, 248.6)
        ..lineTo(124.4, 248.6)
        ..lineTo(124.4, 232.4)
        ..lineTo(165.9, 232.4)
        ..close();

      final standOutlinePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.miter
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            _outlineDark.withValues(alpha: 0.80),
            _outlineBlue.withValues(alpha: 0.88),
            _outlineWhite.withValues(alpha: 0.94),
            _outlineSky.withValues(alpha: 0.84),
          ],
        ).createShader(standOuterContour.getBounds());
      _drawPartialPath(
        canvas,
        standOuterContour,
        outerOutlineT,
        standOutlinePaint,
      );

      // Whisper-thin sunrise-yellow highlight framing the 6 rays.
      for (final (p1, p2) in _rays) {
        _drawRayOuterHighlight(canvas, p1, p2, 2.5, outerOutlineT);
      }

      // Subtle blurred rim gleam settling softly at the finish.
      if (glowT > 0.001) {
        canvas.drawPath(
          unifiedOuterContour,
          Paint()
            ..color = _outlineWhite.withValues(alpha: 0.34 * glowT)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.9
            ..strokeJoin = StrokeJoin.miter
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
        );
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SolarSplashPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      !listEquals(oldDelegate.cellMoveValues, cellMoveValues) ||
      !listEquals(oldDelegate.cellScaleValues, cellScaleValues);
}
