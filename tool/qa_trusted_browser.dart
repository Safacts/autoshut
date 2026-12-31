import 'dart:convert';
import 'dart:io';

import 'package:autoshut/local_browser/models.dart';
import 'package:autoshut/local_browser/server.dart';

// Synthetic state only: never imports or calls any native power API.
Future<void> main(List<String> args) async {
  if (args.length != 4) throw ArgumentError('IP leaf-chain key output-file');
  final address = InternetAddress(args[0]);
  final context = SecurityContext()
    ..useCertificateChain(args[1])
    ..usePrivateKey(args[2]);
  var idle = 30;
  String? schedule;
  final control = await openTrustedLanBrowserReview(
    (command, value) async {
      switch (command) {
        case LocalBrowserCommand.setIdle:
          idle = value as int;
        case LocalBrowserCommand.setSchedule:
          schedule = value as String;
        case LocalBrowserCommand.clearSchedule:
          schedule = null;
        case LocalBrowserCommand.stop:
        case LocalBrowserCommand.status:
          break;
      }
      return {'armed':false,'busy':false,'idleLimit':idle,'schedule':schedule};
    },
    selectedInterface: address,
    tls: context,
    allowedClientAddresses: {address.address},
  );
  File(args[3]).writeAsStringSync(jsonEncode({
    'url':control.address.toString(),
    'code':control.pairingCode,
  }), flush:true);
  await ProcessSignal.sigterm.watch().first;
  await control.close();
}
