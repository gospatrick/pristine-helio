import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/sensor_reading.dart';

/// Categorized error states for ESP32 Wi-Fi communication.
enum Esp32ErrorType {
  invalidConfig,
  noRouteToHost,
  timeout,
  network,
  httpStatus,
  invalidJson,
}

class Esp32Exception implements Exception {
  final Esp32ErrorType type;
  final String message;
  final String? suggestion;
  final int? statusCode;

  const Esp32Exception(
    this.type,
    this.message, {
    this.suggestion,
    this.statusCode,
  });

  @override
  String toString() => 'Esp32Exception(${type.name}): $message';
}

/// Connection configuration for an ESP32 node on the local Wi-Fi network.
class Esp32Config {
  final String ipAddress;
  final int port;
  final String endpointPath;
  final Duration timeout;

  const Esp32Config({
    required this.ipAddress,
    this.port = 80,
    this.endpointPath = '/api/sensors',
    this.timeout = const Duration(seconds: 5),
  });

  Esp32Config copyWith({
    String? ipAddress,
    int? port,
    String? endpointPath,
    Duration? timeout,
  }) {
    return Esp32Config(
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      endpointPath: endpointPath ?? this.endpointPath,
      timeout: timeout ?? this.timeout,
    );
  }

  /// Validates an IPv4 address (0..255 per octet) or clean hostname without scheme/spaces.
  static bool isValidHost(String host) {
    final trimmed = host.trim();
    if (trimmed.isEmpty ||
        trimmed.contains(' ') ||
        trimmed.contains('://') ||
        trimmed.contains('/')) {
      return false;
    }

    final ipv4 = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
    final match = ipv4.firstMatch(trimmed);
    if (match != null) {
      for (var i = 1; i <= 4; i++) {
        final octet = int.tryParse(match.group(i)!);
        if (octet == null || octet < 0 || octet > 255) return false;
      }
      return true;
    }

    // Allow mDNS / LAN hostnames such as esp32-solar.local
    final hostname = RegExp(
      r'^[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?)*$',
    );
    return hostname.hasMatch(trimmed);
  }

  Uri buildUri() {
    final host = ipAddress.trim();
    if (!isValidHost(host)) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Enter a valid ESP32 IPv4 address or hostname.',
      );
    }
    if (port < 1 || port > 65535) {
      throw const Esp32Exception(
        Esp32ErrorType.invalidConfig,
        'Port must be between 1 and 65535.',
      );
    }
    final rawPath = endpointPath.trim();
    final normalizedPath = rawPath.isEmpty
        ? '/api/sensors'
        : (rawPath.startsWith('/') ? rawPath : '/$rawPath');

    return Uri(
      scheme: 'http',
      host: host,
      port: port,
      path: normalizedPath,
    );
  }
}

/// Granular status for the interactive connection test diagnostic.
enum ConnectionDiagnosticStatus {
  success,
  noRouteToHost,
  timeout,
  httpError,
  invalidJson,
  invalidConfig,
  unknownError,
}

/// Detailed result of an ESP32 connection test with actionable troubleshooting advice.
class ConnectionTestResult {
  final ConnectionDiagnosticStatus status;
  final bool isSuccess;
  final String title;
  final String message;
  final String? suggestion;
  final int? statusCode;
  final Duration? latency;
  final SensorReading? reading;
  final Uri? endpoint;
  final DateTime testedAt;

  const ConnectionTestResult({
    required this.status,
    required this.isSuccess,
    required this.title,
    required this.message,
    this.suggestion,
    this.statusCode,
    this.latency,
    this.reading,
    this.endpoint,
    required this.testedAt,
  });

  String get latencyText => latency == null ? '' : '${latency!.inMilliseconds} ms';
}

/// Evaluates whether a network error indicates an unreachable host or missing route.
bool isNoRouteToHostError(dynamic error) {
  final text = error.toString().toLowerCase();
  return text.contains('no route to host') ||
      text.contains('os error: no route to host') ||
      text.contains('errno = 113') ||
      text.contains('113') ||
      text.contains('ehostunreach') ||
      text.contains('enetunreach') ||
      text.contains('network is unreachable') ||
      text.contains('host is down') ||
      text.contains('failed host lookup');
}

/// Transport interface separating Wi-Fi HTTP I/O from [Esp32Provider] state.
abstract class Esp32Transport {
  Future<SensorReading> fetchReading(Esp32Config config);
  Future<ConnectionTestResult> testConnection(Esp32Config config);
  void close();
}

const String _kNoRouteAdvice =
    'No network route to ESP32.\n'
    '1. Connect your phone/PC to the ESP32 Wi-Fi network (AP/SoftAP).\n'
    '2. If Android displays "Wi-Fi has no internet access", choose "Stay connected".\n'
    '3. If mobile/cellular data is active, Android may route requests through cellular — try temporarily disabling mobile data.';

const String _kTimeoutAdvice =
    'Connection timed out.\n'
    '1. Confirm the ESP32 is powered on and within Wi-Fi range.\n'
    '2. Check if the ESP32 IP address or port has changed.\n'
    '3. Ensure no local firewall is blocking HTTP port 80.';

/// Default HTTP/JSON client for polling an ESP32 over local Wi-Fi.
class HttpEsp32Transport implements Esp32Transport {
  final HttpClient? _injectedClient;
  bool _closed = false;

  HttpEsp32Transport({HttpClient? client}) : _injectedClient = client;

  void _log(String message) {
    if (kDebugMode) {
      debugPrint('[ESP32 HTTP] $message');
    }
  }

  @override
  Future<SensorReading> fetchReading(Esp32Config config) async {
    if (_closed) {
      throw const Esp32Exception(
        Esp32ErrorType.network,
        'ESP32 HTTP transport has been closed.',
      );
    }

    final uri = config.buildUri();
    final ownsClient = _injectedClient == null;
    final client = _injectedClient ?? HttpClient();
    client.connectionTimeout = config.timeout;

    _log('HTTP request URL: $uri');

    try {
      final request = await client.getUrl(uri).timeout(config.timeout);
      request.persistentConnection = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(
        HttpHeaders.cacheControlHeader,
        'no-cache, no-store, must-revalidate',
      );
      request.headers.set('Pragma', 'no-cache');

      final response = await request.close().timeout(config.timeout);
      _log('HTTP response status: ${response.statusCode} ($uri)');

      if (response.statusCode != HttpStatus.ok) {
        await response.drain<void>().timeout(config.timeout);
        final msg = 'ESP32 returned HTTP ${response.statusCode}.';
        _log('Error: $msg');
        throw Esp32Exception(
          Esp32ErrorType.httpStatus,
          msg,
          statusCode: response.statusCode,
          suggestion: 'Check if endpoint path is correct (default: /api/sensors).',
        );
      }

      final body =
          await utf8.decoder.bind(response).join().timeout(config.timeout);
      _log('JSON response: $body');

      final dynamic decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        const msg = 'ESP32 response must be a JSON object.';
        _log('Error: $msg');
        throw const Esp32Exception(Esp32ErrorType.invalidJson, msg);
      }

      final reading = SensorReading.fromJson(decoded);
      _log(
        'Parsed temperature=${reading.ambientTemperature} °C, '
        'humidity=${reading.humidity} %',
      );
      return reading;
    } on Esp32Exception catch (e) {
      _log('Request failed: ${e.message}');
      rethrow;
    } on TimeoutException {
      final msg = 'Timed out connecting to ${uri.host}:${uri.port}.';
      _log('Request error: $msg');
      throw Esp32Exception(
        Esp32ErrorType.timeout,
        msg,
        suggestion: _kTimeoutAdvice,
      );
    } on SocketException catch (e) {
      if (isNoRouteToHostError(e)) {
        final msg = 'Cannot reach ${uri.host}:${uri.port} (No route to host).';
        _log('Request error: $msg');
        throw Esp32Exception(
          Esp32ErrorType.noRouteToHost,
          msg,
          suggestion: _kNoRouteAdvice,
        );
      }
      final msg = 'Cannot reach ${uri.host}:${uri.port} (${e.message}).';
      _log('Request error: $msg');
      throw Esp32Exception(
        Esp32ErrorType.network,
        msg,
        suggestion: 'Check that the ESP32 is powered on and connected to the same Wi-Fi network.',
      );
    } on FormatException catch (e) {
      final msg = 'Invalid ESP32 sensor payload: ${e.message}';
      _log('Request error: $msg');
      throw Esp32Exception(
        Esp32ErrorType.invalidJson,
        msg,
        suggestion: 'Ensure the ESP32 firmware returns valid JSON format.',
      );
    } catch (e) {
      if (isNoRouteToHostError(e)) {
        final msg = 'Cannot reach ${uri.host}:${uri.port} (No route to host).';
        _log('Request error: $msg');
        throw Esp32Exception(
          Esp32ErrorType.noRouteToHost,
          msg,
          suggestion: _kNoRouteAdvice,
        );
      }
      final msg = 'Unexpected ESP32 communication error: $e';
      _log('Request error: $msg');
      throw Esp32Exception(Esp32ErrorType.network, msg);
    } finally {
      if (ownsClient) {
        client.close(force: true);
      }
    }
  }

  @override
  Future<ConnectionTestResult> testConnection(Esp32Config config) async {
    final testedAt = DateTime.now();
    Uri? uri;
    try {
      uri = config.buildUri();
    } on Esp32Exception catch (e) {
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.invalidConfig,
        isSuccess: false,
        title: 'Invalid Configuration',
        message: e.message,
        suggestion: 'Enter a valid IPv4 address (e.g. 10.49.238.173) and port (e.g. 80).',
        testedAt: testedAt,
      );
    }

    final stopwatch = Stopwatch()..start();
    try {
      final reading = await fetchReading(config);
      stopwatch.stop();
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.success,
        isSuccess: true,
        title: 'Connection Successful',
        message:
            'Connected to ESP32 at ${uri.host}:${uri.port}${uri.path}. '
            'Received valid telemetry (${reading.ambientTemperature?.toStringAsFixed(1) ?? "--"} °C, '
            '${reading.humidity?.toStringAsFixed(1) ?? "--"} % RH).',
        latency: stopwatch.elapsed,
        reading: reading,
        endpoint: uri,
        testedAt: testedAt,
      );
    } on Esp32Exception catch (e) {
      stopwatch.stop();
      switch (e.type) {
        case Esp32ErrorType.noRouteToHost:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.noRouteToHost,
            isSuccess: false,
            title: 'ESP32 Unreachable / No Route to Host',
            message: e.message,
            suggestion: e.suggestion ?? _kNoRouteAdvice,
            latency: stopwatch.elapsed,
            endpoint: uri,
            testedAt: testedAt,
          );
        case Esp32ErrorType.timeout:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.timeout,
            isSuccess: false,
            title: 'Connection Timed Out',
            message: e.message,
            suggestion: e.suggestion ?? _kTimeoutAdvice,
            latency: stopwatch.elapsed,
            endpoint: uri,
            testedAt: testedAt,
          );
        case Esp32ErrorType.httpStatus:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.httpError,
            isSuccess: false,
            title: 'HTTP Error (${e.statusCode ?? "Unknown"})',
            message: e.message,
            suggestion: e.suggestion ?? 'Verify the API endpoint path. The firmware provides /api/sensors.',
            statusCode: e.statusCode,
            latency: stopwatch.elapsed,
            endpoint: uri,
            testedAt: testedAt,
          );
        case Esp32ErrorType.invalidJson:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.invalidJson,
            isSuccess: false,
            title: 'Invalid JSON Response',
            message: e.message,
            suggestion: e.suggestion ?? 'Ensure the ESP32 endpoint returns JSON {"temperature": X, "humidity": Y}.',
            latency: stopwatch.elapsed,
            endpoint: uri,
            testedAt: testedAt,
          );
        case Esp32ErrorType.invalidConfig:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.invalidConfig,
            isSuccess: false,
            title: 'Invalid Configuration',
            message: e.message,
            suggestion: 'Verify the IP address and port format.',
            testedAt: testedAt,
          );
        case Esp32ErrorType.network:
          return ConnectionTestResult(
            status: ConnectionDiagnosticStatus.unknownError,
            isSuccess: false,
            title: 'Network Communication Error',
            message: e.message,
            suggestion: e.suggestion ?? 'Verify that your device and ESP32 are on the same Wi-Fi network.',
            latency: stopwatch.elapsed,
            endpoint: uri,
            testedAt: testedAt,
          );
      }
    } catch (e) {
      stopwatch.stop();
      if (isNoRouteToHostError(e)) {
        return ConnectionTestResult(
          status: ConnectionDiagnosticStatus.noRouteToHost,
          isSuccess: false,
          title: 'ESP32 Unreachable / No Route to Host',
          message: 'Cannot reach ${uri.host}:${uri.port} (No route to host).',
          suggestion: _kNoRouteAdvice,
          latency: stopwatch.elapsed,
          endpoint: uri,
          testedAt: testedAt,
        );
      }
      return ConnectionTestResult(
        status: ConnectionDiagnosticStatus.unknownError,
        isSuccess: false,
        title: 'Communication Error',
        message: 'Failed to communicate with ESP32: $e',
        suggestion: 'Verify Wi-Fi connection and ESP32 power status.',
        latency: stopwatch.elapsed,
        endpoint: uri,
        testedAt: testedAt,
      );
    }
  }

  @override
  void close() {
    _closed = true;
    _injectedClient?.close(force: true);
  }
}
