import 'package:flutter/widgets.dart';

String _pick(Locale locale, String cn, String tw, String en) =>
    locale.languageCode != 'zh'
    ? en
    : locale.countryCode == 'TW'
    ? tw
    : cn;

String _two(int v) => v.toString().padLeft(2, '0');

/// Absolute event timestamp, with seconds and a year only across calendar years.
String eventTimeText(Locale locale, DateTime created, DateTime now) {
  final at = created.toLocal();
  final year = at.year != now.toLocal().year;
  final clock = '${_two(at.hour)}:${_two(at.minute)}:${_two(at.second)}';
  if (locale.languageCode == 'zh') {
    return '${year ? '${at.year}年' : ''}${at.month}月${at.day}日 $clock';
  }
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[at.month - 1]} ${at.day}, ${year ? '${at.year}, ' : ''}$clock';
}

/// Short time beside a row: 刚刚 / N 分钟前 / N 小时前 (first six hours),
/// then HH:mm today, 昨天 HH:mm, M月D日 this year, else yyyy年M月D日.
String noticeTimeText(Locale locale, DateTime created, DateTime now) {
  final local = created.toLocal(), current = now.toLocal();
  final age = current.difference(local);
  final clock = '${_two(local.hour)}:${_two(local.minute)}';
  if (!age.isNegative && age < const Duration(minutes: 1)) {
    return _pick(locale, '刚刚', '剛剛', 'Just now');
  }
  if (!age.isNegative && age < const Duration(hours: 1)) {
    final m = age.inMinutes;
    return _pick(locale, '$m 分钟前', '$m 分鐘前', '$m min ago');
  }
  final today = DateTime(current.year, current.month, current.day);
  if (!local.isBefore(today)) {
    if (!age.isNegative && age < const Duration(hours: 6)) {
      final h = age.inHours;
      return _pick(locale, '$h 小时前', '$h 小時前', '${h}h ago');
    }
    return clock;
  }
  // Use calendar boundaries so daylight-saving changes keep yesterday correct.
  if (!local.isBefore(DateTime(current.year, current.month, current.day - 1))) {
    return _pick(locale, '昨天 $clock', '昨天 $clock', 'Yesterday $clock');
  }
  if (local.year == current.year) {
    return _pick(
      locale,
      '${local.month}月${local.day}日',
      '${local.month}月${local.day}日',
      '${local.month}/${local.day}',
    );
  }
  return _pick(
    locale,
    '${local.year}年${local.month}月${local.day}日',
    '${local.year}年${local.month}月${local.day}日',
    '${local.year}/${local.month}/${local.day}',
  );
}
