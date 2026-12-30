import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../models/customer_profile.dart';
import '../providers/cleaning_services_provider.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/data_source_widgets.dart';
import '../widgets/profile_card.dart';
import '../widgets/section_header.dart';
import 'add_device_pairing_screen.dart';
import 'customer_login_screen.dart';
import 'devices_screen.dart';
import 'firebase_auth_screen.dart';
import 'settings_screen.dart';

/// ProfileScreen — Primary Navigation 03 (also usable standalone).
/// Displays customer account identity, status, customer-owned solar devices,
/// Settings shortcut, and Sign Out / Sign In action.
class ProfileScreen extends StatelessWidget {
  final bool embedded;

  const ProfileScreen({super.key, this.embedded = false});

  Future<void> _showEditProfileDialog(
    BuildContext context,
    SettingsProvider settings,
  ) async {
    final current = settings.profile;
    final nameCtrl = TextEditingController(text: current.name);
    final emailCtrl = TextEditingController(text: current.email);
    final phoneCtrl = TextEditingController(text: current.phone);
    final locationCtrl = TextEditingController(text: current.location);
    final capacityCtrl = TextEditingController(
      text: current.capacityKwp.toStringAsFixed(1),
    );
    final panelsCtrl = TextEditingController(text: '${current.panelCount}');
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (ctx) => _ProfileDialogScope(
        controllers: [
          nameCtrl,
          emailCtrl,
          phoneCtrl,
          locationCtrl,
          capacityCtrl,
          panelsCtrl,
        ],
        child: AlertDialog(
          title: const Text('Edit Customer Profile'),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    key: const Key('profile_name_field'),
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Customer Name'),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('profile_email_field'),
                    controller: emailCtrl,
                    decoration: const InputDecoration(labelText: 'Email Address'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('profile_phone_field'),
                    controller: phoneCtrl,
                    decoration: const InputDecoration(labelText: 'Phone Number'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('profile_location_field'),
                    controller: locationCtrl,
                    decoration: const InputDecoration(labelText: 'Site Location'),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('profile_capacity_field'),
                    controller: capacityCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration:
                        const InputDecoration(labelText: 'Rated Capacity (kWp)'),
                    validator: (v) {
                      final parsed = double.tryParse(v?.trim() ?? '');
                      if (parsed == null || parsed <= 0) {
                        return 'Enter a value > 0';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    key: const Key('profile_panels_field'),
                    controller: panelsCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Panel Count'),
                    validator: (v) {
                      final parsed = int.tryParse(v?.trim() ?? '');
                      if (parsed == null || parsed < 1) {
                        return 'Enter at least 1';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('save_profile_button'),
              onPressed: () async {
                if (!(formKey.currentState?.validate() ?? false)) return;
                final updated = CustomerProfile(
                  name: nameCtrl.text.trim(),
                  email: emailCtrl.text.trim(),
                  phone: phoneCtrl.text.trim(),
                  location: locationCtrl.text.trim(),
                  capacityKwp:
                      double.tryParse(capacityCtrl.text.trim()) ??
                      current.capacityKwp,
                  panelCount:
                      int.tryParse(panelsCtrl.text.trim()) ??
                      current.panelCount,
                  installDate: current.installDate,
                );
                await settings.updateProfile(updated);
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Profile saved')),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleSignOut(
    BuildContext context,
    CustomerAuthProvider auth,
    Esp32Provider esp32,
    SettingsProvider settings,
  ) async {
    final services = context.read<CleaningServicesProvider?>();
    await esp32.clearInMemorySessionOnLogout();
    settings.clearInMemorySessionOnLogout();
    services?.clearInMemorySessionOnLogout();
    if (auth.status == CustomerAuthStatus.localDiagnosticFallback) {
      auth.exitLocalDiagnosticFallback();
      return;
    }
    await auth.logout();
  }

  void _handleSignIn(BuildContext context, CustomerAuthProvider auth) {
    if (auth.status == CustomerAuthStatus.localDiagnosticFallback) {
      auth.exitLocalDiagnosticFallback();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => auth.config.isConfigured
            ? const CustomerLoginScreen()
            : const FirebaseAuthScreen(),
      ),
    );
  }

  (String, Color) _accountStatusInfo(CustomerAuthProvider auth) {
    switch (auth.status) {
      case CustomerAuthStatus.authenticated:
        final verified = auth.account?.emailVerified ?? false;
        return verified
            ? ('Verified Account', AppTheme.accentGreen)
            : ('Active Session', AppTheme.accentGreen);
      case CustomerAuthStatus.emailVerificationRequired:
        return ('Verification Pending', AppTheme.accentAmber);
      case CustomerAuthStatus.localDiagnosticFallback:
        return ('Offline Diagnostic', AppTheme.accentAmber);
      case CustomerAuthStatus.initializing:
        return ('Checking Session', AppTheme.textSecond);
      case CustomerAuthStatus.unauthenticated:
        return ('Signed Out', AppTheme.textSecond);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final auth = context.watch<CustomerAuthProvider>();
    final esp32 = context.watch<Esp32Provider>();

    final account = auth.account;
    final displayName = (account != null && account.fullName.trim().isNotEmpty)
        ? account.fullName
        : settings.profile.name;
    final displayEmail = (account != null && account.email.trim().isNotEmpty)
        ? account.email
        : settings.profile.email;
    final (statusLabel, statusColor) = _accountStatusInfo(auth);

    // Strict ownership isolation: authenticated customers see only devices
    // owned by their UID; unauthenticated/local sessions see only unowned local nodes.
    final activeUid = auth.isAuthenticated ? auth.session?.uid : null;
    final visibleSessions = esp32.deviceSessions.where((s) {
      final owner = s.device.ownerUid;
      if (activeUid != null && activeUid.isNotEmpty) {
        return owner == activeUid;
      }
      return owner == null || owner.trim().isEmpty;
    }).toList(growable: false);

    final body = SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Customer Account Card ────────────────────────────────────
              Container(
                key: const Key('profile_account_card'),
                decoration: AppTheme.cardDecoration(),
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: AppTheme.primaryDarkBlue,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Center(
                            child: Text(
                              settings.profile.initials,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayName,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              if (account != null &&
                                  account.username.trim().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    '@${account.username}',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppTheme.primaryDarkBlue,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 4),
                              Text(
                                displayEmail.isNotEmpty
                                    ? displayEmail
                                    : 'No email assigned',
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.textSecond,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          key: const Key('profile_account_status_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: statusColor.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('edit_profile_button'),
                          onPressed: () =>
                              _showEditProfileDialog(context, settings),
                          icon: const Icon(Icons.edit_outlined, size: 16),
                          label: const Text('Edit Site Info'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.primaryDarkBlue,
                            side: const BorderSide(color: AppTheme.divider),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('profile_settings_button'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    const SettingsScreen(standalone: true),
                              ),
                            );
                          },
                          icon: const Icon(Icons.settings_outlined, size: 16),
                          label: const Text('Settings'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            side: const BorderSide(color: AppTheme.divider),
                          ),
                        ),
                        if (auth.isAuthenticated ||
                            auth.status ==
                                CustomerAuthStatus.localDiagnosticFallback)
                          FilledButton.icon(
                            key: const Key('profile_sign_out_button'),
                            onPressed: () =>
                                _handleSignOut(context, auth, esp32, settings),
                            icon: const Icon(Icons.logout_rounded, size: 16),
                            label: const Text('Sign Out'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.primaryDarkBlue,
                            ),
                          )
                        else
                          FilledButton.icon(
                            key: const Key('profile_sign_in_button'),
                            onPressed: () => _handleSignIn(context, auth),
                            icon: const Icon(Icons.login_rounded, size: 16),
                            label: const Text('Sign In'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.primaryDarkBlue,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Registered Solar Devices ─────────────────────────────────
              const SectionHeader(
                title: 'Registered Solar Devices',
                icon: Icons.memory_rounded,
              ),
              Container(
                key: const Key('profile_devices_section'),
                decoration: AppTheme.cardDecoration(),
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (esp32.ownershipBlockedNotice != null)
                      Container(
                        key: const Key('profile_ownership_blocked_notice'),
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.accentRed.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppTheme.accentRed.withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.lock_outline_rounded,
                              size: 16,
                              color: AppTheme.accentRed,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                esp32.ownershipBlockedNotice!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.accentRed,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (visibleSessions.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'No solar monitoring devices are currently registered under this customer account.',
                          style: TextStyle(
                            fontSize: 13,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      )
                    else
                      ...visibleSessions.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final session = entry.value;
                        final device = session.device;
                        final isSelected = device.id == esp32.selectedDeviceId;
                        final stateColor = session.isConnected
                            ? AppTheme.accentGreen
                            : AppTheme.textSecond;

                        return Column(
                          children: [
                            InkWell(
                              borderRadius: BorderRadius.circular(10),
                              onTap: () => esp32.selectDevice(device.id),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? AppTheme.primaryDarkBlue
                                                .withValues(alpha: 0.1)
                                            : AppTheme.bgDeep,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: isSelected
                                              ? AppTheme.primaryDarkBlue
                                                  .withValues(alpha: 0.35)
                                              : AppTheme.divider,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.router_rounded,
                                        size: 18,
                                        color: isSelected
                                            ? AppTheme.primaryDarkBlue
                                            : AppTheme.textSecond,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            device.name,
                                            style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: AppTheme.textPrimary,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'ID: ${device.id} · ${device.endpointUrl}',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: AppTheme.textSecond,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: stateColor.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(7),
                                        border: Border.all(
                                          color:
                                              stateColor.withValues(alpha: 0.3),
                                        ),
                                      ),
                                      child: Text(
                                        session.profileStateLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: stateColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (idx < visibleSessions.length - 1)
                              const Divider(height: 16, color: AppTheme.divider),
                          ],
                        );
                      }),
                    const SizedBox(height: 14),
                    const Divider(height: 1, color: AppTheme.divider),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('profile_manage_devices_button'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => Scaffold(
                                  backgroundColor: AppTheme.bgDeep,
                                  appBar: AppBar(title: const Text('Devices')),
                                  body: const DevicesScreen(),
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.tune_rounded, size: 16),
                          label: const Text('Manage Devices'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.primaryDarkBlue,
                            side: const BorderSide(color: AppTheme.divider),
                          ),
                        ),
                        OutlinedButton.icon(
                          key: const Key('profile_pair_device_button'),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const AddDevicePairingScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.qr_code_rounded, size: 16),
                          label: const Text('Pair New Device'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textPrimary,
                            side: const BorderSide(color: AppTheme.divider),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),

              // ── Data Source Mode (Real hardware vs. Demo data) ───────────
              const SectionHeader(
                title: 'Data Source Mode',
                icon: Icons.swap_horiz_rounded,
              ),
              const DataSourceSelectorCard(),
              const SizedBox(height: 20),

              // ── Site Installation Details ────────────────────────────────
              const SectionHeader(
                title: 'Installation Summary',
                icon: Icons.solar_power_outlined,
              ),
              ProfileCard(profile: settings.profile),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );

    if (embedded) {
      return body;
    }

    return Scaffold(
      backgroundColor: AppTheme.bgDeep,
      appBar: AppBar(
        title: const Text('Account Profile'),
        actions: [
          IconButton(
            tooltip: 'Edit profile',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => _showEditProfileDialog(context, settings),
          ),
        ],
      ),
      body: body,
    );
  }
}

class _ProfileDialogScope extends StatefulWidget {
  final List<ChangeNotifier> controllers;
  final Widget child;

  const _ProfileDialogScope({
    required this.controllers,
    required this.child,
  });

  @override
  State<_ProfileDialogScope> createState() => _ProfileDialogScopeState();
}

class _ProfileDialogScopeState extends State<_ProfileDialogScope> {
  @override
  void dispose() {
    for (final c in widget.controllers) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
