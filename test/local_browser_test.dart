import 'dart:convert';
import 'dart:io';

import 'package:autoshut/local_browser/local_browser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('loopback configuration requires local origin, single-use pairing and revocable session', () async {
    final calls = <(LocalBrowserCommand, Object?)>[];
    var elapsed = Duration.zero;
    final server = await openLocalBrowser((command, value) async {
      calls.add((command, value));
      return {'armed': false, 'idleLimit': 30};
    }, elapsed: () => elapsed);
    addTearDown(server.close);
    expect(server.address.host, '127.0.0.1');
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));

    Future<(int, Map<String, Object?>)> post(
      String path, Object body, {
      String? token, String? origin, String? host, String? fetchSite,
      String type = 'application/json',
    }) async {
      final request = await client.postUrl(server.address.resolve(path));
      request.headers.set('Origin', origin ?? server.address.origin);
      if (host != null) request.headers.set('Host', host);
      if (fetchSite != null) request.headers.set('Sec-Fetch-Site', fetchSite);
      if (token != null) {
        request.headers.set('Authorization', 'Bearer $token');
      }
      request.headers.set('Content-Type', type);
      final bytes = utf8.encode(jsonEncode(body));
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      expect(response.headers.value('Access-Control-Allow-Origin'), isNull);
      final value = (jsonDecode(await utf8.decoder.bind(response).join()) as Map).cast<String,Object?>();
      return (response.statusCode, value);
    }

    final html = await (await client.getUrl(server.address)).close();
    expect(html.statusCode, HttpStatus.ok);
    expect(html.headers.value('Cache-Control'), contains('no-store'));
    expect(html.headers.value('Content-Security-Policy'), contains("frame-ancestors 'none'"));
    final markup = await utf8.decoder.bind(html).join();
    expect(markup, contains('cannot arm monitoring or shut down'));
    expect(markup, isNot(contains(server.pairingCode!)));
    final code = server.pairingCode!;
    expect((await post('/pair', {'code': code}, origin: 'https://invalid.example')).$1, HttpStatus.forbidden);
    expect((await post('/pair', {'code': code}, host: 'invalid.example')).$1, HttpStatus.forbidden);
    expect((await post('/pair', {'code': code}, fetchSite: 'cross-site')).$1, HttpStatus.forbidden);
    expect((await post('/pair', {'code': code}, type: 'text/plain')).$1, HttpStatus.badRequest);
    expect((await post('/command', {'command':'status'})).$1, HttpStatus.unauthorized);
    expect(calls, isEmpty);
    final accepted = await post('/pair', {'code': code}, fetchSite: 'same-origin');
    expect(accepted.$1, HttpStatus.ok);
    final token = accepted.$2['token']! as String;
    expect(server.paired, isTrue);
    expect(server.pairingCode, isNull);
    expect((await post('/pair', {'code': code})).$1, HttpStatus.forbidden);
    expect((await post('/command', {'command':'status'}, token: 'incorrect')).$1, HttpStatus.unauthorized);
    expect((await post('/command', {'command':'shutdown'}, token: token)).$1, HttpStatus.badRequest);
    expect((await post('/command', {'command':'start'}, token: token)).$1, HttpStatus.badRequest);
    expect((await post('/command', {'command':'setIdle','value':0}, token: token)).$1, HttpStatus.badRequest);
    expect((await post('/command', {'command':'setIdle','value':12,'other':1}, token: token)).$1, HttpStatus.badRequest);
    expect((await post('/command', {'command':'setSchedule','value':List.filled(1100,'x').join()}, token: token)).$1, HttpStatus.badRequest);
    expect(calls, isEmpty);
    expect((await post('/command', {'command':'status'}, token: token)).$1, HttpStatus.ok);
    expect((await post('/command', {'command':'setIdle','value':15}, token: token)).$1, HttpStatus.ok);
    expect((await post('/command', {'command':'setSchedule','value':'daily:10:0'}, token: token)).$1, HttpStatus.ok);
    expect((await post('/command', {'command':'clearSchedule'}, token: token)).$1, HttpStatus.ok);
    expect((await post('/command', {'command':'stop'}, token: token)).$1, HttpStatus.ok);
    expect(calls, [(LocalBrowserCommand.status,null),(LocalBrowserCommand.setIdle,15),(LocalBrowserCommand.setSchedule,'daily:10:0'),(LocalBrowserCommand.clearSchedule,null),(LocalBrowserCommand.stop,null)]);
    server.issuePairingCode();
    expect(server.paired,isFalse);
    expect((await post('/command', {'command':'stop'}, token: token)).$1,HttpStatus.unauthorized);
    elapsed = const Duration(minutes: 3);
    expect(server.pairingCode, isNull);
    expect((await post('/pair', {'code':code})).$1,HttpStatus.forbidden);
    server.issuePairingCode();
    for(var i=0;i<5;i++){
      expect((await post('/pair', {'code':'wrong'})).$1, HttpStatus.unauthorized);
    }
    expect(server.pairingCode,isNull);
    server.issuePairingCode();
    final later = await post('/pair', {'code':server.pairingCode});
    expect(later.$1,HttpStatus.ok);
    final laterToken = later.$2['token'] as String;
    elapsed += const Duration(minutes: 16);
    expect(server.paired,isFalse);
    expect((await post('/command', {'command':'stop'}, token:laterToken)).$1,HttpStatus.unauthorized);
    expect(calls.length,5);
  });
}
