import 'package:autoshut/schedule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('one-time schedule never catches up overdue dates', () {
    final day = DateTime(2027, 1, 2);
    final rule = ScheduleRule(hour: 9, minute: 30, date: day);
    expect(
      rule.nextAfter(DateTime(2027, 1, 2, 9)),
      DateTime(2027, 1, 2, 9, 30),
    );
    expect(rule.nextAfter(DateTime(2027, 1, 2, 9, 30)), isNull);
    expect(rule.nextAfter(DateTime(2027, 1, 3)), isNull);
  });

  test('daily schedule chooses next future occurrence across month/year', () {
    const rule = ScheduleRule(hour: 8, minute: 30);
    expect(
      rule.nextAfter(DateTime(2026, 12, 31, 7)),
      DateTime(2026, 12, 31, 8, 30),
    );
    expect(
      rule.nextAfter(DateTime(2026, 12, 31, 8, 30)),
      DateTime(2027, 1, 1, 8, 30),
    );
  });

  test('invalid saved schedules are rejected; valid rules round trip', () {
    expect(ScheduleRule.decode('2027-2-30:8:30'), isNull);
    expect(ScheduleRule.decode('daily:24:00'), isNull);
    expect(ScheduleRule.decode('daily:8:60'), isNull);
    expect(ScheduleRule.decode('daily:8:30')!.encode(), 'daily:8:30');
    expect(ScheduleRule.decode('2027-1-2:9:30')!.encode(), '2027-1-2:9:30');
  });
}
