/// Explicitly configured local-time schedule. A schedule is never armed on
/// application startup, and does not catch up after the computer sleeps.
class ScheduleRule {
  const ScheduleRule({required this.hour, required this.minute, this.date});

  final int hour;
  final int minute;

  /// Null means daily, otherwise this is the selected local calendar date.
  final DateTime? date;

  bool get daily => date == null;

  String encode() =>
      '${date == null ? 'daily' : '${date!.year}-${date!.month}-${date!.day}'}:$hour:$minute';

  static ScheduleRule? decode(String? input) {
    if (input == null) return null;
    final pieces = input.split(':');
    if (pieces.length != 3) return null;
    final hour = int.tryParse(pieces[1]);
    final minute = int.tryParse(pieces[2]);
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return null;
    }
    DateTime? date;
    if (pieces[0] != 'daily') {
      final parts = pieces[0].split('-').map(int.tryParse).toList();
      if (parts.length != 3 || parts.any((part) => part == null)) return null;
      final year = parts[0]!, month = parts[1]!, day = parts[2]!;
      if (year < 2000 ||
          year > 9999 ||
          month < 1 ||
          month > 12 ||
          day < 1 ||
          day > 31) {
        return null;
      }
      date = DateTime(year, month, day);
      if (date.year != year || date.month != month || date.day != day) {
        return null;
      }
    }
    return ScheduleRule(hour: hour, minute: minute, date: date);
  }

  DateTime? nextAfter(DateTime now) {
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59 || now.isUtc) {
      return null;
    }
    DateTime? at(DateTime day) {
      final candidate = DateTime(day.year, day.month, day.day, hour, minute);
      // Refuse a nonexistent or ambiguous civil time at a DST transition.
      if (candidate.year != day.year ||
          candidate.month != day.month ||
          candidate.day != day.day ||
          candidate.hour != hour ||
          candidate.minute != minute) {
        return null;
      }
      for (final direction in [-1, 1]) {
        for (var minutes = 30; minutes <= 180; minutes += 30) {
          final other = candidate.add(Duration(minutes: direction * minutes));
          if (other.year == candidate.year &&
              other.month == candidate.month &&
              other.day == candidate.day &&
              other.hour == candidate.hour &&
              other.minute == candidate.minute) {
            return null;
          }
        }
      }
      return candidate;
    }

    if (date case final day?) {
      final candidate = at(day);
      return candidate != null && candidate.isAfter(now) ? candidate : null;
    }
    final today = at(now);
    if (today == null) return null;
    if (today.isAfter(now)) return today;
    return at(DateTime(now.year, now.month, now.day + 1));
  }
}
