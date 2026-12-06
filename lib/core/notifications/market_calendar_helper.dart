/// IST market calendar helper for local trading desk reminders.
///
/// Uses weekday checks plus an embedded NSE/BSE equity holiday table so
/// pre-market, post-market, and streak reminders stay silent on market
/// holidays with zero network calls or paid API dependencies.
class MarketCalendarHelper {
  MarketCalendarHelper._();

  /// India Standard Time offset (+05:30).
  static const Duration istOffset = Duration(hours: 5, minutes: 30);

  /// Annual NSE/BSE weekday trading holidays formatted as `YYYY-MM-DD`.
  static const Set<String> nseHolidays = <String>{
    // 2025
    '2025-02-26', '2025-03-14', '2025-03-31', '2025-04-10', '2025-04-14',
    '2025-04-18', '2025-05-01', '2025-08-15', '2025-08-27', '2025-10-02',
    '2025-10-21', '2025-10-22', '2025-11-05', '2025-12-25',
    // 2026
    '2026-01-26', '2026-03-03', '2026-03-26', '2026-03-31', '2026-04-03',
    '2026-04-14', '2026-05-01', '2026-05-28', '2026-06-26', '2026-09-14',
    '2026-10-02', '2026-10-20', '2026-11-10', '2026-11-24', '2026-12-25',
    // 2027
    '2027-01-26', '2027-03-06', '2027-03-22', '2027-03-26', '2027-04-14',
    '2027-04-15', '2027-04-19', '2027-08-15', '2027-10-02', '2027-10-11',
    '2027-10-29', '2027-11-15', '2027-12-25',
  };

  /// Returns a UTC [DateTime] shifted by IST so its `year`, `month`, `day`,
  /// `hour`, `minute`, and `weekday` represent wall-clock IST.
  static DateTime toIstWallClock(DateTime instant) {
    return instant.toUtc().add(istOffset);
  }

  /// Converts an IST wall-clock calendar date/time back to a UTC [DateTime].
  static DateTime fromIstWallClock(
    int year,
    int month,
    int day, [
    int hour = 0,
    int minute = 0,
  ]) {
    return DateTime.utc(year, month, day, hour, minute).subtract(istOffset);
  }

  /// Formats `date` as `YYYY-MM-DD`.
  static String isoDateKey(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Whether the given calendar date is an active trading day.
  ///
  /// Expects the caller to pass a wall-clock [DateTime] (use [toIstWallClock]
  /// when evaluating IST holidays).
  static bool isTradingDay(
    DateTime wallClockDate, {
    bool skipWeekends = true,
    bool skipHolidays = true,
  }) {
    if (skipWeekends &&
        (wallClockDate.weekday == DateTime.saturday ||
            wallClockDate.weekday == DateTime.sunday)) {
      return false;
    }
    if (skipHolidays && nseHolidays.contains(isoDateKey(wallClockDate))) {
      return false;
    }
    return true;
  }

  /// Returns the next occurrence at `hour:minute` IST strictly after [after]
  /// that falls on a valid trading day.
  static DateTime nextTradingSlotUtc({
    required DateTime after,
    required int hour,
    required int minute,
    bool skipWeekends = true,
    bool skipHolidays = true,
    bool skipToday = false,
  }) {
    final afterUtc = after.toUtc();
    final ist = toIstWallClock(afterUtc);
    var cursor = DateTime.utc(
      ist.year,
      ist.month,
      ist.day + (skipToday ? 1 : 0),
    );
    for (var i = 0; i < 30; i++) {
      if (isTradingDay(
        cursor,
        skipWeekends: skipWeekends,
        skipHolidays: skipHolidays,
      )) {
        final candidateUtc = fromIstWallClock(
          cursor.year,
          cursor.month,
          cursor.day,
          hour,
          minute,
        );
        if (candidateUtc.isAfter(afterUtc)) {
          return candidateUtc;
        }
      }
      cursor = cursor.add(const Duration(days: 1));
    }
    return fromIstWallClock(cursor.year, cursor.month, cursor.day, hour, minute);
  }

  /// Returns the next weekly occurrence (e.g. [DateTime.sunday] at 18:00 IST)
  /// strictly after [after].
  static DateTime nextWeeklySlotUtc({
    required DateTime after,
    required int weekday,
    required int hour,
    required int minute,
  }) {
    final afterUtc = after.toUtc();
    final ist = toIstWallClock(afterUtc);
    var cursor = DateTime.utc(ist.year, ist.month, ist.day);
    for (var i = 0; i < 14; i++) {
      if (cursor.weekday == weekday) {
        final candidateUtc = fromIstWallClock(
          cursor.year,
          cursor.month,
          cursor.day,
          hour,
          minute,
        );
        if (candidateUtc.isAfter(afterUtc)) {
          return candidateUtc;
        }
      }
      cursor = cursor.add(const Duration(days: 1));
    }
    return fromIstWallClock(cursor.year, cursor.month, cursor.day, hour, minute);
  }
}
