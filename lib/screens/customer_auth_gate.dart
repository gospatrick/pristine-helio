import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/firebase_config.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/pristine_brand_mark.dart';
import 'customer_login_screen.dart';
import 'email_verification_screen.dart';
import 'home_shell.dart';

/// CustomerAuthGate — reacts to [CustomerAuthProvider.authStateChanges], binds
/// strictly owned ESP32 devices for verified customers, and enforces logout
/// cleanup before returning to [CustomerLoginScreen].
class CustomerAuthGate extends StatefulWidget {
  const CustomerAuthGate({super.key});

  @override
  State<CustomerAuthGate> createState() => _CustomerAuthGateState();
}

class _CustomerAuthGateState extends State<CustomerAuthGate> {
  StreamSubscription<CustomerAuthStatus>? _authSub;
  String? _syncedUid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initBinding());
  }

  void _initBinding() {
    if (!mounted) return;
    final auth = context.read<CustomerAuthProvider>();
    _handleAuthTransition(auth.status);
    _authSub = auth.authStateChanges.listen(_handleAuthTransition);
  }

  Future<void> _handleAuthTransition(CustomerAuthStatus status) async {
    if (!mounted) return;
    final auth = context.read<CustomerAuthProvider>();
    final esp32 = context.read<Esp32Provider>();
    final settings = context.read<SettingsProvider>();

    auth.updateConfig(esp32.firebaseConfig);

    if (status == CustomerAuthStatus.authenticated && auth.session != null) {
      final session = auth.session!;
      if (_syncedUid != session.uid) {
        _syncedUid = session.uid;
        final acc = auth.account;
        if (acc != null) {
          settings.applyAuthenticatedCustomer(acc);
        }
        // Ensure authenticated Firebase customer sessions activate real-time
        // Firebase streaming rather than remaining in Local HTTP fallback.
        if (esp32.firebaseConfig.isAuthConfigured &&
            esp32.firebaseConfig.mode !=
                TelemetryConnectionMode.firebaseRealtimeDb) {
          await esp32.updateFirebaseConfig(
            esp32.firebaseConfig.copyWith(
              mode: TelemetryConnectionMode.firebaseRealtimeDb,
            ),
            autoStartStream: false,
          );
          auth.updateConfig(esp32.firebaseConfig);
        }
        await esp32.bindAuthenticatedCustomer(
          session: session,
          ownedDevices: auth.ownedDevices,
        );
      }
    } else if (status == CustomerAuthStatus.unauthenticated ||
        status == CustomerAuthStatus.emailVerificationRequired) {
      if (_syncedUid != null) {
        _syncedUid = null;
        await esp32.clearInMemorySessionOnLogout();
        settings.clearInMemorySessionOnLogout();
      }
    }
  }

  @override
  void dispose() {
    _authSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<CustomerAuthProvider>();
    switch (auth.status) {
      case CustomerAuthStatus.initializing:
        return const Scaffold(
          backgroundColor: AppTheme.bgDeep,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PristineBrandMark(size: 56),
                SizedBox(height: 16),
                CircularProgressIndicator(color: AppTheme.primaryDarkBlue),
              ],
            ),
          ),
        );
      case CustomerAuthStatus.unauthenticated:
        return const CustomerLoginScreen();
      case CustomerAuthStatus.emailVerificationRequired:
        return const EmailVerificationScreen();
      case CustomerAuthStatus.authenticated:
      case CustomerAuthStatus.localDiagnosticFallback:
        return const HomeShell();
    }
  }
}
