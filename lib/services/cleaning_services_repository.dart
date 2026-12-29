import 'dart:convert';

import '../models/cleaning_service_provider.dart';
import '../models/firebase_config.dart';
import 'platform_http.dart';

/// Repository abstraction for retrieving verified cleaning providers and
/// dispatching customer quote requests to Firebase or a backend API without
/// requiring Flutter code changes to add, update, or remove providers.
abstract class CleaningServicesRepository {
  Future<List<CleaningServiceProvider>> fetchVerifiedProviders(
    FirebaseProjectConfig config, {
    String? idToken,
  });

  Future<ServiceQuoteStatus> submitQuoteRequest(
    FirebaseProjectConfig config,
    ServiceQuoteRequest request, {
    String? idToken,
  });

  void close() {}
}

class FirebaseCleaningServicesRepository implements CleaningServicesRepository {
  Uri? _providersUri(FirebaseProjectConfig config, {String? idToken}) {
    final backendBase = config.normalizedFunctionsBaseUrl;
    if (backendBase.isNotEmpty) {
      return Uri.parse('$backendBase/cleaning-providers');
    }
    if (!config.hasDatabaseUrl) return null;
    final dbUrl = config.normalizedDatabaseUrl;
    final authQuery = (idToken != null && idToken.isNotEmpty)
        ? '?auth=${Uri.encodeQueryComponent(idToken)}'
        : '';
    return Uri.parse('$dbUrl/service_providers.json$authQuery');
  }

  Uri? _quoteUri(
    FirebaseProjectConfig config,
    ServiceQuoteRequest request, {
    String? idToken,
  }) {
    final backendBase = config.normalizedFunctionsBaseUrl;
    if (backendBase.isNotEmpty) {
      return Uri.parse('$backendBase/quote-requests');
    }
    if (!config.hasDatabaseUrl || request.customerUid == null) return null;
    final dbUrl = config.normalizedDatabaseUrl;
    final authQuery = (idToken != null && idToken.isNotEmpty)
        ? '?auth=${Uri.encodeQueryComponent(idToken)}'
        : '';
    return Uri.parse(
      '$dbUrl/service_quote_requests/${request.customerUid}/${request.id}.json$authQuery',
    );
  }

  @override
  Future<List<CleaningServiceProvider>> fetchVerifiedProviders(
    FirebaseProjectConfig config, {
    String? idToken,
  }) async {
    final uri = _providersUri(config, idToken: idToken);
    if (uri == null) return const [];

    final res = await performPlatformHttp(
      method: 'GET',
      uri: uri,
      headers: {
        'Accept': 'application/json',
        if (idToken != null && idToken.isNotEmpty)
          'Authorization': 'Bearer $idToken',
      },
      timeout: const Duration(seconds: 8),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw PlatformHttpException(
        'Failed to load cleaning providers (HTTP ${res.statusCode})',
      );
    }

    final trimmed = res.body.trim();
    if (trimmed.isEmpty || trimmed == 'null') return const [];
    final decoded = jsonDecode(trimmed);

    final parsed = <CleaningServiceProvider>[];
    if (decoded is Map<String, dynamic>) {
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          final provider = CleaningServiceProvider.fromJson(
            entry.key,
            entry.value as Map<String, dynamic>,
          );
          if (provider != null &&
              provider.isVerified &&
              !provider.isSampleData &&
              provider.active) {
            parsed.add(provider);
          }
        }
      }
    } else if (decoded is List) {
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final id = (item['id'] ?? '').toString().trim();
          if (id.isEmpty) continue;
          final provider = CleaningServiceProvider.fromJson(id, item);
          if (provider != null &&
              provider.isVerified &&
              !provider.isSampleData &&
              provider.active) {
            parsed.add(provider);
          }
        }
      }
    }
    return List.unmodifiable(parsed);
  }

  @override
  Future<ServiceQuoteStatus> submitQuoteRequest(
    FirebaseProjectConfig config,
    ServiceQuoteRequest request, {
    String? idToken,
  }) async {
    final uri = _quoteUri(config, request, idToken: idToken);
    if (uri == null) {
      return ServiceQuoteStatus.draftPendingBackend;
    }

    final usePut = uri.path.endsWith('.json');
    final res = await performPlatformHttp(
      method: usePut ? 'PUT' : 'POST',
      uri: uri,
      headers: {
        'Content-Type': 'application/json',
        if (idToken != null && idToken.isNotEmpty)
          'Authorization': 'Bearer $idToken',
      },
      body: jsonEncode(request.toJson()),
      timeout: const Duration(seconds: 8),
    );
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return ServiceQuoteStatus.submittedToBackend;
    }
    return ServiceQuoteStatus.draftPendingBackend;
  }

  @override
  void close() {}
}
