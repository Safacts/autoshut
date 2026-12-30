import 'dart:async';

import 'package:autoshut/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const desktop = MethodChannel('autoshut/desktop');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({'idle_limit': 8});
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(desktop, null);
  });

  void testOnDesktop(String description, WidgetTesterCallback callback) {
    testWidgets(
      description,
      callback,
      variant: TargetPlatformVariant({
        TargetPlatform.windows,
        TargetPlatform.linux,
      }),
    );
  }

  Future<void> openApp(WidgetTester tester, {DateTime Function()? now}) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          createStopwatch: tester.binding.clock.stopwatch,
          now: now ?? DateTime.now,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> startMonitoring(WidgetTester tester) async {
    await tester.tap(find.text('Start monitoring'));
    await tester.pump();
  }

  Future<void> advance(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testOnDesktop('loads the saved limit with monitoring off', (tester) async {
    await openApp(tester);
    expect(find.text('Monitoring is off'), findsOneWidget);
    expect(find.text('8 sec'), findsOneWidget);
  });

  testOnDesktop('uses a valid default for an invalid legacy setting', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'idle_limit': 0});
    await openApp(tester);
    expect(find.text('30 sec'), findsOneWidget);
  });

  testOnDesktop('saves settings and rejects a zero idle limit', (tester) async {
    SharedPreferences.setMockInitialValues({'idle_limit': 1});
    await openApp(tester);
    await tester.tap(find.byTooltip('Change idle limit'));
    await tester.pumpAndSettle();
    final secondsField = find.byType(TextFormField).last;
    await tester.enterText(secondsField, '0');
    await tester.pumpAndSettle();
    expect(find.text('Choose at least one second.'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed,
      isNull,
    );
    await tester.enterText(secondsField, '60');
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a value from 0 to 59 in each field.'),
      findsOneWidget,
    );
    await tester.enterText(secondsField, '2');
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('2 sec'), findsOneWidget);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getInt('idle_limit'), 2);
  });

  testOnDesktop('input cancels shutdown and a new countdown requests it once', (
    tester,
  ) async {
    var lastInput = tester.binding.clock.now();
    final requests = <int>[];
    messenger.setMockMethodCallHandler(desktop, (call) async {
      if (call.method == 'presentShutdownWarning') return null;
      if (call.method == 'isShutdownWarningVisible') return true;
      if (call.method == 'idleMilliseconds') {
        return tester.binding.clock.now().difference(lastInput).inMilliseconds;
      }
      expect(call.method, 'shutdownIfStillIdle');
      requests.add(call.arguments as int);
      return true;
    });

    await openApp(tester);
    await startMonitoring(tester);
    await advance(tester, 3);
    expect(find.text('Shutting down in'), findsOneWidget);
    expect(find.text('00:05'), findsOneWidget);

    lastInput = tester.binding.clock.now();
    await advance(tester, 1);
    expect(find.textContaining('Shutting down in'), findsNothing);
    expect(requests, isEmpty);

    await advance(tester, 5);
    expect(find.text('00:02'), findsOneWidget);
    await advance(tester, 2);
    expect(
      find.text('The system accepted the shutdown request.'),
      findsOneWidget,
    );
    await advance(tester, 3);
    expect(requests, [8000]);
  });

  testOnDesktop('a short limit still gives a full warning', (tester) async {
    SharedPreferences.setMockInitialValues({'idle_limit': 1});
    late DateTime initial;
    final requests = <int>[];
    messenger.setMockMethodCallHandler(desktop, (call) async {
      if (call.method == 'presentShutdownWarning') return null;
      if (call.method == 'isShutdownWarningVisible') return true;
      if (call.method == 'idleMilliseconds') {
        return tester.binding.clock.now().difference(initial).inMilliseconds;
      }
      requests.add(call.arguments as int);
      return false; // Windows detected activity after the last Flutter sample.
    });

    await openApp(tester);
    initial = tester.binding.clock.now();
    await startMonitoring(tester);
    expect(find.textContaining('Shutting down in'), findsNothing);
    await advance(tester, 1);
    expect(find.text('Shutting down in'), findsOneWidget);
    expect(find.text('00:05'), findsOneWidget);
    await advance(tester, 4);
    expect(requests, isEmpty);
    await advance(tester, 1);
    expect(requests, hasLength(1));
    expect(find.textContaining('Shutting down in'), findsNothing);
    expect(find.text('Stop monitoring'), findsOneWidget);
    await tester.tap(find.text('Stop monitoring'));
    await tester.pump();
  });

  testOnDesktop('cancels when the shutdown warning cannot stay visible', (
    tester,
  ) async {
    late DateTime initial;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(desktop, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'idleMilliseconds':
          return tester.binding.clock.now().difference(initial).inMilliseconds;
        case 'presentShutdownWarning':
          return null;
        case 'isShutdownWarningVisible':
          return false;
        default:
          fail('Shutdown must never be requested when the warning is hidden');
      }
    });
    await openApp(tester);
    initial = tester.binding.clock.now();
    await startMonitoring(tester);
    await advance(tester, 4);
    expect(calls, contains('presentShutdownWarning'));
    expect(calls, contains('isShutdownWarningVisible'));
    expect(calls, isNot(contains('shutdownIfStillIdle')));
    expect(find.text('Monitoring is off'), findsOneWidget);
    expect(
      find.textContaining('warning could not stay visible'),
      findsOneWidget,
    );
  });

  testOnDesktop('stopping during a pending sample ignores the stale reply', (
    tester,
  ) async {
    final sample = Completer<int>();
    messenger.setMockMethodCallHandler(desktop, (_) => sample.future);
    await openApp(tester);
    await startMonitoring(tester);
    await tester.tap(find.text('Stop monitoring'));
    await tester.pump();
    sample.complete(60000);
    await advance(tester, 6);
    expect(find.text('Monitoring is off'), findsOneWidget);
    expect(find.textContaining('Shutting down in'), findsNothing);
  });

  testOnDesktop('a failed idle query stops monitoring and displays an error', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(desktop, (_) async {
      throw PlatformException(code: 'idle_unavailable');
    });
    await openApp(tester);
    await startMonitoring(tester);
    expect(find.text('Monitoring is off'), findsOneWidget);
    expect(
      find.text('Could not read system idle time. Monitoring stopped.'),
      findsOneWidget,
    );
  });
  testOnDesktop('stored clock schedule never automatically arms on startup', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'shutdown_schedule_v1': 'daily:12:00',
    });
    final calls = <String>[];
    messenger.setMockMethodCallHandler(desktop, (call) async {
      calls.add(call.method);
      return 0;
    });
    await openApp(tester);
    expect(find.text('Arm schedule'), findsOneWidget);
    await advance(tester, 15);
    expect(calls, isEmpty);
  });

  testOnDesktop(
    'schedule warns for ten seconds, then only requests mock power',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'shutdown_schedule_v1': '2027-1-2:12:00',
      });
      final initial = tester.binding.clock.now();
      final base = DateTime(2027, 1, 2, 11, 59, 57);
      DateTime now() =>
          base.add(tester.binding.clock.now().difference(initial));
      final requests = <int>[];
      messenger.setMockMethodCallHandler(desktop, (call) async {
        if (call.method == 'presentShutdownWarning') return null;
        if (call.method == 'isShutdownWarningVisible') return true;
        if (call.method == 'idleMilliseconds') {
          return 60000 + now().difference(base).inMilliseconds;
        }
        expect(call.method, 'shutdownIfStillIdle');
        requests.add(call.arguments as int);
        return true;
      });
      await openApp(tester, now: now);
      await tester.tap(find.text('Arm schedule'));
      await tester.pump();
      await advance(tester, 3);
      expect(find.text('Shutting down in'), findsOneWidget);
      expect(find.text('00:10'), findsOneWidget);
      await advance(tester, 9);
      expect(requests, isEmpty);
      await advance(tester, 1);
      expect(requests, hasLength(1));
      expect(
        find.text('The system accepted the shutdown request.'),
        findsOneWidget,
      );
    },
  );

  testOnDesktop(
    'scheduled warning cancels on activity and no later mock power',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'shutdown_schedule_v1': 'daily:12:00',
      });
      final initial = tester.binding.clock.now();
      final base = DateTime(2027, 1, 2, 11, 59, 57);
      DateTime now() =>
          base.add(tester.binding.clock.now().difference(initial));
      var lastInput = base.subtract(const Duration(minutes: 1));
      messenger.setMockMethodCallHandler(desktop, (call) async {
        if (call.method == 'presentShutdownWarning') return null;
        if (call.method == 'isShutdownWarningVisible') return true;
        if (call.method == 'idleMilliseconds') {
          return now().difference(lastInput).inMilliseconds;
        }
        fail('No shutdown request allowed after local activity');
      });
      await openApp(tester, now: now);
      await tester.tap(find.text('Arm schedule'));
      await tester.pump();
      await advance(tester, 3);
      expect(find.text('Shutting down in'), findsOneWidget);
      lastInput = now();
      await advance(tester, 1);
      expect(
        find.text('Scheduled shutdown cancelled by local activity.'),
        findsOneWidget,
      );
      await advance(tester, 12);
      expect(find.text('Arm schedule'), findsOneWidget);
    },
  );

  testOnDesktop(
    'a changed local clock disarms the schedule without power request',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'shutdown_schedule_v1': 'daily:12:00',
      });
      final initial = tester.binding.clock.now();
      final base = DateTime(2027, 1, 2, 11, 59, 57);
      var shift = Duration.zero;
      DateTime now() =>
          base.add(tester.binding.clock.now().difference(initial)).add(shift);
      messenger.setMockMethodCallHandler(desktop, (call) async {
        expect(call.method, 'idleMilliseconds');
        return 60000;
      });
      await openApp(tester, now: now);
      await tester.tap(find.text('Arm schedule'));
      await tester.pump();
      shift = const Duration(hours: 1);
      await advance(tester, 1);
      expect(
        find.textContaining('monitoring or local clock changed'),
        findsOneWidget,
      );
      expect(find.text('Arm schedule'), findsOneWidget);
    },
  );

  testOnDesktop('schedule editor saves and clears a local recurring rule', (
    tester,
  ) async {
    final initial = tester.binding.clock.now();
    final base = DateTime(2027, 1, 2, 11, 0);
    DateTime now() => base.add(tester.binding.clock.now().difference(initial));
    await openApp(tester, now: now);
    await tester.tap(find.text('Set time'));
    await tester.pumpAndSettle();
    expect(find.text('Schedule shutdown'), findsOneWidget);
    await tester.tap(find.text('Daily time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Arm schedule'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('shutdown_schedule_v1'), 'daily:11:5');
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Start monitoring'), findsOneWidget);
    expect(prefs.containsKey('shutdown_schedule_v1'), isFalse);
  });

  testWidgets(
    'macOS requests authorization before starting the idle timer',
    (tester) async {
      final permission = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(desktop, (call) async {
        calls.add(call.method);
        if (call.method == 'prepareMonitoring') {
          await permission.future;
          return null;
        }
        return 0;
      });

      await openApp(tester);
      await startMonitoring(tester);
      expect(find.text('Checking permissions…'), findsOneWidget);
      expect(calls, ['prepareMonitoring']);
      permission.complete();
      await tester.pump();
      expect(calls, ['prepareMonitoring', 'idleMilliseconds']);
      expect(find.text('Stop monitoring'), findsOneWidget);
      await tester.tap(find.text('Stop monitoring'));
      await tester.pump();
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testOnDesktop('shows the monitor and settings on a compact window', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 430);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await openApp(tester);
    expect(tester.takeException(), isNull);
    final start = find.text('Start monitoring');
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    expect(start.hitTestable(), findsOneWidget);
    final settings = find.byTooltip('Change idle limit');
    await tester.ensureVisible(settings);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.text('Set idle limit'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'Android opens the controller and rejects an invalid pairing link',
    (tester) async {
      await tester.pumpWidget(const AutoShutApp());
      await tester.pumpAndSettle();
      expect(find.text('AutoShut Remote'), findsOneWidget);
      expect(find.text('This phone'), findsOneWidget);
      await tester.tap(find.byTooltip('Pair computer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'invalid');
      await tester.tap(find.text('Pair'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a valid AutoShut pairing link.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({TargetPlatform.android}),
  );
}
