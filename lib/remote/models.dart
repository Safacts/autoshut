import 'dart:convert';
import 'dart:math';

const discoveryPort = 44719;
const controlPort = 44720;

String randomToken(int bytes) {
  final random = Random.secure();
  return base64UrlEncode(List.generate(bytes, (_) => random.nextInt(256)));
}

class RemoteInvite {
  const RemoteInvite(this.id, this.name, this.key, this.addresses);

  final String id;
  final String name;
  final String key;
  final List<String> addresses;

  factory RemoteInvite.parse(String text) {
    if (text.length > 4096) {
      throw const FormatException('Invalid AutoShut invitation.');
    }
    final uri = Uri.parse(text.trim());
    final fields = uri.queryParameters;
    final all = uri.queryParametersAll;
    final id = fields['id'] ?? '';
    final name = fields['name'] ?? '';
    final key = fields['key'] ?? '';
    final addresses = uri.queryParametersAll['ip'] ?? [];
    if (uri.scheme != 'autoshut' ||
        uri.host != 'pair' ||
        uri.path.isNotEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasFragment ||
        all.keys.any(
          (key) => !const {'id', 'name', 'key', 'ip'}.contains(key),
        ) ||
        const ['id', 'name', 'key'].any((key) => all[key]?.length != 1) ||
        !RegExp(r'^[A-Za-z0-9_-]{22}==$').hasMatch(id) ||
        !RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(key) ||
        base64UrlEncode(base64Url.decode(id)) != id ||
        base64UrlEncode(base64Url.decode(key)) != key ||
        name.trim().isEmpty ||
        name.length > 80 ||
        addresses.length > 16 ||
        addresses.any((address) => !isLanAddress(address))) {
      throw const FormatException('Invalid AutoShut invitation.');
    }
    return RemoteInvite(id, name, key, addresses);
  }

  @override
  String toString() => Uri(
    scheme: 'autoshut',
    host: 'pair',
    queryParameters: {'id': id, 'name': name, 'key': key, 'ip': addresses},
  ).toString();
}

bool isLanAddress(String address) {
  final parts = address.split('.');
  if (parts.length != 4 ||
      !parts.every(
        (part) =>
            RegExp(r'^(0|[1-9]\d{0,2})$').hasMatch(part) &&
            int.parse(part) < 256,
      )) {
    return false;
  }
  final first = int.parse(parts[0]);
  final second = int.parse(parts[1]);
  return first == 10 ||
      first == 127 ||
      (first == 192 && second == 168) ||
      (first == 172 && second >= 16 && second <= 31) ||
      (first == 169 && second == 254);
}

enum RemoteCommand { status, start, stop, shutdown }

typedef RemoteHandler = Future<Map<String, Object?>> Function(RemoteCommand);

class RemoteCredential {
  const RemoteCredential(this.label, this.invite);
  final String label;
  final RemoteInvite invite;
}

abstract class RemoteHost {
  RemoteInvite get invite;
  List<RemoteCredential> get credentials;
  RemoteCredential addCredential(String label);
  bool revokeCredential(String id);
  Future<void> close();
}
