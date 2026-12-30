import 'dart:convert';
import 'dart:io';

import 'package:autoshut/remote/remote.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('round trips invitations and rejects public endpoints', () {
    final invite = RemoteInvite(randomToken(16), 'Office PC', randomToken(32), [
      '192.168.1.45',
    ]);
    final parsed = RemoteInvite.parse(invite.toString());
    expect(parsed.id, invite.id);
    expect(parsed.key, invite.key);
    expect(parsed.addresses, ['192.168.1.45']);
    final public = RemoteInvite(invite.id, invite.name, invite.key, [
      '8.8.8.8',
    ]);
    expect(() => RemoteInvite.parse(public.toString()), throwsFormatException);
  });

  test('rejects non-canonical or ambiguous invitation endpoints', () {
    final invite = RemoteInvite(randomToken(16), 'Office PC', randomToken(32), [
      '192.168.1.45',
    ]);
    final value = invite.toString();
    expect(
      () => RemoteInvite.parse('$value&id=${invite.id}'),
      throwsFormatException,
    );
    expect(() => RemoteInvite.parse('$value#fragment'), throwsFormatException);
    expect(
      () => RemoteInvite.parse(
        RemoteInvite(invite.id, invite.name, invite.key, [
          '010.0.0.1',
        ]).toString(),
      ),
      throwsFormatException,
    );
    expect(isLanAddress('192.168.001.1'), isFalse);
    expect(isLanAddress('192.168.1.1'), isTrue);
  });

  test('discovers a host and verifies commands with its invitation', () async {
    final socket = await RawDatagramSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final udpPort = socket.port;
    socket.close();
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final tcpPort = probe.port;
    await probe.close();
    const loopback = '127.0.0.1';
    final invite = RemoteInvite(randomToken(16), 'Lab', randomToken(32), [
      loopback,
    ]);
    final calls = <RemoteCommand>[];
    final host = await openRemoteHost(
      invite,
      (command) async {
        calls.add(command);
        return {'armed': command == RemoteCommand.start};
      },
      udpPort: udpPort,
      httpPort: tcpPort,
    );
    addTearDown(host.close);

    expect(await discoverHosts(broadcast: loopback, udpPort: udpPort), {
      invite.id: loopback,
    });
    expect(
      await sendCommand(
        invite,
        loopback,
        RemoteCommand.start,
        httpPort: tcpPort,
      ),
      {'armed': true},
    );

    final wrongKey = RemoteInvite(invite.id, invite.name, randomToken(32), [
      loopback,
    ]);
    await expectLater(
      sendCommand(
        wrongKey,
        loopback,
        RemoteCommand.shutdown,
        httpPort: tcpPort,
      ),
      throwsFormatException,
    );
    expect(calls, [RemoteCommand.start]);

    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final base = 'http://$loopback:$tcpPort/${invite.id}';
    final challengeReply = await (await client.getUrl(
      Uri.parse('$base/challenge'),
    )).close();
    final challenge = await ascii.decoder.bind(challengeReply).join();
    final encrypted = await AesGcm.with256bits().encrypt(
      utf8.encode('{"command":"stop"}'),
      secretKey: SecretKey(base64Url.decode(invite.key)),
      aad: ascii.encode('autoshut/1/${invite.id}/$challenge/request'),
    );
    final body = base64UrlEncode(encrypted.concatenation());
    Future<int> post() async {
      final request = await client.postUrl(Uri.parse('$base/$challenge'));
      request.contentLength = body.length;
      request.write(body);
      final reply = await request.close();
      final status = reply.statusCode;
      await reply.drain<void>();
      return status;
    }

    expect(await post(), HttpStatus.ok);
    expect(await post(), HttpStatus.unauthorized);
    expect(calls, [RemoteCommand.start, RemoteCommand.stop]);

    // One unauthenticated challenge is still outstanding from the wrong-key
    // attempt above. Fifteen more is the per-address cap; further probes
    // cannot monopolize the server's full challenge pool.
    for (var i = 0; i < 15; i++) {
      final reply = await (await client.getUrl(
        Uri.parse('$base/challenge'),
      )).close();
      expect(reply.statusCode, HttpStatus.ok);
      await reply.drain<void>();
    }
    final limited = await (await client.getUrl(
      Uri.parse('$base/challenge'),
    )).close();
    expect(limited.statusCode, HttpStatus.tooManyRequests);
    await limited.drain<void>();
    expect(calls, [RemoteCommand.start, RemoteCommand.stop]);
  });

  test(
    'local approval issues independent keys and revocation rejects old challenge',
    () async {
      final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      final udpPort = udp.port;
      udp.close();
      final tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = tcp.port;
      await tcp.close();
      const address = '127.0.0.1';
      final baseInvite = RemoteInvite(randomToken(16), 'Lab', randomToken(32), [
        address,
      ]);
      final calls = <RemoteCommand>[];
      final host = await openRemoteHost(
        baseInvite,
        (command) async {
          calls.add(command);
          return {'ok': true};
        },
        udpPort: udpPort,
        httpPort: port,
        initialCredential: false,
      );
      addTearDown(host.close);
      expect(host.credentials, isEmpty);
      await expectLater(
        sendCommand(baseInvite, address, RemoteCommand.status, httpPort: port),
        throwsFormatException,
      );
      final first = host.addCredential('Phone A');
      final second = host.addCredential('Phone B');
      expect(first.invite.id, isNot(second.invite.id));
      expect(first.invite.key, isNot(second.invite.key));
      expect(host.credentials.map((item) => item.label), [
        'Phone A',
        'Phone B',
      ]);
      expect(await discoverHosts(broadcast: address, udpPort: udpPort), {
        first.invite.id: address,
        second.invite.id: address,
      });
      expect(
        await sendCommand(
          first.invite,
          address,
          RemoteCommand.status,
          httpPort: port,
        ),
        {'ok': true},
      );
      expect(
        await sendCommand(
          second.invite,
          address,
          RemoteCommand.status,
          httpPort: port,
        ),
        {'ok': true},
      );

      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      addTearDown(() => client.close(force: true));
      final uri = 'http://$address:$port/${first.invite.id}';
      final challengeReply = await (await client.getUrl(
        Uri.parse('$uri/challenge'),
      )).close();
      final challenge = await ascii.decoder.bind(challengeReply).join();
      final encrypted = await AesGcm.with256bits().encrypt(
        utf8.encode('{"command":"shutdown"}'),
        secretKey: SecretKey(base64Url.decode(first.invite.key)),
        aad: ascii.encode('autoshut/1/${first.invite.id}/$challenge/request'),
      );
      final body = base64UrlEncode(encrypted.concatenation());
      expect(host.revokeCredential(first.invite.id), isTrue);
      expect(host.credentials.map((item) => item.label), ['Phone B']);
      expect(await discoverHosts(broadcast: address, udpPort: udpPort), {
        second.invite.id: address,
      });
      final req = await client.postUrl(Uri.parse('$uri/$challenge'));
      req.contentLength = body.length;
      req.write(body);
      final reply = await req.close();
      expect(reply.statusCode, HttpStatus.notFound);
      await reply.drain<void>();
      await expectLater(
        sendCommand(
          first.invite,
          address,
          RemoteCommand.shutdown,
          httpPort: port,
        ),
        throwsFormatException,
      );
      expect(
        await sendCommand(
          second.invite,
          address,
          RemoteCommand.stop,
          httpPort: port,
        ),
        {'ok': true},
      );
      expect(calls, [
        RemoteCommand.status,
        RemoteCommand.status,
        RemoteCommand.stop,
      ]);
      final browser = await client.getUrl(
        Uri.parse('http://$address:$port/${second.invite.id}/challenge'),
      );
      browser.headers.set('origin', 'https://arbitrary.example');
      final denied = await browser.close();
      expect(denied.statusCode, HttpStatus.notFound);
      await denied.drain<void>();
      expect(calls, [
        RemoteCommand.status,
        RemoteCommand.status,
        RemoteCommand.stop,
      ]);
    },
  );

  test('discovery supports the full bounded twenty-controller set', () async {
    final udp = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final udpPort = udp.port;
    udp.close();
    final tcp = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = tcp.port;
    await tcp.close();
    const address = '127.0.0.1';
    final host = await openRemoteHost(
      RemoteInvite(randomToken(16), 'Lab', randomToken(32), [address]),
      (_) async => {'ok': true},
      udpPort: udpPort,
      httpPort: port,
      initialCredential: false,
    );
    addTearDown(host.close);
    for (var i = 0; i < 20; i++) {
      host.addCredential('Controller $i');
    }
    expect(() => host.addCredential('Too many'), throwsStateError);
    expect(await discoverHosts(broadcast: address, udpPort: udpPort), {
      for (final item in host.credentials) item.invite.id: address,
    });
  });
}
