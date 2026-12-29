import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/cleaning_service_provider.dart';
import '../providers/cleaning_services_provider.dart';
import '../providers/customer_auth_provider.dart';
import '../providers/esp32_provider.dart';
import '../providers/settings_provider.dart';
import '../widgets/cleaning_recommendation_card.dart';

/// ServicesScreen — Fourth primary navigation destination:
/// Solar Cleaning Services directory, category filtering, verified contact
/// confirmation, and customer-initiated quote requests.
class ServicesScreen extends StatelessWidget {
  final void Function(Uri uri)? onLaunchExternalContact;

  const ServicesScreen({super.key, this.onLaunchExternalContact});

  Future<void> _launchExternalUri(Uri uri) async {
    if (onLaunchExternalContact != null) {
      onLaunchExternalContact!(uri);
      return;
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.start(
          'cmd',
          ['/c', 'start', '', uri.toString()],
          mode: ProcessStartMode.detached,
        );
      }
    } catch (_) {
      // Clipboard fallback in confirmation dialog ensures contact remains usable.
    }
  }

  Future<void> _showContactDialog(
    BuildContext context,
    CleaningServiceProvider provider,
    CleaningServicesProvider services,
    CustomerAuthProvider auth,
    SettingsProvider settings,
    Esp32Provider esp32,
  ) async {
    final hasPhone = provider.showVerifiedContactNumber;
    final hasEmail = provider.showVerifiedContactEmail;
    final phone = provider.verifiedContactNumber;
    final email = provider.verifiedContactEmail;

    final customerName =
        (auth.account?.fullName.trim().isNotEmpty ?? false)
            ? auth.account!.fullName
            : settings.profile.name;
    final customerEmail =
        (auth.account?.email.trim().isNotEmpty ?? false)
            ? auth.account!.email
            : settings.profile.email;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('contact_confirmation_dialog'),
        title: Row(
          children: [
            const Icon(
              Icons.support_agent_rounded,
              color: AppTheme.deepBurgundy,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Contact ${provider.companyName}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Location: ${provider.serviceLocation}',
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecond,
                ),
              ),
              const SizedBox(height: 12),
              if (hasPhone) ...[
                _ContactInfoTile(
                  icon: Icons.phone_outlined,
                  label: 'Verified Phone',
                  value: phone!,
                ),
                const SizedBox(height: 8),
              ],
              if (hasEmail) ...[
                _ContactInfoTile(
                  icon: Icons.email_outlined,
                  label: 'Verified Email',
                  value: email!,
                ),
                const SizedBox(height: 8),
              ],
              if (!hasPhone && !hasEmail)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.bgDeep,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTheme.divider),
                  ),
                  child: const Text(
                    'No verified phone or email is attached to this listing yet. Verified provider contact details appear automatically once synced from the production backend.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecond,
                      height: 1.4,
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.bgSubtle,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.divider),
                ),
                child: const Text(
                  'Confirmation Notice: You are leaving the app to contact this provider directly. Opening external contact does NOT confirm a cleaning booking.',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          if (hasPhone || hasEmail)
            FilledButton.icon(
              key: const Key('confirm_external_contact_button'),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.deepBurgundy,
              ),
              icon: Icon(
                hasPhone ? Icons.call_outlined : Icons.email_outlined,
                size: 16,
              ),
              label: Text(hasPhone ? 'Proceed to Call' : 'Proceed to Email'),
              onPressed: () async {
                final targetUri = hasPhone
                    ? Uri(scheme: 'tel', path: phone)
                    : Uri(scheme: 'mailto', path: email);
                final contactText = hasPhone ? phone! : email!;
                await services.recordExternalContactInitiated(
                  provider: provider,
                  customerName: customerName,
                  customerEmail: customerEmail,
                  siteLabel: esp32.selectedDevice.name,
                  contactChannel: hasPhone ? 'Phone ($phone)' : 'Email ($email)',
                  customerUid: auth.session?.uid,
                );
                if (ctx.mounted) {
                  Navigator.of(ctx).pop();
                }
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'External contact opened ($contactText). Booking is not confirmed until scheduled with the provider.',
                      ),
                    ),
                  );
                }
                Clipboard.setData(ClipboardData(text: contactText));
                await _launchExternalUri(targetUri);
              },
            )
          else
            OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Understood'),
            ),
        ],
      ),
    );
  }

  Future<void> _showQuoteDialog(
    BuildContext context,
    CleaningServiceProvider provider,
    CleaningServicesProvider services,
    CustomerAuthProvider auth,
    SettingsProvider settings,
    Esp32Provider esp32,
  ) async {
    final defaultName =
        (auth.account?.fullName.trim().isNotEmpty ?? false)
            ? auth.account!.fullName
            : settings.profile.name;
    final defaultEmail =
        (auth.account?.email.trim().isNotEmpty ?? false)
            ? auth.account!.email
            : settings.profile.email;

    final nameCtrl = TextEditingController(text: defaultName);
    final emailCtrl = TextEditingController(text: defaultEmail);
    final siteCtrl = TextEditingController(
      text: '${esp32.selectedDevice.name} (${settings.profile.capacityKwp.toStringAsFixed(1)} kWp)',
    );
    final notesCtrl = TextEditingController();
    final selectedServices = <CleaningServiceCategory>{
      if (provider.offeredServices.isNotEmpty) provider.offeredServices.first,
    };
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (ctx) => _QuoteDialogScope(
        controllers: [nameCtrl, emailCtrl, siteCtrl, notesCtrl],
        child: StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            key: const Key('quote_request_dialog'),
            title: Text(
              'Request a Quote · ${provider.companyName}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
            ),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Confirmed services offered by this provider:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecond,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: provider.offeredServices.map((service) {
                        final selected = selectedServices.contains(service);
                        return FilterChip(
                          selected: selected,
                          label: Text(
                            service.label,
                            style: const TextStyle(fontSize: 11),
                          ),
                          selectedColor: AppTheme.warmBeige,
                          checkmarkColor: AppTheme.deepBurgundy,
                          onSelected: (val) {
                            setDialogState(() {
                              if (val) {
                                selectedServices.add(service);
                              } else if (selectedServices.length > 1) {
                                selectedServices.remove(service);
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const Key('quote_customer_name_field'),
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'Your Name'),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('quote_customer_email_field'),
                      controller: emailCtrl,
                      decoration: const InputDecoration(labelText: 'Contact Email'),
                      validator: (v) =>
                          (v == null || !v.contains('@')) ? 'Enter a valid email' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: siteCtrl,
                      decoration: const InputDecoration(labelText: 'Array / Device Reference'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      key: const Key('quote_notes_field'),
                      controller: notesCtrl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Notes / Access Instructions (optional)',
                      ),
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
                key: const Key('submit_quote_request_button'),
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.deepBurgundy,
                ),
                onPressed: () async {
                  if (!(formKey.currentState?.validate() ?? false)) return;
                  final created = await services.submitQuoteRequest(
                    provider: provider,
                    customerName: nameCtrl.text,
                    customerEmail: emailCtrl.text,
                    siteLabel: siteCtrl.text,
                    requestedServices: selectedServices.toList(),
                    notes: notesCtrl.text,
                    customerUid: auth.session?.uid,
                    idToken: auth.session?.idToken,
                  );
                  if (!ctx.mounted) return;
                  Navigator.of(ctx).pop();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(created.status.label)),
                    );
                  }
                },
                child: const Text('Submit Quote Request'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final services = context.watch<CleaningServicesProvider>();
    final esp32 = context.watch<Esp32Provider>();
    final settings = context.watch<SettingsProvider>();
    final auth = context.watch<CustomerAuthProvider>();

    final reading = esp32.currentReading;
    final cleaningEval = CleaningRecommendationCard.evaluate(
      panelPowerKw: reading?.effectivePowerKw,
      ratedCapacityKwp: settings.capacityKwp,
      daysSinceCleaned: settings.daysSinceLastCleaning(),
      isEsp32Connected: esp32.isConnected,
      activeChannels: reading?.activeChannelCount ?? 0,
      connectionError: esp32.lastError,
      panelVoltage: reading?.panelVoltage,
      panelCurrent: reading?.panelCurrent,
      irradianceWm2: reading?.solarIrradianceWm2,
      electricalUnitsUnverified: reading?.hasUnverifiedElectricalUnits ?? false,
      isFreshnessUnverified: esp32.selectedSession.isFreshnessUnverified,
    );

    final providers = services.filteredProviders;
    final width = MediaQuery.sizeOf(context).width;
    final isWide = width >= 840;

    return RefreshIndicator(
      color: AppTheme.deepBurgundy,
      backgroundColor: AppTheme.bgCard,
      onRefresh: () => services.loadProviders(
        esp32.firebaseConfig,
        idToken: auth.session?.idToken,
        customerUid: auth.session?.uid,
      ),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1120),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Screen Header ──────────────────────────────────────────
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Solar Cleaning Services',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Find professional solar panel cleaning providers.',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppTheme.textSecond,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: const Key('refresh_services_button'),
                      tooltip: 'Refresh cleaning directory',
                      onPressed: services.isLoading
                          ? null
                          : () => services.loadProviders(
                                esp32.firebaseConfig,
                                idToken: auth.session?.idToken,
                                customerUid: auth.session?.uid,
                              ),
                      icon: services.isLoading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.refresh_rounded,
                              color: AppTheme.deepBurgundy,
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // ── Active System Cleaning Alert (when applicable) ─────────
                if (cleaningEval.status == CleaningStatus.cleaningRequired) ...[
                  Container(
                    key: const Key('services_cleaning_required_alert'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.accentRed.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: AppTheme.accentRed.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: AppTheme.accentRed,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${esp32.selectedDevice.name}: CLEANING REQUIRED. Review a provider below to request a quote or initiate contact.',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // ── Development Sample Notice vs Verified Mode ─────────────
                if (services.isShowingSampleDirectory)
                  Container(
                    key: const Key('services_sample_mode_banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.bgSubtle,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.divider),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.science_outlined,
                          size: 18,
                          color: AppTheme.deepBurgundy,
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Development Sample Mode: Clearly labelled placeholder listings are shown for UI preview without fabricated company contact numbers or ratings. Connect a Firebase/backend catalog for verified production listings.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textPrimary,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (services.errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.accentRed.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.accentRed.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      services.errorMessage!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTheme.accentRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                // ── Service Category Filters ───────────────────────────────
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _CategoryFilterChip(
                        key: const Key('service_filter_all'),
                        label: 'All Services',
                        selected: services.selectedCategory == null,
                        onTap: () => services.setCategoryFilter(null),
                      ),
                      ...CleaningServiceCategory.values.map(
                        (category) => Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: _CategoryFilterChip(
                            key: Key('service_filter_${category.keyName}'),
                            label: category.label,
                            selected: services.selectedCategory == category,
                            onTap: () => services.setCategoryFilter(category),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // ── Provider Marketplace Listings ──────────────────────────
                if (providers.isEmpty)
                  Container(
                    key: const Key('services_empty_state'),
                    width: double.infinity,
                    decoration: AppTheme.cardDecoration(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 34,
                    ),
                    child: Column(
                      children: [
                        const Icon(
                          Icons.cleaning_services_outlined,
                          size: 34,
                          color: AppTheme.disabled,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          services.selectedCategory != null
                              ? 'No verified providers found for ${services.selectedCategory!.label}'
                              : 'No verified cleaning providers published yet',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Verified companies are loaded dynamically from your configured Firebase / backend catalog without updating the application.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecond,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (isWide)
                  _buildDesktopGrid(
                    context,
                    providers,
                    services,
                    auth,
                    settings,
                    esp32,
                  )
                else
                  Column(
                    key: const Key('services_mobile_list'),
                    children: providers
                        .map(
                          (provider) => Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: _ProviderCard(
                              provider: provider,
                              onContact: () => _showContactDialog(
                                context,
                                provider,
                                services,
                                auth,
                                settings,
                                esp32,
                              ),
                              onRequestQuote: () => _showQuoteDialog(
                                context,
                                provider,
                                services,
                                auth,
                                settings,
                                esp32,
                              ),
                            ),
                          ),
                        )
                        .toList(growable: false),
                  ),

                // ── Quote & Contact Request Status Tracker ─────────────────
                if (services.quoteRequests.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  _RequestsTrackerCard(requests: services.quoteRequests),
                ],
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopGrid(
    BuildContext context,
    List<CleaningServiceProvider> providers,
    CleaningServicesProvider services,
    CustomerAuthProvider auth,
    SettingsProvider settings,
    Esp32Provider esp32,
  ) {
    final rows = <Widget>[];
    for (var i = 0; i < providers.length; i += 2) {
      final first = providers[i];
      final second = (i + 1 < providers.length) ? providers[i + 1] : null;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ProviderCard(
                  provider: first,
                  onContact: () => _showContactDialog(
                    context,
                    first,
                    services,
                    auth,
                    settings,
                    esp32,
                  ),
                  onRequestQuote: () => _showQuoteDialog(
                    context,
                    first,
                    services,
                    auth,
                    settings,
                    esp32,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: second != null
                    ? _ProviderCard(
                        provider: second,
                        onContact: () => _showContactDialog(
                          context,
                          second,
                          services,
                          auth,
                          settings,
                          esp32,
                        ),
                        onRequestQuote: () => _showQuoteDialog(
                          context,
                          second,
                          services,
                          auth,
                          settings,
                          esp32,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      key: const Key('services_desktop_grid'),
      children: rows,
    );
  }
}

class _ProviderCard extends StatelessWidget {
  final CleaningServiceProvider provider;
  final VoidCallback onContact;
  final VoidCallback onRequestQuote;

  const _ProviderCard({
    required this.provider,
    required this.onContact,
    required this.onRequestQuote,
  });

  @override
  Widget build(BuildContext context) {
    final verified = provider.isVerified && !provider.isSampleData;
    final badgeColor = verified ? AppTheme.accentGreen : AppTheme.accentAmber;
    final badgeText = verified ? 'Verified' : 'Sample Listing';

    return Container(
      key: Key('service_provider_card_${provider.id}'),
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(18),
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
                  color: AppTheme.bgDeep,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.divider),
                ),
                clipBehavior: Clip.antiAlias,
                child: provider.logoUrl != null
                    ? Image.network(
                        provider.logoUrl!,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => const Icon(
                          Icons.cleaning_services_rounded,
                          color: AppTheme.deepBurgundy,
                          size: 24,
                        ),
                      )
                    : const Icon(
                        Icons.cleaning_services_rounded,
                        color: AppTheme.deepBurgundy,
                        size: 24,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      provider.companyName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: AppTheme.textSecond,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            provider.serviceLocation,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecond,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.3)),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            provider.shortDescription,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textPrimary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),

          // Confirmed Offered Services ONLY
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: provider.offeredServices
                .map(
                  (service) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppTheme.bgDeep,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppTheme.divider),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          service.icon,
                          size: 13,
                          color: AppTheme.deepBurgundy,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            service.label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(growable: false),
          ),
          const SizedBox(height: 12),

          // Verified Rating / Verified Phone / Availability Info
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: AppTheme.bgDeep,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTheme.divider),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (provider.showVerifiedRating)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.star_rounded,
                          size: 15,
                          color: AppTheme.accentAmber,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            provider.verifiedReviewCount != null
                                ? '${provider.verifiedRating!.toStringAsFixed(1)} (${provider.verifiedReviewCount} verified reviews)'
                                : '${provider.verifiedRating!.toStringAsFixed(1)} verified rating',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (provider.showVerifiedContactNumber)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.phone_outlined,
                          size: 14,
                          color: AppTheme.deepBurgundy,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            provider.verifiedContactNumber!,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (provider.availabilityInfo != null &&
                    provider.availabilityInfo!.trim().isNotEmpty)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.event_available_outlined,
                        size: 14,
                        color: AppTheme.textSecond,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          provider.availabilityInfo!,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecond,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('contact_provider_${provider.id}'),
                  onPressed: onContact,
                  icon: const Icon(Icons.phone_forwarded_outlined, size: 16),
                  label: const Text('Contact Company'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.deepBurgundy,
                    side: const BorderSide(color: AppTheme.divider),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  key: Key('quote_provider_${provider.id}'),
                  onPressed: onRequestQuote,
                  icon: const Icon(Icons.request_quote_outlined, size: 16),
                  label: const Text('Request a Quote'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.deepBurgundy,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CategoryFilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _CategoryFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppTheme.deepBurgundy : AppTheme.bgCard,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppTheme.deepBurgundy : AppTheme.divider,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _ContactInfoTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _ContactInfoTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppTheme.deepBurgundy),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecond),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _RequestsTrackerCard extends StatelessWidget {
  final List<ServiceQuoteRequest> requests;

  const _RequestsTrackerCard({required this.requests});

  String _formatDate(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '${local.day}/${local.month}/${local.year} · $hh:$mm';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('service_requests_tracker'),
      width: double.infinity,
      decoration: AppTheme.cardDecoration(),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SERVICE REQUEST & CONTACT LOG',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color: AppTheme.deepBurgundy,
            ),
          ),
          const SizedBox(height: 12),
          ...requests.asMap().entries.map((entry) {
            final idx = entry.key;
            final req = entry.value;
            final statusColor =
                req.status == ServiceQuoteStatus.submittedToBackend
                    ? AppTheme.accentGreen
                    : AppTheme.accentAmber;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        req.providerName,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      _formatDate(req.createdAt),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textSecond,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  req.requestedServices.map((s) => s.label).join(', '),
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecond,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Text(
                    req.status.label,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
                if (idx < requests.length - 1)
                  const Divider(height: 18, color: AppTheme.divider),
              ],
            );
          }),
        ],
      ),
    );
  }
}

class _QuoteDialogScope extends StatefulWidget {
  final List<ChangeNotifier> controllers;
  final Widget child;

  const _QuoteDialogScope({
    required this.controllers,
    required this.child,
  });

  @override
  State<_QuoteDialogScope> createState() => _QuoteDialogScopeState();
}

class _QuoteDialogScopeState extends State<_QuoteDialogScope> {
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
