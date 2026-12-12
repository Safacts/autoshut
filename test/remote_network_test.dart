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
  });
}
