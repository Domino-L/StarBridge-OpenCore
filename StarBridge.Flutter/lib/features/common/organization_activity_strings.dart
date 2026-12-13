import 'package:flutter/widgets.dart';

import '../../app/localization/organization_activity_strings_en.dart';
import '../../app/localization/organization_activity_strings_zh_cn.dart';
import '../../app/localization/organization_activity_strings_zh_tw.dart';

const activityWireMemberPlaceholder = '成员';

bool activityUsesEnglish(Locale? locale) =>
    locale != null && locale.languageCode != 'zh';

String activityString(
  Locale? locale,
  String key, [
  Map<String, Object> args = const {},
]) {
  final strings = activityUsesEnglish(locale)
      ? englishOrganizationActivityStrings
      : locale?.scriptCode == 'Hant' ||
            const {'TW', 'HK'}.contains(locale?.countryCode)
      ? traditionalOrganizationActivityStrings
      : simplifiedOrganizationActivityStrings;
  final count = args['count'];
  final template =
      strings[key] ?? strings['$key.${count == 1 ? 'one' : 'other'}']!;
  return template.replaceAllMapped(
    _placeholder,
    (match) => args[match[1]]?.toString() ?? match[0]!,
  );
}

final _placeholder = RegExp(r'\{([a-zA-Z][a-zA-Z0-9]*)\}');

String activityStringOf(
  BuildContext context,
  String key, [
  Map<String, Object> args = const {},
]) => activityString(Localizations.maybeLocaleOf(context), key, args);

String activityWeekday(int weekday, [Locale? locale]) =>
    activityString(locale, 'activity.date.weekday.$weekday');

String activityMonth(int month, [Locale? locale]) =>
    activityString(locale, 'activity.date.month.$month');

Object activityDateMonth(DateTime date, Locale? locale) =>
    activityUsesEnglish(locale)
    ? activityMonth(date.month, locale)
    : date.month;

String activityMonthDay(DateTime date, [Locale? locale]) => activityString(
  locale,
  'activity.date.monthDay',
  {'month': activityDateMonth(date, locale), 'day': date.day},
);

String activityNameSeparator(Locale? locale) =>
    activityUsesEnglish(locale) ? ', ' : '、';
