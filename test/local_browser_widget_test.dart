import 'package:autoshut/main.dart';
import 'package:autoshut/local_browser/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeLocalControl implements LocalBrowserControl {
  @override
  Uri get address => Uri.parse('http://127.0.0.1:12345');
  @override
  String? pairingCode = 'test-only-code';
  @override
  bool paired = false;
  bool closed = false;
  @override
  void issuePairingCode() { pairingCode = 'new-test-code'; paired = false; }
  @override
  Future<void> close() async { closed = true; pairingCode = null; }
}

void main() {
  testWidgets('local browser configuration updates native settings but never arms, and stop cancels mock monitoring',(tester) async {
    SharedPreferences.setMockInitialValues({'idle_limit':8});
    final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const desktop = MethodChannel('autoshut/desktop');
    final nativeCalls = <String>[];
    messenger.setMockMethodCallHandler(desktop,(call) async {
      nativeCalls.add(call.method);
      if(call.method == 'idleMilliseconds') return 0;
      fail('Unexpected native power call: ${call.method}');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(desktop,null));
    late LocalBrowserHandler handler;
    final control = FakeLocalControl();
    final initialClock = tester.binding.clock.now();
    final start = DateTime(2027,1,1,9);
    await tester.pumpWidget(MaterialApp(home:HomePage(
      createStopwatch:tester.binding.clock.stopwatch,
      now:()=>start.add(tester.binding.clock.now().difference(initialClock)),
      createLocalBrowser:(callback) async { handler=callback; return control; },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local browser'));
    await tester.pumpAndSettle();
    expect(find.text('Allow local browser'),findsOneWidget);
    await tester.tap(find.text('Allow local browser'));
    await tester.pumpAndSettle();
    expect(find.text('http://127.0.0.1:12345'),findsOneWidget);
    expect(find.text('test-only-code'),findsOneWidget);
    expect((await handler(LocalBrowserCommand.setIdle,12))['error'],isNotNull);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect((await handler(LocalBrowserCommand.status,null))['armed'],isFalse);
    expect((await handler(LocalBrowserCommand.setIdle,12))['idleLimit'],12);
    await tester.pumpAndSettle();
    expect(find.text('12 sec'),findsOneWidget);
    expect(nativeCalls,isEmpty);
    final prefs=await SharedPreferences.getInstance();
    expect(prefs.getInt('idle_limit'),12);
    expect((await handler(LocalBrowserCommand.setSchedule,'daily:10:30'))['schedule'],'daily:10:30');
    await tester.pumpAndSettle();
    expect(find.text('Arm schedule'),findsOneWidget);
    expect(prefs.getString('shutdown_schedule_v1'),'daily:10:30');
    expect(nativeCalls,isEmpty);
    expect((await handler(LocalBrowserCommand.clearSchedule,null))['schedule'],isNull);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start monitoring'));
    await tester.pump();
    expect((await handler(LocalBrowserCommand.setIdle,99))['error'],isNotNull);
    expect((await handler(LocalBrowserCommand.stop,null))['armed'],isFalse);
    await tester.pumpAndSettle();
    expect(nativeCalls, ['idleMilliseconds']);
    expect(find.text('Monitoring is off'),findsOneWidget);
    await tester.tap(find.text('Local browser · enabled'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Allow local browser'));
    await tester.pumpAndSettle();
    expect(control.closed,isTrue);
    expect((await handler(LocalBrowserCommand.stop,null))['error'],isNotNull);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.text('Local browser'),findsOneWidget);
    expect(tester.takeException(),isNull);
  },variant:TargetPlatformVariant({TargetPlatform.linux}));
}
