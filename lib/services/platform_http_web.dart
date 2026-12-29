import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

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

@JS('fetch')
external JSPromise<JSObject> _jsFetch(JSString url, [JSObject? init]);

@JS('window')
external JSObject get _jsWindow;

@JS('EventSource')
extension type _JSEventSource._(JSObject _) implements JSObject {
  external factory _JSEventSource(JSString url);
  external void close();
  external void addEventListener(JSString type, JSFunction listener);
}

Future<PlatformHttpResponse> performPlatformHttp({
  required String method,
  required Uri uri,
  Map<String, String> headers = const <String, String>{},
  String? body,
  Duration timeout = const Duration(seconds: 8),
  bool persistentConnection = true,
}) async {
  try {
    final init = JSObject();
    init['method'] = method.toUpperCase().toJS;
    if (headers.isNotEmpty) {
      final jsHeaders = JSObject();
      headers.forEach((k, v) {
        jsHeaders[k] = v.toJS;
      });
      init['headers'] = jsHeaders;
    }
    if (body != null) {
      init['body'] = body.toJS;
    }

    final resp = await _jsFetch(uri.toString().toJS, init).toDart.timeout(timeout);
    final status = (resp['status'] as JSNumber?)?.toDartInt ?? 0;
    final bodyPromise = resp.callMethod<JSPromise<JSString>>('text'.toJS);
    final respBody = (await bodyPromise.toDart.timeout(timeout)).toDart;
    return PlatformHttpResponse(statusCode: status, body: respBody);
  } on TimeoutException catch (e) {
    throw PlatformHttpException(
      'Request timed out: ${e.message ?? timeout.inSeconds}',
      isTimeout: true,
    );
  } catch (e) {
    throw PlatformHttpException(
      'Browser network request failed: $e',
      isNetworkError: true,
    );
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
  final source = _JSEventSource(uri.toString().toJS);
  final opened = Completer<void>();
  var closed = false;

  void safeClose() {
    if (closed) return;
    closed = true;
    try {
      source.close();
    } catch (_) {}
  }

  source.addEventListener(
    'open'.toJS,
    ((JSAny? _) {
      if (!opened.isCompleted) opened.complete();
    }).toJS,
  );

  for (final name in const ['put', 'patch', 'cancel', 'auth_revoked']) {
    source.addEventListener(
      name.toJS,
      ((JSAny? ev) {
        if (closed) return;
        final obj = ev as JSObject?;
        final data = (obj?['data'] as JSString?)?.toDart ?? '';
        onEvent(name, data);
      }).toJS,
    );
  }

  source.addEventListener(
    'error'.toJS,
    ((JSAny? _) {
      if (closed) return;
      if (!opened.isCompleted) {
        safeClose();
        opened.completeError(
          const PlatformHttpException(
            'Unable to open Firebase SSE stream in browser (check auth/rules).',
            isNetworkError: true,
          ),
        );
      } else {
        safeClose();
        onError('Browser EventSource connection interrupted.');
      }
    }).toJS,
  );

  try {
    await opened.future.timeout(connectTimeout);
  } catch (e) {
    safeClose();
    if (e is TimeoutException) {
      throw const PlatformHttpException(
        'Timed out opening Firebase SSE stream.',
        isTimeout: true,
      );
    }
    rethrow;
  }

  return PlatformSseHandle(() async {
    final wasOpen = !closed;
    safeClose();
    if (wasOpen) onDone();
  });
}

Future<void> launchExternalUrlPlatform(Uri uri) async {
  try {
    _jsWindow.callMethod<JSAny?>('open'.toJS, uri.toString().toJS, '_blank'.toJS);
  } catch (_) {}
}

Future<void> openWindowsWifiSettingsPlatform() async {}
