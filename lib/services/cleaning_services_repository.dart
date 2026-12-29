import 'dart:convert';
import 'dart:io';

import '../models/cleaning_service_provider.dart';
import '../models/firebase_config.dart';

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
  final HttpClient _httpClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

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

    final req = await _httpClient.getUrl(uri);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (idToken != null && idToken.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
    }

    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await utf8.decodeStream(res);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw HttpException(
        'Failed to load cleaning providers (HTTP ${res.statusCode})',
        uri: uri,
      );
    }

    final trimmed = body.trim();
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
    final req = usePut
        ? await _httpClient.putUrl(uri)
        : await _httpClient.postUrl(uri);
    req.headers.contentType = ContentType.json;
    if (idToken != null && idToken.isNotEmpty) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
    }
    req.write(jsonEncode(request.toJson()));

    final res = await req.close().timeout(const Duration(seconds: 8));
    await utf8.decodeStream(res);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return ServiceQuoteStatus.submittedToBackend;
    }
    return ServiceQuoteStatus.draftPendingBackend;
  }

  @override
  void close() {
    _httpClient.close(force: true);
  }
}
