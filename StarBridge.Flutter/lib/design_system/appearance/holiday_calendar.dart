import 'holiday_halloween_theme.dart';
import 'holiday_newyear_theme.dart';
import 'holiday_spring_theme.dart';
import 'holiday_theme.dart';

typedef HolidayCountdown = ({String id, int days});

extension HolidayCountdownCalendar on HolidayCalendar {
  HolidayCountdown? countdown(DateTime localNow) {
    // Use civil dates so a DST transition never adds or removes a day.
    final today = DateTime.utc(localNow.year, localNow.month, localNow.day);
    HolidayCountdown? nearest;
    for (final theme in themes) {
      final target = _nextDay(theme, today);
      if (target == null) continue;
      if (target == today) return null;
      final days = target.difference(today).inDays;
      if (days <= 30 && (nearest == null || days < nearest.days)) {
        nearest = (id: theme.id, days: days);
      }
    }
    return nearest;
  }

  DateTime nextCountdownChange(DateTime now) {
    var next = nextChangeAfter(now);
    final today = DateTime.utc(now.year, now.month, now.day);
    for (final theme in themes) {
      final target = _nextDay(theme, today);
      if (target == null) continue;
      final start = DateTime(target.year, target.month, target.day - 30);
      final change = start.isAfter(now)
          ? start
          : DateTime(now.year, now.month, now.day + 1);
      if (change.isBefore(next)) next = change;
    }
    return next;
  }

  /// The first holiday day on or after [today], as a UTC civil date.
  static DateTime? _nextDay(HolidayTheme theme, DateTime today) {
    for (final year in [today.year, today.year + 1]) {
      final day = theme.dayIn(year);
      if (day == null) continue;
      final civil = DateTime.utc(day.year, day.month, day.day);
      if (!civil.isBefore(today)) return civil;
    }
    return null;
  }
}

/// 节日日历：告诉外观层"现在是哪个节日"，以及"下次什么时候会变"。
///
/// 现在是内置的一张表；以后改成服务器下发时，换一个实现就行，
/// 外观层和设置都不用动。
abstract interface class HolidayCalendar {
  List<HolidayTheme> get themes;

  /// [localNow] 是本机本地墙上时间（生产调用方传 DateTime.now()），
  /// 不是尚未转换的 UTC 时刻。这一天生效的节日；没有就返回 null。
  HolidayTheme? activeOn(DateTime localNow);

  /// [localNow] 之后、第一个"生效节日会变"的本地零点。
  ///
  /// 外观层用它来定下一次重新判断的时间，这样过了日期会自动改回，
  /// 到了日期也会自动换上，不用重启客户端。
  DateTime nextChangeAfter(DateTime localNow);
}

final class BuiltInHolidayCalendar implements HolidayCalendar {
  BuiltInHolidayCalendar([List<HolidayTheme>? themes])
    : themes =
          themes ??
          [
            xmasHolidayTheme,
            newyearHolidayTheme,
            springHolidayTheme,
            halloweenHolidayTheme,
          ];

  @override
  final List<HolidayTheme> themes;

  @override
  HolidayTheme? activeOn(DateTime localNow) {
    for (final theme in themes) {
      if (theme.containsDate(localNow)) return theme;
    }
    return null;
  }

  @override
  DateTime nextChangeAfter(DateTime localNow) {
    final today = DateTime(localNow.year, localNow.month, localNow.day);
    DateTime? earliest;
    void consider(DateTime boundary) {
      if (!boundary.isAfter(localNow)) return;
      if (earliest == null || boundary.isBefore(earliest!)) earliest = boundary;
    }

    for (final theme in themes) {
      final wallYear = localNow.year;
      for (final year in [wallYear - 1, wallYear, wallYear + 1]) {
        final window = theme.windowIn(year);
        if (window == null) continue;
        consider(window.first);
        // 结束日的第二天零点才改回。
        final last = window.last;
        consider(DateTime(last.year, last.month, last.day + 1));
      }
    }
    // 没有任何节日时，一天看一次也够了。
    return earliest ?? DateTime(today.year, today.month, today.day + 1);
  }
}
