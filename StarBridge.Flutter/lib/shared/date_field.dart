import 'package:flutter/material.dart';

import '../design_system/interaction/starbridge_action_button.dart';
import '../design_system/interaction/starbridge_alert_dialog.dart';
import '../design_system/interaction/starbridge_dialog.dart';
import '../design_system/tokens/starbridge_tokens.dart';

/// The client's one date picker (D546): a month of days in the client's own
/// dialog, Monday first, beside the shared hour and minute lists
/// (clock_field.dart). Used instead of the system calendar wherever a form
/// asks for a day or a run of days.

int _language(BuildContext context) {
  final locale = Localizations.localeOf(context);
  if (locale.languageCode != 'zh') return 2;
  return locale.scriptCode == 'Hant' ||
          locale.countryCode == 'TW' ||
          locale.countryCode == 'HK'
      ? 1
      : 0;
}

const _copy = <String, List<String>>{
  'title': ['选择日期', '選擇日期', 'Pick a date'],
  'back': ['返回', '返回', 'Back'],
  'ok': ['确定', '確定', 'OK'],
  'pickDay': ['点一天', '點一天', 'Pick a day'],
  'pickStart': ['点开始的那天', '點開始的那天', 'Pick the first day'],
  'pickEnd': [
    '再点结束的那天；只要一天就直接确定',
    '再點結束的那天；只要一天就直接確定',
    'Pick the last day, or OK for one day',
  ],
  'days': ['共 {n} 天', '共 {n} 天', '{n} days'],
  'days.one': ['共 {n} 天', '共 {n} 天', '{n} day'],
  'max': ['最多 {n} 天', '最多 {n} 天', 'up to {n} days'],
  'max.one': ['最多 {n} 天', '最多 {n} 天', 'up to {n} day'],
  'previousMonth': ['上个月', '上個月', 'Previous month'],
  'nextMonth': ['下个月', '下個月', 'Next month'],
  'previousYear': ['上一年', '上一年', 'Previous year'],
  'nextYear': ['下一年', '下一年', 'Next year'],
};

String _text(BuildContext context, String key, [int? n]) =>
    ((n == 1 ? _copy['$key.one'] : null) ?? _copy[key]!)[_language(context)]
        .replaceAll('{n}', '${n ?? ''}');

const _weekdays = [
  ['一', '二', '三', '四', '五', '六', '日'],
  ['一', '二', '三', '四', '五', '六', '日'],
  ['Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa', 'Su'],
];

/// "12月20日 周日" / "Sun, Dec 20, 2026".
String starBridgeDateText(BuildContext context, DateTime day) {
  if (_language(context) == 2) {
    return MaterialLocalizations.of(context).formatMediumDate(day);
  }
  final year = day.year == DateTime.now().year ? '' : '${day.year}年';
  return '$year${day.month}月${day.day}日 '
      '${_language(context) == 1 ? '週' : '周'}${_weekdays[0][day.weekday - 1]}';
}

String _monthTitle(BuildContext context, DateTime month) =>
    _language(context) == 2
    ? MaterialLocalizations.of(context).formatMonthYear(month)
    : '${month.year} 年 ${month.month} 月';

/// One day between [first] and [last]; null when cancelled.
Future<DateTime?> showStarBridgeDatePicker(
  BuildContext context, {
  required DateTime first,
  required DateTime last,
  DateTime? initial,
  String? title,
  String Function(BuildContext)? titleBuilder,
}) async {
  final range = await showStarBridgeDialog<DateTimeRange>(
    context,
    useRootNavigator: false,
    builder: (context) => _DateDialog(
      first: DateUtils.dateOnly(first),
      last: DateUtils.dateOnly(last),
      start: initial == null ? null : DateUtils.dateOnly(initial),
      end: null,
      title: title,
      titleBuilder: titleBuilder,
      maxDays: null,
    ),
  );
  return range?.start;
}

/// One day or a run of up to [maxDays] days between [first] and [last]; a
/// single day comes back with equal start and end. Null when cancelled.
Future<DateTimeRange?> showStarBridgeDateRangePicker(
  BuildContext context, {
  required DateTime first,
  required DateTime last,
  required int maxDays,
  DateTimeRange? initial,
  String? title,
  String Function(BuildContext)? titleBuilder,
}) => showStarBridgeDialog<DateTimeRange>(
  context,
  useRootNavigator: false,
  builder: (context) => _DateDialog(
    first: DateUtils.dateOnly(first),
    last: DateUtils.dateOnly(last),
    start: initial == null ? null : DateUtils.dateOnly(initial.start),
    end: initial == null ? null : DateUtils.dateOnly(initial.end),
    title: title,
    titleBuilder: titleBuilder,
    maxDays: maxDays,
  ),
);

class _DateDialog extends StatefulWidget {
  const _DateDialog({
    required this.first,
    required this.last,
    required this.start,
    required this.end,
    required this.title,
    required this.titleBuilder,
    required this.maxDays,
  });

  final DateTime first, last;
  final DateTime? start, end;
  final String? title;
  final String Function(BuildContext)? titleBuilder;

  /// Null picks one day; otherwise a run of up to this many days.
  final int? maxDays;

  @override
  State<_DateDialog> createState() => _DateDialogState();
}

class _DateDialogState extends State<_DateDialog> {
  late DateTime? _start = _inside(widget.start);
  late DateTime? _end = _initialEnd();

  /// A given end past [last] or past the longest run is pulled back to the
  /// latest day allowed, so OK never returns more than [maxDays].
  DateTime? _initialEnd() {
    final start = _start, end = widget.end;
    if (start == null || end == null || end.isBefore(start)) return null;
    var latest = widget.last;
    if (widget.maxDays case final max?) {
      final cap = DateTime(start.year, start.month, start.day + max - 1);
      if (cap.isBefore(latest)) latest = cap;
    }
    return end.isAfter(latest) ? latest : end;
  }

  late DateTime _month = _monthOf(
    _start ??
        (DateUtils.dateOnly(DateTime.now()).isBefore(widget.first)
            ? widget.first
            : DateUtils.dateOnly(DateTime.now()).isAfter(widget.last)
            ? widget.last
            : DateUtils.dateOnly(DateTime.now())),
  );

  bool get _range => widget.maxDays != null;

  static DateTime _monthOf(DateTime day) => DateTime(day.year, day.month);

  /// [offset] months away, kept inside the months that can be picked.
  DateTime _shifted(int offset) {
    final to = DateTime(_month.year, _month.month + offset);
    final first = _monthOf(widget.first), last = _monthOf(widget.last);
    return to.isBefore(first)
        ? first
        : to.isAfter(last)
        ? last
        : to;
  }

  DateTime? _inside(DateTime? day) =>
      day == null || day.isBefore(widget.first) || day.isAfter(widget.last)
      ? null
      : day;

  /// Calendar days from [from] to [to], both counted; in UTC so a daylight
  /// saving change cannot shorten a day.
  static int _span(DateTime from, DateTime to) =>
      DateTime.utc(
        to.year,
        to.month,
        to.day,
      ).difference(DateTime.utc(from.year, from.month, from.day)).inDays +
      1;

  bool _open(DateTime day) {
    if (day.isBefore(widget.first) || day.isAfter(widget.last)) return false;
    final start = _start;
    // While the end is being picked, days past the longest run grey out.
    if (_range && start != null && _end == null && !day.isBefore(start)) {
      return _span(start, day) <= widget.maxDays!;
    }
    return true;
  }

  void _tap(DateTime day) => setState(() {
    final start = _start;
    if (!_range || start == null || _end != null || day.isBefore(start)) {
      _start = day;
      _end = null;
    } else {
      _end = day;
    }
  });

  void _confirm() {
    final start = _start;
    if (start == null) return;
    Navigator.of(context).pop(DateTimeRange(start: start, end: _end ?? start));
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.titleBuilder?.call(context) ?? widget.title;
    final t = context.tokens;
    final colors = t.colors;
    final small = TextStyle(fontSize: 12, color: colors.textSecondary);
    final start = _start, end = _end;
    final canBack = _month.isAfter(_monthOf(widget.first));
    final canNext = _month.isBefore(_monthOf(widget.last));
    // Year steps only where there is more than a year to cross.
    final years =
        (widget.last.year - widget.first.year) * 12 +
            widget.last.month -
            widget.first.month >
        12;
    final status = start == null
        ? _text(context, _range ? 'pickStart' : 'pickDay')
        : !_range
        ? starBridgeDateText(context, start)
        : end == null
        ? _text(context, 'pickEnd')
        : '${starBridgeDateText(context, start)}'
              '${end == start ? '' : ' – ${starBridgeDateText(context, end)}'}'
              ' · ${_text(context, 'days', _span(start, end))}';
    Widget monthLink(String label, int offset, bool enabled) => Semantics(
      label: _text(
        context,
        '${offset < 0 ? 'previous' : 'next'}${offset.abs() > 1 ? 'Year' : 'Month'}',
      ),
      button: true,
      excludeSemantics: true,
      child: StarBridgeActionButton(
        controlKey: ValueKey('date-picker-month:$offset'),
        kind: StarBridgeActionKind.quiet,
        padding: EdgeInsets.zero,
        onActivate: enabled
            ? (_) => setState(() => _month = _shifted(offset))
            : null,
        nativeStyle: TextButton.styleFrom(
          minimumSize: const Size(36, 32),
          padding: EdgeInsets.zero,
          foregroundColor: colors.textPrimary,
          // The theme's family keeps the CJK fallback for the arrows.
          textStyle: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        child: Text(label),
      ),
    );

    return StarBridgeAlertDialog(
      key: const Key('date-picker'),
      title: title ?? _text(context, 'title'),
      // A narrow window scales the month down instead of clipping Sunday.
      content: FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: _DayCell.width * 7,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (years) monthLink('«', -12, canBack),
                  monthLink('‹', -1, canBack),
                  Expanded(
                    child: Text(
                      _monthTitle(context, _month),
                      key: const Key('date-picker-month'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  monthLink('›', 1, canNext),
                  if (years) monthLink('»', 12, canNext),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final day in _weekdays[_language(context)])
                    SizedBox(
                      width: _DayCell.width,
                      child: Text(
                        day,
                        textAlign: TextAlign.center,
                        style: small,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              _MonthGrid(
                month: _month,
                today: DateUtils.dateOnly(DateTime.now()),
                start: start,
                end: end,
                open: _open,
                onTap: _tap,
              ),
              const SizedBox(height: 10),
              Text(
                status,
                key: const Key('date-picker-status'),
                style: TextStyle(fontSize: 13, color: colors.textPrimary),
              ),
              if (_range)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    _text(context, 'max', widget.maxDays),
                    style: small,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        StarBridgeDialogAction.close(label: _text(context, 'back')),
        StarBridgeDialogAction(
          controlKey: const Key('date-picker-confirm'),
          label: _text(context, 'ok'),
          kind: StarBridgeActionKind.secondary,
          onActivate: start == null ? null : (_) => _confirm(),
        ),
      ],
    );
  }
}

/// Six weeks always, so the dialog keeps its height from month to month.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.today,
    required this.start,
    required this.end,
    required this.open,
    required this.onTap,
  });

  final DateTime month, today;
  final DateTime? start, end;
  final bool Function(DateTime) open;
  final ValueChanged<DateTime> onTap;

  @override
  Widget build(BuildContext context) {
    final lead = DateTime(month.year, month.month).weekday - 1;
    return Column(
      children: [
        for (var row = 0; row < 6; row++)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                _cell(
                  DateTime(month.year, month.month, 1 + row * 7 + col - lead),
                ),
            ],
          ),
      ],
    );
  }

  Widget _cell(DateTime day) {
    if (day.month != month.month) {
      return const SizedBox(width: _DayCell.width, height: _DayCell.height);
    }
    final start = this.start, end = this.end;
    final last = end ?? start;
    final edge = day == start || day == last;
    final between =
        start != null &&
        last != null &&
        day.isAfter(start) &&
        day.isBefore(last);
    return _DayCell(
      day: day,
      today: day == today,
      selected: edge,
      band: between
          ? _Band.both
          : start != null && last != null && start != last
          ? day == start
                ? _Band.after
                : day == last
                ? _Band.before
                : _Band.none
          : _Band.none,
      onTap: open(day) ? () => onTap(day) : null,
    );
  }
}

enum _Band { none, before, after, both }

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.today,
    required this.selected,
    required this.band,
    required this.onTap,
  });

  static const width = 40.0, height = 36.0;
  final DateTime day;
  final bool today, selected;
  final _Band band;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final enabled = onTap != null;
    // A run reads as one soft band; its two ends sit on it as solid tiles.
    final bandFill = colors.accentSoft;
    // The band stops at the week's edge instead of poking past an end tile.
    final band = switch (this.band) {
      _Band.after when day.weekday == DateTime.sunday => _Band.none,
      _Band.before when day.weekday == DateTime.monday => _Band.none,
      final other => other,
    };
    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        children: [
          if (band != _Band.none)
            Positioned(
              top: 3,
              bottom: 3,
              left: band == _Band.after ? width / 2 : 0,
              right: band == _Band.before ? width / 2 : 0,
              child: ColoredBox(color: bandFill),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
            // Screen readers hear the whole date and whether it is picked.
            child: Semantics(
              label: starBridgeDateText(context, day),
              selected: selected,
              button: true,
              enabled: enabled,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  key: ValueKey(
                    'date-picker-day:${day.year}-${day.month}-${day.day}',
                  ),
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(6),
                  child: Ink(
                    decoration: BoxDecoration(
                      color: selected ? colors.accent : null,
                      borderRadius: BorderRadius.circular(6),
                      border: today && !selected
                          ? Border.all(color: colors.textSecondary)
                          : null,
                    ),
                    child: Center(
                      child: Text(
                        '${day.day}',
                        semanticsLabel: '',
                        style: TextStyle(
                          fontFamily: 'Rajdhani',
                          fontSize: 16,
                          fontWeight: selected || today
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected
                              ? colors.onAccent
                              : enabled
                              ? colors.textPrimary
                              : colors.textDisabled,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
