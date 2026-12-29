import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'app_providers.dart';
import 'core/theme.dart';
import 'screens/customer_auth_gate.dart';
import 'screens/home_shell.dart';
import 'widgets/pristine_brand_mark.dart';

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
      title: 'Pristine Helio',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const _DesktopAndTouchScrollBehavior(),
      theme: AppTheme.theme,
      home: _StartupBrandGate(
        child: requireAuthGate ? const CustomerAuthGate() : const HomeShell(),
      ),
    );
  }
}

/// Commercial startup screen overlay that presents the Pristine Helio emblem
/// on launch and smoothly reveals the main workspace.
class _StartupBrandGate extends StatefulWidget {
  final Widget child;

  const _StartupBrandGate({required this.child});

  @override
  State<_StartupBrandGate> createState() => _StartupBrandGateState();
}

class _StartupBrandGateState extends State<_StartupBrandGate> {
  bool _fadingOut = false;
  bool _dismissed = false;
  Timer? _fadeTimer;
  Timer? _dismissTimer;

  @override
  void initState() {
    super.initState();
    _fadeTimer = Timer(const Duration(milliseconds: 60), () {
      if (mounted) setState(() => _fadingOut = true);
    });
    _dismissTimer = Timer(const Duration(milliseconds: 160), () {
      if (mounted) setState(() => _dismissed = true);
    });
  }

  @override
  void dispose() {
    _fadeTimer?.cancel();
    _dismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return widget.child;

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(
          child: AnimatedOpacity(
            opacity: _fadingOut ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOut,
            child: ColoredBox(
              color: AppTheme.bgDeep,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    PristineBrandMark(size: 76),
                    SizedBox(height: 16),
                    Text(
                      'Pristine Helio',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                        letterSpacing: 0.3,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Solar Monitoring & Maintenance',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
