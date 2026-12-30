import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';

import 'models.dart';

const _probe = 'autoshut-discover-v1';
const _probeV2 = 'autoshut-discover-v2';
const _idsV2 = 'autoshut-ids-v2:';
const _maxBody = 4096;
const _timeout = Duration(seconds: 4);
final _cipher = AesGcm.with256bits();

String localDeviceName() => Platform.localHostname;

Future<List<String>> localAddresses() async {
  final interfaces = await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  );
  return <String>{
    for (final interface in interfaces)
      for (final address in interface.addresses)
        if (isLanAddress(address.address)) address.address,
  }.take(16).toList();
}

Future<RemoteHost> openRemoteHost(
  RemoteInvite invite,
  RemoteHandler handler, {
  int udpPort = discoveryPort,
  int httpPort = controlPort,
  bool initialCredential = true,
}) async {
  final server = await HttpServer.bind(InternetAddress.anyIPv4, httpPort);
  try {
    final discovery = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      udpPort,
    );
    return _LanHost(invite, handler, server, discovery, initialCredential);
  } catch (_) {
    await server.close(force: true);
    rethrow;
  }
}

Future<Map<String, String>> discoverHosts({
  String broadcast = '255.255.255.255',
  int udpPort = discoveryPort,
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  final found = <String, String>{};
  socket.broadcastEnabled = true;
  final subscription = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    // Windows or busy peers may deliver several datagrams in a single
    // readiness event. Drain every queued packet instead of one only.
    for (var i = 0; i < 256; i++) {
      final received = socket.receive();
      if (received == null) break;
      if (received.port != udpPort ||
          received.data.length > 600 ||
          !isLanAddress(received.address.address)) {
        continue;
      }
      final reply = ascii.decode(received.data, allowInvalid: true);
      final ids = reply.startsWith(_idsV2)
          ? reply.substring(_idsV2.length).split(',')
          : [reply];
      if (ids.length > 20 ||
          ids.any((id) => !RegExp(r'^[A-Za-z0-9_-]{22}==$').hasMatch(id))) {
        continue;
      }
      for (final id in ids) {
        if (found.length < 256) found[id] = received.address.address;
      }
    }
  });
  try {
    // A single v2 datagram advertises all approved credentials atomically,
    // while the v1 probe preserves discovery for older paired hosts.
    final destination = InternetAddress(broadcast);
    socket.send(ascii.encode(_probeV2), destination, udpPort);
    socket.send(ascii.encode(_probe), destination, udpPort);
    await Future<void>.delayed(const Duration(milliseconds: 650));
    return found;
  } finally {
    await subscription.cancel();
    socket.close();
  }
}

class _LanHost implements RemoteHost {
  _LanHost(
    this.invite,
    this._handler,
    this._server,
    this._discovery,
    bool initialCredential,
  ) {
    if (initialCredential) {
      _credentials[invite.id] = RemoteCredential('Initial controller', invite);
    }
    _server.idleTimeout = const Duration(seconds: 5);
    _server.listen(_receive);
    _discovery.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (var i = 0; i < 256; i++) {
        final received = _discovery.receive();
        if (received == null) break;
        if (!isLanAddress(received.address.address) ||
            received.data.length != _probe.length) {
          continue;
        }
        final probe = ascii.decode(received.data, allowInvalid: true);
        if (probe == _probeV2 && _credentials.isNotEmpty) {
          _discovery.send(
            ascii.encode('$_idsV2${_credentials.keys.join(',')}'),
            received.address,
            received.port,
          );
        } else if (probe == _probe) {
          for (final id in _credentials.keys) {
            _discovery.send(ascii.encode(id), received.address, received.port);
          }
        }
      }
    });
  }

  @override
  final RemoteInvite invite;
  final RemoteHandler _handler;
  final HttpServer _server;
  final RawDatagramSocket _discovery;
  // Tie one-use challenges to their requester and limit outstanding
  // challenges from a single LAN peer to preserve service for others.
  final _challenges = <String, ({String id, String address, int expires})>{};
  final _credentials = <String, RemoteCredential>{};

  @override
  List<RemoteCredential> get credentials =>
      List.unmodifiable(_credentials.values);

  @override
  RemoteCredential addCredential(String label) {
    final clean = label.trim();
    if (_closed ||
        clean.isEmpty ||
        clean.length > 48 ||
        _credentials.length >= 20) {
      throw StateError('Cannot add this controller.');
    }
    final credential = RemoteCredential(
      clean,
      RemoteInvite(
        randomToken(16),
        invite.name,
        randomToken(32),
        List.unmodifiable(invite.addresses),
      ),
    );
    _credentials[credential.invite.id] = credential;
    return credential;
  }

  @override
  bool revokeCredential(String id) {
    final removed = _credentials.remove(id) != null;
    _challenges.removeWhere((_, challenge) => challenge.id == id);
    return removed;
  }

  final _clock = Stopwatch()..start();
  bool _closed = false;

  Future<void> _receive(HttpRequest request) async {
    final response = request.response;
    response.headers.contentType = ContentType.text;
    try {
      final path = request.uri.pathSegments;
      final address = request.connectionInfo?.remoteAddress.address ?? '';
      final credential = path.length == 2 ? _credentials[path.first] : null;
      if (_closed ||
          !isLanAddress(address) ||
          credential == null ||
          // Do not accept browser-originated requests or cross-origin forms.
          request.headers.value('origin') != null ||
          request.headers.value('sec-fetch-site') != null) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      if (path.last == 'challenge' && request.method == 'GET') {
        final now = _clock.elapsedMilliseconds;
        _challenges.removeWhere((_, challenge) => challenge.expires < now);
        if (_challenges.length >= 256 ||
            _challenges.values
                    .where((item) => item.address == address)
                    .length >=
                16) {
          response.statusCode = HttpStatus.tooManyRequests;
          return;
        }
        final challenge = randomToken(24);
        _challenges[challenge] = (
          id: credential.invite.id,
          address: address,
          expires: now + 12000,
        );
        response.write(challenge);
        return;
      }
      if (request.method != 'POST' ||
          request.contentLength < 1 ||
          request.contentLength > _maxBody) {
        response.statusCode = HttpStatus.badRequest;
        return;
      }
      final challenge = path.last;
      final pending = _challenges[challenge];
      if (pending == null ||
          pending.id != credential.invite.id ||
          pending.address != address ||
          pending.expires < _clock.elapsedMilliseconds) {
        response.statusCode = HttpStatus.unauthorized;
        return;
      }
      final raw = await _read(request);
      final command = await _open(credential.invite, challenge, 'request', raw);
      final operation = RemoteCommand.values.byName(
        command['command'] as String,
      );
      // Consume only after authentication. No await between consuming and dispatch.
      if (_closed ||
          _credentials[credential.invite.id] != credential ||
          (_challenges.remove(challenge)?.expires ?? -1) <
              _clock.elapsedMilliseconds) {
        response.statusCode = HttpStatus.unauthorized;
        return;
      }
      final result = await _handler(operation);
      response.write(
        await _seal(credential.invite, challenge, 'response', result),
      );
    } catch (_) {
      response.statusCode = HttpStatus.badRequest;
    } finally {
      try {
        await response.close();
      } catch (_) {
        // A controller may have disconnected while the reply was in flight.
      }
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    _challenges.clear();
    _credentials.clear();
    _discovery.close();
    await _server.close(force: true);
  }
}

Future<Map<String, Object?>> sendCommand(
  RemoteInvite invite,
  String address,
  RemoteCommand command, {
  int httpPort = controlPort,
}) async {
  if (!isLanAddress(address)) {
    throw const FormatException('Expected a private IPv4 address.');
  }
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..findProxy = (_) => 'DIRECT';
  try {
    Future<HttpClientRequest> request(String method, String endpoint) => client
        .openUrl(
          method,
          Uri(
            scheme: 'http',
            host: address,
            port: httpPort,
            pathSegments: [invite.id, endpoint],
          ),
        )
        .timeout(_timeout);
    Future<String> finish(HttpClientRequest outgoing) async {
      final incoming = await outgoing.close().timeout(_timeout);
      if (incoming.statusCode != HttpStatus.ok) {
        throw const FormatException('Device rejected the command.');
      }
      return _read(incoming);
    }

    final challenge = await finish(await request('GET', 'challenge'));
    if (base64Url.decode(challenge).length != 24) {
      throw const FormatException('Invalid device challenge.');
    }
    final body = await _seal(invite, challenge, 'request', {
      'command': command.name,
    });
    final outgoing = await request('POST', challenge);
    outgoing.contentLength = body.length;
    outgoing.write(body);
    return await _open(invite, challenge, 'response', await finish(outgoing));
  } finally {
    client.close(force: true);
  }
}

Future<String> _read(Stream<List<int>> stream) async {
  final bytes = <int>[];
  await stream
      .timeout(_timeout)
      .forEach((chunk) {
        if (bytes.length + chunk.length > _maxBody) {
          throw const FormatException('LAN message exceeded its limit.');
        }
        bytes.addAll(chunk);
      })
      .timeout(_timeout);
  return ascii.decode(bytes);
}

List<int> _context(RemoteInvite invite, String challenge, String direction) =>
    ascii.encode('autoshut/1/${invite.id}/$challenge/$direction');

Future<String> _seal(
  RemoteInvite invite,
  String challenge,
  String direction,
  Map<String, Object?> value,
) async {
  final box = await _cipher.encrypt(
    utf8.encode(jsonEncode(value)),
    secretKey: SecretKey(base64Url.decode(invite.key)),
    aad: _context(invite, challenge, direction),
  );
  return base64UrlEncode(box.concatenation());
}

Future<Map<String, Object?>> _open(
  RemoteInvite invite,
  String challenge,
  String direction,
  String encoded,
) async {
  final box = SecretBox.fromConcatenation(
    base64Url.decode(encoded),
    nonceLength: _cipher.nonceLength,
    macLength: _cipher.macAlgorithm.macLength,
  );
  final plain = await _cipher.decrypt(
    box,
    secretKey: SecretKey(base64Url.decode(invite.key)),
    aad: _context(invite, challenge, direction),
  );
  return (jsonDecode(utf8.decode(plain)) as Map).cast<String, Object?>();
}
