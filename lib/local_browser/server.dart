import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../remote/models.dart' show isLanAddress, randomToken;
import 'models.dart';
import 'page.dart';

const _maxBody = 1024;
const _pairLife = Duration(minutes: 2);
const _sessionIdle = Duration(minutes: 15);
const _sessionLife = Duration(hours: 1);

Future<LocalBrowserControl> openLocalBrowser(
  LocalBrowserHandler handler, {
  Duration Function()? elapsed,
}) async {
  // Never use anyIPv4, a LAN interface, a public tunnel or port forwarding.
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final clock = Stopwatch()..start();
  return _LocalBrowserServer(
    server, handler, elapsed ?? () => clock.elapsed,
    Uri(scheme: 'http', host: '127.0.0.1', port: server.port),
    (remote) => remote.isLoopback,
  );
}

// Review-only transport preflight. It is not connected to the application UI.
// A caller must provide a real trusted certificate covering the chosen IP and
// exact allowed clients. There is no wildcard, public address, TLS bypass,
// port forwarding, browser arming or shutdown route.
Future<LocalBrowserControl> openTrustedLanBrowserReview(
  LocalBrowserHandler handler, {
  required InternetAddress selectedInterface,
  required SecurityContext tls,
  required Set<String> allowedClientAddresses,
  Duration Function()? elapsed,
}) async {
  bool privateIPv4(String value) =>
      isLanAddress(value) &&
      !value.startsWith('127.') &&
      !value.startsWith('169.254.');
  final hosts = Set<String>.unmodifiable(allowedClientAddresses);
  if (selectedInterface.type != InternetAddressType.IPv4 ||
      !privateIPv4(selectedInterface.address) ||
      hosts.isEmpty || hosts.length > 20 ||
      hosts.any((value) => !privateIPv4(value))) {
    throw ArgumentError('Select a private IPv4 interface and explicit private client addresses.');
  }
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  if (!interfaces.any((item) => item.addresses.any(
      (address) => address.address == selectedInterface.address))) {
    throw ArgumentError('Interface is not assigned to this computer.');
  }
  final server = await HttpServer.bindSecure(selectedInterface, 0, tls);
  final clock = Stopwatch()..start();
  return _LocalBrowserServer(
    server, handler, elapsed ?? () => clock.elapsed,
    Uri(scheme: 'https', host: selectedInterface.address, port: server.port),
    (remote) => hosts.contains(remote.address),
  );
}

class _LocalBrowserServer implements LocalBrowserControl {
  _LocalBrowserServer(this._server, this._handler, this._elapsed, this.address, this._allowedRemote) {
    _server.idleTimeout = const Duration(seconds: 5);
    issuePairingCode();
    _server.listen(_receive);
  }

  final HttpServer _server;
  final LocalBrowserHandler _handler;
  final Duration Function() _elapsed;
  final bool Function(InternetAddress) _allowedRemote;
  String? _code;
  String? _token;
  Duration _pairExpires = Duration.zero;
  Duration _sessionExpires = Duration.zero;
  Duration _lastUsed = Duration.zero;
  int _attempts = 0, _active = 0;
  bool _closed = false, _handling = false;

  @override
  final Uri address;

  @override
  String? get pairingCode =>
      !_closed && _elapsed() < _pairExpires ? _code : null;

  @override
  bool get paired =>
      !_closed && _token != null &&
      _elapsed() < _sessionExpires &&
      _elapsed() - _lastUsed < _sessionIdle;

  @override
  void issuePairingCode() {
    if (_closed) throw StateError('Local browser control is closed.');
    _token = null;
    _code = randomToken(16);
    _pairExpires = _elapsed() + _pairLife;
    _attempts = 0;
  }

  bool _same(String? actual, String? expected) {
    if (actual == null || expected == null || actual.length != expected.length) {
      return false;
    }
    var different = 0;
    for (var i = 0; i < actual.length; i++) {
      different |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return different == 0;
  }

  void _headers(HttpResponse response) {
    final headers = response.headers;
    headers.set('Cache-Control', 'no-store, max-age=0');
    headers.set('Content-Security-Policy',
        "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
    headers.set('X-Content-Type-Options', 'nosniff');
    headers.set('X-Frame-Options', 'DENY');
    headers.set('Referrer-Policy', 'no-referrer');
    headers.set('Cross-Origin-Resource-Policy', 'same-origin');
  }

  void _json(HttpResponse response, int status, Map<String, Object?> data) {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(data));
  }

  Future<Map<String, Object?>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json' ||
        request.contentLength < 1 || request.contentLength > _maxBody) {
      throw const FormatException('Invalid local request.');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 2)).forEach((chunk) {
      if (bytes.length + chunk.length > _maxBody) {
        throw const FormatException('Request too large.');
      }
      bytes.addAll(chunk);
    }).timeout(const Duration(seconds: 3));
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Expected request object.');
    }
    return decoded;
  }

  Future<void> _receive(HttpRequest request) async {
    final response = request.response;
    _headers(response);
    var counted = false;
    try {
      final host = request.headers.value(HttpHeaders.hostHeader);
      final remote = request.connectionInfo?.remoteAddress;
      final origin = request.headers.value('origin');
      final fetchSite = request.headers.value('sec-fetch-site');
      if (_closed || remote == null || !_allowedRemote(remote) ||
          host != '${address.host}:${address.port}' ||
          request.uri.hasQuery || request.uri.hasFragment ||
          (origin != null && origin != address.origin) ||
          (fetchSite != null && fetchSite != 'same-origin' && fetchSite != 'none')) {
        _json(response, HttpStatus.forbidden, {'error': 'Local origin required.'});
        return;
      }
      if (_active >= 12) {
        _json(response, HttpStatus.tooManyRequests, {'error': 'Too many requests.'});
        return;
      }
      _active++;
      counted = true;
      final path = request.uri.path;
      if (request.method == 'GET') {
        final asset = switch (path) {
          '/' => (ContentType.html, localBrowserHtml),
          '/app.js' => (ContentType('application', 'javascript', charset: 'utf-8'), localBrowserJs),
          '/style.css' => (ContentType('text', 'css', charset: 'utf-8'), localBrowserCss),
          _ => null,
        };
        if (asset == null) {
          _json(response, HttpStatus.notFound, {'error': 'Not found.'});
        } else {
          response.headers.contentType = asset.$1;
          response.write(asset.$2);
        }
        return;
      }
      // Strict same-origin JSON POST, even for status. Native LAN protocol
      // remains separate and does not route to this server.
      if (request.method != 'POST' || origin != address.origin ||
          (fetchSite != null && fetchSite != 'same-origin')) {
        _json(response, HttpStatus.forbidden, {'error': 'Same-origin POST required.'});
        return;
      }
      if (path == '/pair') {
        if (pairingCode == null || _attempts >= 5) {
          _json(response, HttpStatus.forbidden, {'error': 'Request a new code on the desktop.'});
          return;
        }
        final currentCode = _code;
        final body = await _body(request);
        if (_closed || currentCode != pairingCode || _attempts >= 5) {
          _json(response, HttpStatus.forbidden, {'error': 'Request a new code on the desktop.'});
          return;
        }
        _attempts++;
        if (body.length != 1 || body['code'] is! String ||
            !_same(body['code'] as String, currentCode)) {
          if (_attempts >= 5) _code = null;
          _json(response, HttpStatus.unauthorized, {'error': 'Incorrect pairing code.'});
          return;
        }
        _code = null;
        final token = randomToken(32);
        _token = token;
        _lastUsed = _elapsed();
        _sessionExpires = _lastUsed + _sessionLife;
        _json(response, HttpStatus.ok, {'token': token});
        return;
      }
      if (path != '/command') {
        _json(response, HttpStatus.notFound, {'error': 'Not found.'});
        return;
      }
      final token = _token;
      if (!paired || !_same(request.headers.value(HttpHeaders.authorizationHeader), 'Bearer $token')) {
        _json(response, HttpStatus.unauthorized, {'error': 'Pair this browser again.'});
        return;
      }
      final body = await _body(request);
      final command = switch (body['command']) {
        'status' => LocalBrowserCommand.status,
        'setIdle' => LocalBrowserCommand.setIdle,
        'setSchedule' => LocalBrowserCommand.setSchedule,
        'clearSchedule' => LocalBrowserCommand.clearSchedule,
        'stop' => LocalBrowserCommand.stop,
        _ => null,
      };
      final hasValue = command == LocalBrowserCommand.setIdle ||
          command == LocalBrowserCommand.setSchedule;
      final value = body['value'];
      if (command == null || body.length != (hasValue ? 2 : 1) ||
          (command == LocalBrowserCommand.setIdle && !(value is int && value >= 1 && value <= 3599)) ||
          (command == LocalBrowserCommand.setSchedule && !(value is String && value.length <= 32))) {
        _json(response, HttpStatus.badRequest, {'error': 'Unsupported configuration command.'});
        return;
      }
      if (!paired || _token != token) {
        _json(response, HttpStatus.unauthorized, {'error': 'Pair this browser again.'});
        return;
      }
      if (_handling) {
        _json(response, HttpStatus.conflict, {'error': 'Desktop is busy. Try again.'});
        return;
      }
      _lastUsed = _elapsed();
      _handling = true;
      try {
        final result = await _handler(command, value);
        if (!_closed && _token == token && paired) {
          _json(response, HttpStatus.ok, result);
        } else {
          _json(response, HttpStatus.unauthorized, {'error': 'Session was revoked.'});
        }
      } finally {
        _handling = false;
      }
    } catch (_) {
      _json(response, HttpStatus.badRequest, {'error': 'Invalid local request.'});
    } finally {
      if (counted) _active--;
      try { await response.close(); } catch (_) {}
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    _token = null;
    _code = null;
    await _server.close(force: true);
  }
}
