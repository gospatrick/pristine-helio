import 'dart:async';
import 'dart:convert';
import 'dart:io';

class PlatformHttpResponse {
  final int statusCode;
  final String body;

  const PlatformHttpResponse({
    required this.statusCode,
    required this.body,
  });
}

class PlatformHttpException implements Exception {
  final String message;
  final bool isTimeout;
  final bool isNoRouteToHost;
  final bool isNetworkError;

  const PlatformHttpException(
    this.message, {
    this.isTimeout = false,
    this.isNoRouteToHost = false,
    this.isNetworkError = false,
  });

  @override
  String toString() => message;
}

class PlatformSseHandle {
  final Future<void> Function() _closeFn;

  const PlatformSseHandle(this._closeFn);

  Future<void> close() => _closeFn();
}

bool _isNoRouteSocketError(SocketException e) {
  final msg = e.message.toLowerCase();
  final osMsg = (e.osError?.message ?? '').toLowerCase();
  final code = e.osError?.errorCode;
  return msg.contains('no route to host') ||
      msg.contains('network is unreachable') ||
      msg.contains('host is down') ||
      msg.contains('failed host lookup') ||
      osMsg.contains('no route to host') ||
      osMsg.contains('unreachable') ||
      code == 113 ||
      code == 101 ||
      code == 10065 ||
      code == 10051;
}

Future<PlatformHttpResponse> performPlatformHttp({
  required String method,
  required Uri uri,
  Map<String, String> headers = const <String, String>{},
  String? body,
  Duration timeout = const Duration(seconds: 8),
  bool persistentConnection = true,
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final HttpClientRequest req;
    switch (method.toUpperCase()) {
      case 'POST':
        req = await client.postUrl(uri).timeout(timeout);
        break;
      case 'PUT':
        req = await client.putUrl(uri).timeout(timeout);
        break;
      case 'PATCH':
        req = await client.patchUrl(uri).timeout(timeout);
        break;
      case 'DELETE':
        req = await client.deleteUrl(uri).timeout(timeout);
        break;
      default:
        req = await client.getUrl(uri).timeout(timeout);
        break;
    }
    req.persistentConnection = persistentConnection;
    headers.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      req.write(body);
    }
    final resp = await req.close().timeout(timeout);
    final respBody = await utf8.decoder.bind(resp).join().timeout(timeout);
    return PlatformHttpResponse(statusCode: resp.statusCode, body: respBody);
  } on TimeoutException catch (e) {
    throw PlatformHttpException(
      'Request timed out: ${e.message ?? timeout.inSeconds}',
      isTimeout: true,
    );
  } on SocketException catch (e) {
    throw PlatformHttpException(
      e.message,
      isNoRouteToHost: _isNoRouteSocketError(e),
      isNetworkError: true,
    );
  } on HttpException catch (e) {
    throw PlatformHttpException(e.message, isNetworkError: true);
  } finally {
    client.close(force: true);
  }
}

Future<PlatformSseHandle> openPlatformSse({
  required Uri uri,
  required void Function(String eventName, String rawData) onEvent,
  required void Function(Object error) onError,
  required void Function() onDone,
  Duration connectTimeout = const Duration(seconds: 15),
  int maxRedirects = 5,
}) async {
  final client = HttpClient()..connectionTimeout = connectTimeout;
  try {
    var currentUri = uri;
    HttpClientResponse? finalResp;

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final req = await client.getUrl(currentUri).timeout(connectTimeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      final resp = await req.close().timeout(connectTimeout);

      final code = resp.statusCode;
      final isRedirect = code == HttpStatus.movedPermanently ||
          code == HttpStatus.found ||
          code == HttpStatus.seeOther ||
          code == HttpStatus.temporaryRedirect ||
          code == HttpStatus.permanentRedirect;
      if (!isRedirect) {
        finalResp = resp;
        break;
      }

      final location = resp.headers.value(HttpHeaders.locationHeader);
      await resp.drain<void>();
      if (location == null || location.trim().isEmpty) {
        throw const PlatformHttpException(
          'Firebase Realtime Database returned a redirect without a Location header.',
          isNetworkError: true,
        );
      }
      currentUri = currentUri.resolve(location.trim());
    }

    if (finalResp == null) {
      throw const PlatformHttpException(
        'Firebase Realtime Database exceeded the maximum SSE redirect limit.',
        isNetworkError: true,
      );
    }

    if (finalResp.statusCode != HttpStatus.ok) {
      final code = finalResp.statusCode;
      await finalResp.drain<void>();
      client.close(force: true);
      throw PlatformHttpException('HTTP $code', isNetworkError: false);
    }

    String? currentEvent;
    final dataBuffer = StringBuffer();
    final sub = finalResp
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (String line) {
        if (line.isEmpty) {
          final evName = currentEvent?.trim();
          if (evName != null && evName.isNotEmpty) {
            onEvent(evName, dataBuffer.toString());
          }
          currentEvent = null;
          dataBuffer.clear();
          return;
        }
        if (line.startsWith('event:')) {
          currentEvent = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          dataBuffer.write(line.substring(5).trim());
        }
      },
      onError: onError,
      onDone: onDone,
    );

    return PlatformSseHandle(() async {
      await sub.cancel();
      try {
        client.close(force: true);
      } catch (_) {}
    });
  } catch (e) {
    client.close(force: true);
    rethrow;
  }
}

Future<void> launchExternalUrlPlatform(Uri uri) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return;
  }
  if (Platform.isWindows) {
    await Process.start(
      'cmd',
      ['/c', 'start', '', uri.toString()],
      mode: ProcessStartMode.detached,
    );
  }
}

Future<void> openWindowsWifiSettingsPlatform() async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return;
  }
  if (Platform.isWindows) {
    await Process.run(
      'cmd',
      const ['/c', 'start', 'ms-settings:network-wifi'],
    );
  }
}
