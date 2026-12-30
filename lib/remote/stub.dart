import 'models.dart';

Future<RemoteHost> openRemoteHost(
  RemoteInvite invite,
  RemoteHandler handler, {
  int udpPort = discoveryPort,
  int httpPort = controlPort,
  bool initialCredential = true,
}) async => throw UnsupportedError('LAN control requires a native app.');

String localDeviceName() => "AutoShut";

Future<List<String>> localAddresses() async => [];

Future<Map<String, String>> discoverHosts({
  String broadcast = '255.255.255.255',
  int udpPort = discoveryPort,
}) async => {};

Future<Map<String, Object?>> sendCommand(
  RemoteInvite invite,
  String address,
  RemoteCommand command, {
  int httpPort = controlPort,
}) async => throw UnsupportedError('LAN control requires a native app.');
