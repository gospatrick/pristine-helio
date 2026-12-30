import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/customer_account.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../widgets/pristine_brand_mark.dart';
import 'customer_registration_screen.dart';
import 'firebase_auth_screen.dart';

/// CustomerLoginScreen — secure Firebase Authentication entry point for
/// Pristine Helio customers on Android and Windows.
class CustomerLoginScreen extends StatefulWidget {
  const CustomerLoginScreen({super.key});

  @override
  State<CustomerLoginScreen> createState() => _CustomerLoginScreenState();
}

class _CustomerLoginScreenState extends State<CustomerLoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  String? _localError;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitLogin(
    CustomerAuthProvider auth,
    Esp32Provider esp32,
  ) async {
    auth.updateConfig(esp32.firebaseConfig);
    final email = _emailCtrl.text.trim();
    final emailErr = AuthValidation.validateEmail(email);
    if (emailErr != null) {
      setState(() => _localError = emailErr);
      return;
    }
    if (_passwordCtrl.text.isEmpty) {
      setState(() => _localError = 'Enter your password.');
      return;
    }
    setState(() => _localError = null);
    await auth.login(email: email, password: _passwordCtrl.text);
  }

  Future<void> _showForgotPasswordDialog(
    BuildContext context,
    CustomerAuthProvider auth,
    Esp32Provider esp32,
  ) async {
    final resetCtrl = TextEditingController(text: _emailCtrl.text.trim());
    String? dialogError;
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ResetDialogScope(
        controller: resetCtrl,
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text(
              'Reset Password',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter your registered email address to receive a Firebase password reset link.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('reset_email_field'),
                  controller: resetCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email Address',
                    hintText: 'customer@example.com',
                  ),
                ),
                if (dialogError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    dialogError!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.accentRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                key: const Key('reset_submit_button'),
                onPressed: () async {
                  final email = resetCtrl.text.trim();
                  final err = AuthValidation.validateEmail(email);
                  if (err != null) {
                    setDialogState(() => dialogError = err);
                    return;
                  }
                  auth.updateConfig(esp32.firebaseConfig);
                  final ok = await auth.sendPasswordReset(email);
                  if (!ctx.mounted) return;
                  if (ok) {
                    Navigator.of(ctx).pop();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Password reset link sent to $email'),
                      ),
                    );
                  } else {
                    setDialogState(
                      () => dialogError =
                          auth.errorMessage ?? 'Unable to send reset email.',
                    );
                  }
                },
                child: const Text('Send Reset Link'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<CustomerAuthProvider>();
    final esp32 = context.watch<Esp32Provider>();
    final activeError = _localError ?? auth.errorMessage;

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      body: DecoratedBox(
        decoration: AppTheme.skyBackdropDecoration,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: PristineBrandMark(size: 72)),
                  const SizedBox(height: 14),
                  const Text(
                    'Pristine',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Secure Customer Solar & ESP32 Portal',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: AppTheme.textSecond),
                  ),
                  const SizedBox(height: 20),
                  if (auth.sessionExpiredNotice)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: AppTheme.cardDecoration(
                        color: AppTheme.accentAmber.withValues(alpha: 0.12),
                        borderColor: AppTheme.accentAmber.withValues(alpha: 0.4),
                      ),
                      child: const Text(
                        'Your session expired. Sign in again to access your solar units.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  if (auth.infoMessage != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(12),
                      decoration: AppTheme.cardDecoration(
                        color: AppTheme.accentGreen.withValues(alpha: 0.12),
                        borderColor: AppTheme.accentGreen.withValues(alpha: 0.4),
                      ),
                      child: Text(
                        auth.infoMessage!,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.accentGreen,
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: AppTheme.cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Customer Sign In',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          key: const Key('login_email_field'),
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(
                            labelText: 'Email Address',
                            hintText: 'customer@example.com',
                            prefixIcon: Icon(Icons.email_outlined),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('login_password_field'),
                          controller: _passwordCtrl,
                          obscureText: _obscurePassword,
                          autofillHints: const [AutofillHints.password],
                          onSubmitted: (_) {
                            if (!auth.isBusy) _submitLogin(auth, esp32);
                          },
                          decoration: InputDecoration(
                            labelText: 'Password',
                            prefixIcon: const Icon(Icons.lock_outline_rounded),
                            suffixIcon: IconButton(
                              onPressed: () => setState(
                                () => _obscurePassword = !_obscurePassword,
                              ),
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            key: const Key('forgot_password_button'),
                            onPressed: auth.isBusy
                                ? null
                                : () => _showForgotPasswordDialog(
                                      context,
                                      auth,
                                      esp32,
                                    ),
                            child: const Text('Forgot Password?'),
                          ),
                        ),
                        if (activeError != null) ...[
                          Container(
                            padding: const EdgeInsets.all(10),
                            margin: const EdgeInsets.only(bottom: 10),
                            decoration: BoxDecoration(
                              color: AppTheme.accentRed.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppTheme.accentRed.withValues(alpha: 0.3),
                              ),
                            ),
                            child: Text(
                              activeError,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.accentRed,
                              ),
                            ),
                          ),
                        ],
                        FilledButton.icon(
                          key: const Key('login_submit_button'),
                          onPressed: auth.isBusy
                              ? null
                              : () => _submitLogin(auth, esp32),
                          icon: auth.isBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 18),
                          label: Text(auth.isBusy ? 'Signing In…' : 'Sign In'),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          key: const Key('open_registration_button'),
                          onPressed: auth.isBusy
                              ? null
                              : () {
                                  auth.clearMessages();
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const CustomerRegistrationScreen(),
                                    ),
                                  );
                                },
                          icon: const Icon(
                            Icons.person_add_alt_1_rounded,
                            size: 18,
                          ),
                          label: const Text('Create Customer Account'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      TextButton.icon(
                        key: const Key('login_firebase_setup_button'),
                        onPressed: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const FirebaseAuthScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.cloud_outlined, size: 16),
                        label: const Text('Firebase Setup'),
                      ),
                      TextButton.icon(
                        key: const Key('local_diagnostic_fallback_button'),
                        onPressed: auth.enterLocalDiagnosticFallback,
                        icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
                        label: const Text('Offline ESP32 AP Mode'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

class _ResetDialogScope extends StatefulWidget {
  final TextEditingController controller;
  final Widget child;

  const _ResetDialogScope({
    required this.controller,
    required this.child,
  });

  @override
  State<_ResetDialogScope> createState() => _ResetDialogScopeState();
}

class _ResetDialogScopeState extends State<_ResetDialogScope> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
