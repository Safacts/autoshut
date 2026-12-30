import 'package:autoshut/remote/host_dialog.dart';
import 'package:autoshut/remote/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeHost implements RemoteHost {
  @override
  final invite = RemoteInvite(
    randomToken(16),
    'Test computer',
    randomToken(32),
    ['127.0.0.1'],
  );
  final _items = <RemoteCredential>[];

  @override
  List<RemoteCredential> get credentials => List.unmodifiable(_items);

  @override
  RemoteCredential addCredential(String label) {
    final item = RemoteCredential(
      label,
      RemoteInvite(
        randomToken(16),
        invite.name,
        randomToken(32),
        invite.addresses,
      ),
    );
    _items.add(item);
    return item;
  }

  @override
  bool revokeCredential(String id) {
    final before = _items.length;
    _items.removeWhere((item) => item.invite.id == id);
    return before != _items.length;
  }

  @override
  Future<void> close() async => _items.clear();
}

void main() {
  testWidgets(
    'owner explicitly approves each credential, copies, and revokes it',
    (tester) async {
      final host = FakeHost();
      final copied = <String>[];
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      const platform = SystemChannels.platform;
      messenger.setMockMethodCallHandler(platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(platform, null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RemoteHostDialog(
              initial: null,
              enable: () async => host,
              disable: host.close,
              reset: () async {},
              revoke: host.revokeCredential,
            ),
          ),
        ),
      );
      await tester.tap(find.text('Allow LAN control'));
      await tester.pumpAndSettle();
      expect(host.credentials, isEmpty);
      await tester.tap(find.text('Approve new controller'));
      await tester.pumpAndSettle();
      expect(find.text('Approve a trusted controller'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(host.credentials, isEmpty);

      await tester.tap(find.text('Approve new controller'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'My phone');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Approve'))
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(host.credentials, hasLength(1));
      final link = host.credentials.single.invite.toString();
      await tester.tap(find.byTooltip('Copy My phone pairing link'));
      await tester.pumpAndSettle();
      expect(copied, [link]);
      await tester.tap(find.byTooltip('Revoke My phone'));
      await tester.pumpAndSettle();
      expect(host.credentials, isEmpty);
      expect(find.text('Controller revoked.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
