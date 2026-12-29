import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/sample_cleaning_providers.dart';
import '../models/cleaning_service_provider.dart';
import '../models/firebase_config.dart';
import '../services/cleaning_services_repository.dart';

/// CleaningServicesProvider — manages verified solar cleaning providers from
/// Firebase/backend (or clearly labelled sample providers strictly in
/// unconfigured/development mode) plus tracked customer quote & contact logs.
class CleaningServicesProvider extends ChangeNotifier {
  static const String _requestsKeyPrefix = 'cleaning.quoteRequests.v1';

  final CleaningServicesRepository _repository;
  final bool allowDevelopmentSamples;

  List<CleaningServiceProvider> _providers = const [];
  List<ServiceQuoteRequest> _quoteRequests = const [];
  CleaningServiceCategory? _selectedCategory;
  bool _isLoading = false;
  bool _isShowingSampleDirectory = false;
  String? _errorMessage;
  String? _loadedUid;
  FirebaseProjectConfig _lastConfig = const FirebaseProjectConfig();

  CleaningServicesProvider({
    CleaningServicesRepository? repository,
    this.allowDevelopmentSamples = !kReleaseMode,
  }) : _repository = repository ?? FirebaseCleaningServicesRepository();

  List<CleaningServiceProvider> get allProviders => List.unmodifiable(_providers);

  List<CleaningServiceProvider> get filteredProviders {
    final active = _providers.where((p) => p.active);
    if (_selectedCategory == null) {
      return active.toList(growable: false);
    }
    return active
        .where((p) => p.offeredServices.contains(_selectedCategory))
        .toList(growable: false);
  }

  CleaningServiceCategory? get selectedCategory => _selectedCategory;
  List<ServiceQuoteRequest> get quoteRequests =>
      List.unmodifiable(_quoteRequests);
  bool get isLoading => _isLoading;
  bool get isShowingSampleDirectory => _isShowingSampleDirectory;
  String? get errorMessage => _errorMessage;
  bool get isBackendConfigured =>
      (_lastConfig.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
          _lastConfig.hasDatabaseUrl) ||
      _lastConfig.normalizedFunctionsBaseUrl.isNotEmpty;

  String _storageKey(String? customerUid) {
    final cleanUid = customerUid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) {
      return '$_requestsKeyPrefix.local';
    }
    return '$_requestsKeyPrefix.$cleanUid';
  }

  Future<void> syncContext(
    FirebaseProjectConfig config, {
    String? idToken,
    String? customerUid,
  }) async {
    final configChanged = _lastConfig.normalizedDatabaseUrl !=
            config.normalizedDatabaseUrl ||
        _lastConfig.normalizedFunctionsBaseUrl !=
            config.normalizedFunctionsBaseUrl;
    final uidChanged = _loadedUid != customerUid;

    if (!configChanged && !uidChanged && _providers.isNotEmpty) {
      return;
    }

    await loadProviders(
      config,
      idToken: idToken,
      customerUid: customerUid,
    );
  }

  Future<void> loadProviders(
    FirebaseProjectConfig config, {
    String? idToken,
    String? customerUid,
  }) async {
    _lastConfig = config;
    _loadedUid = customerUid;
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    await _loadStoredQuoteRequests(customerUid);

    final hasBackend =
        (config.mode == TelemetryConnectionMode.firebaseRealtimeDb &&
                config.hasDatabaseUrl) ||
            config.normalizedFunctionsBaseUrl.isNotEmpty;

    if (!hasBackend) {
      // Unconfigured development mode: expose clearly labelled sample providers
      // only when allowed; never show fake company details in release/production.
      if (allowDevelopmentSamples) {
        _providers = kSampleCleaningProviders;
        _isShowingSampleDirectory = true;
      } else {
        _providers = const [];
        _isShowingSampleDirectory = false;
      }
      _isLoading = false;
      notifyListeners();
      return;
    }

    try {
      final fetched = await _repository.fetchVerifiedProviders(
        config,
        idToken: idToken,
      );
      // Production backend mode: strictly display verified backend entries only.
      _providers = fetched
          .where((p) => p.isVerified && !p.isSampleData && p.active)
          .toList(growable: false);
      _isShowingSampleDirectory = false;
    } catch (e) {
      _errorMessage =
          'Unable to load verified service providers from backend ($e).';
      _providers = const [];
      _isShowingSampleDirectory = false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  void setCategoryFilter(CleaningServiceCategory? category) {
    if (_selectedCategory == category) return;
    _selectedCategory = category;
    notifyListeners();
  }

  Future<ServiceQuoteRequest> submitQuoteRequest({
    required CleaningServiceProvider provider,
    required String customerName,
    required String customerEmail,
    required String siteLabel,
    required List<CleaningServiceCategory> requestedServices,
    required String notes,
    String? customerUid,
    String? idToken,
  }) async {
    final now = DateTime.now();
    final draft = ServiceQuoteRequest(
      id: 'qr_${now.microsecondsSinceEpoch}',
      providerId: provider.id,
      providerName: provider.companyName,
      customerUid: customerUid,
      customerName: customerName.trim(),
      customerEmail: customerEmail.trim(),
      siteLabel: siteLabel.trim(),
      requestedServices: List.unmodifiable(requestedServices),
      notes: notes.trim(),
      createdAt: now,
      status: ServiceQuoteStatus.draftPendingBackend,
    );

    ServiceQuoteStatus resolvedStatus = ServiceQuoteStatus.draftPendingBackend;
    if (isBackendConfigured) {
      try {
        resolvedStatus = await _repository.submitQuoteRequest(
          _lastConfig,
          draft,
          idToken: idToken,
        );
      } catch (_) {
        resolvedStatus = ServiceQuoteStatus.draftPendingBackend;
      }
    }

    final saved = draft.copyWith(status: resolvedStatus);
    _quoteRequests = [saved, ..._quoteRequests];
    await _persistQuoteRequests(customerUid);
    notifyListeners();
    return saved;
  }

  Future<ServiceQuoteRequest> recordExternalContactInitiated({
    required CleaningServiceProvider provider,
    required String customerName,
    required String customerEmail,
    required String siteLabel,
    required String contactChannel,
    String? customerUid,
  }) async {
    final now = DateTime.now();
    final entry = ServiceQuoteRequest(
      id: 'ct_${now.microsecondsSinceEpoch}',
      providerId: provider.id,
      providerName: provider.companyName,
      customerUid: customerUid,
      customerName: customerName.trim(),
      customerEmail: customerEmail.trim(),
      siteLabel: siteLabel.trim(),
      requestedServices: provider.offeredServices.take(1).toList(),
      notes: 'Customer initiated contact via $contactChannel',
      createdAt: now,
      status: ServiceQuoteStatus.contactOpenedNotBooked,
    );
    _quoteRequests = [entry, ..._quoteRequests];
    await _persistQuoteRequests(customerUid);
    notifyListeners();
    return entry;
  }

  Future<void> _loadStoredQuoteRequests(String? customerUid) async {
    final prefs = await SharedPreferences.getInstance();
    final rawList = prefs.getStringList(_storageKey(customerUid)) ?? const [];
    final parsed = <ServiceQuoteRequest>[];
    for (final raw in rawList) {
      try {
        final json = jsonDecode(raw);
        if (json is Map<String, dynamic>) {
          final item = ServiceQuoteRequest.fromJson(json);
          if (item != null) parsed.add(item);
        }
      } catch (_) {}
    }
    _quoteRequests = parsed;
  }

  Future<void> _persistQuoteRequests(String? customerUid) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = _quoteRequests
        .take(25)
        .map((r) => jsonEncode(r.toJson()))
        .toList(growable: false);
    await prefs.setStringList(_storageKey(customerUid), encoded);
  }

  void clearInMemorySessionOnLogout() {
    _quoteRequests = const [];
    _loadedUid = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _repository.close();
    super.dispose();
  }
}
