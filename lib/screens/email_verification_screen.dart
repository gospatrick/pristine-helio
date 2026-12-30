import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/pristine_brand_mark.dart';

/// EmailVerificationScreen — blocks access to owned ESP32 dashboards until
/// Firebase Authentication confirms the customer's email address is verified.
class EmailVerificationScreen extends StatelessWidget {
  const EmailVerificationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<CustomerAuthProvider>();
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final email = auth.session?.email ?? 'your email';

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
              child: Container(
                padding: const EdgeInsets.all(22),
                decoration: AppTheme.cardDecoration(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: PristineBrandMark(size: 56)),
                    const SizedBox(height: 14),
                    const Text(
                      'Verify Your Email Address',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'We sent a Firebase verification link to $email. Open the link in your inbox, then tap Continue below to access your Pristine solar dashboard.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecond,
                        height: 1.45,
                      ),
                    ),
                    if (auth.errorMessage != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.accentRed.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.accentRed.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Text(
                          auth.errorMessage!,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.accentRed,
                          ),
                        ),
                      ),
                    ],
                    if (auth.infoMessage != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.accentGreen.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.accentGreen.withValues(alpha: 0.3),
                          ),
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
                    ],
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      key: const Key('check_verification_button'),
                      onPressed: auth.isBusy
                          ? null
                          : () {
                              auth.updateConfig(esp32.firebaseConfig);
                              auth.checkEmailVerification();
                            },
                      icon: const Icon(Icons.mark_email_read_rounded, size: 18),
                      label: Text(
                        auth.isBusy
                            ? 'Checking Status…'
                            : "I've Verified — Continue",
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const Key('resend_verification_button'),
                      onPressed: auth.isBusy
                          ? null
                          : () {
                              auth.updateConfig(esp32.firebaseConfig);
                              auth.resendVerificationEmail();
                            },
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Resend Verification Email'),
                    ),
                    const SizedBox(height: 10),
                    TextButton.icon(
                      key: const Key('verification_sign_out_button'),
                      onPressed: auth.isBusy
                          ? null
                          : () async {
                              await esp32.clearInMemorySessionOnLogout();
                              settings.clearInMemorySessionOnLogout();
                              await auth.logout();
                            },
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.accentRed,
                      ),
                      icon: const Icon(Icons.logout_rounded, size: 18),
                      label: const Text('Sign Out'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}
