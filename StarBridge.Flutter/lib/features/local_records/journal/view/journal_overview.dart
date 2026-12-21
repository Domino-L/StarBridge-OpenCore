import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../design_system/icons/standard_icon.dart';
import '../../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../../design_system/interaction/starbridge_icon_action.dart';
import '../journal_models.dart';
import 'journal_copy.dart';
import 'journal_parts.dart';

/// ‹ month › replaces a row of month tabs.
class JournalSwitcher extends StatelessWidget {
  const JournalSwitcher({
    required this.copy,
    required this.month,
    required this.onPrevious,
    required this.onNext,
    required this.onCurrent,
    super.key,
  });

  final JournalCopy copy;
  final DateTime month;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback? onCurrent;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    Widget arrow(
      String key,
      StandardIconSemantic icon,
      VoidCallback? onPressed,
    ) => StarBridgeIconAction(
      controlKey: Key('journal-$key'),
      constraints: const BoxConstraints.tightFor(width: 32, height: 32),
      padding: EdgeInsets.zero,
      icon: StandardIcon(icon, size: 18),
      label: copy.t(key),
      onActivate: onPressed == null ? null : (_) => onPressed(),
    );
    return Row(
      spacing: 12,
      children: [
        arrow('previousMonth', StandardIconSemantic.chevronLeft, onPrevious),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 120),
          child: Text(
            copy.yearMonth(month),
            key: const Key('journal-month-label'),
            textAlign: TextAlign.center,
            style: style.size(18, FontWeight.w700),
          ),
        ),
        arrow('nextMonth', StandardIconSemantic.chevronRight, onNext),
        const Spacer(),
        if (onCurrent != null)
          JournalButton(
            copy.t('currentMonth'),
            key: const Key('journal-current-month'),
            onPressed: onCurrent,
          ),
      ],
    );
  }
}

/// Hours, the days of the month and every count in one card.
class JournalOverview extends StatelessWidget {
  const JournalOverview({required this.copy, required this.month, super.key});

  final JournalCopy copy;
  final JournalMonth month;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final totals = month.totals;
    final seconds = totals.playSeconds;
    final longest = totals.longestDay;
    final active = totals.activeDays;
    final facts = [
      if (active != null)
        copy.t(totals.elapsedDays > active ? 'onlineOf' : 'online', {
          'elapsed': totals.elapsedDays,
          'active': active,
        }),
      if (longest != null && (active ?? 0) > 2)
        copy.t('longest', {
          'date': copy.date(longest.date),
          'duration': copy.duration(longest.seconds),
        }),
    ];
    final stats = [
      for (final (key, value) in [
        ('missions', totals.missions),
        ('achievements', totals.achievements),
        ('quantumJumps', totals.quantumJumps),
        ('downs', totals.downs),
        ('shipsDestroyed', totals.shipsDestroyed),
      ])
        if (value != null && value > 0)
          (copy.number(value), copy.t('stat.$key')),
    ];
    final headline = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          copy.t('monthPlaytime', {'month': copy.monthName(month.month.month)}),
          style: style.note,
        ),
        Text(
          seconds == null ? copy.t('noPlaytime') : copy.duration(seconds),
          key: const Key('journal-total'),
          style: style.size(seconds == null ? 20 : 40, FontWeight.w700),
        ),
        if (facts.isNotEmpty) Text(facts.join(' · '), style: style.note),
      ],
    );
    return JournalCard(
      key: const Key('journal-overview'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final chart = JournalChart(copy: copy, month: month);
              return box.maxWidth < 620
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        headline,
                        SizedBox(height: 100, child: chart),
                      ],
                    )
                  : SizedBox(
                      height: 112,
                      child: Row(
                        spacing: 24,
                        children: [
                          SizedBox(width: 290, child: headline),
                          Expanded(child: chart),
                        ],
                      ),
                    );
            },
          ),
          if (stats.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Container(height: 1, color: style.line),
            ),
            // Equal columns split by hairlines, the figure over its name.
            Row(
              children: [
                for (final (index, (value, words)) in stats.indexed)
                  Expanded(
                    child: Container(
                      padding: EdgeInsets.only(left: index == 0 ? 0 : 16),
                      decoration: index == 0
                          ? null
                          : BoxDecoration(
                              border: Border(
                                left: BorderSide(color: style.line),
                              ),
                            ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(value, style: style.size(24, FontWeight.w700)),
                          Text(
                            words,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.note,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One bar a day; with only a few days, one tile for each instead.
class JournalChart extends StatelessWidget {
  const JournalChart({required this.copy, required this.month, super.key});

  final JournalCopy copy;
  final JournalMonth month;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final played = {
      for (final day in month.days)
        if ((day.playSeconds ?? 0) > 0) day.date.day: day.playSeconds!,
    };
    if (played.isEmpty) return const SizedBox();
    if (played.length <= 2) {
      final days = played.keys.toList()..sort();
      return Row(
        key: const Key('journal-day-tiles'),
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: 12,
        children: [
          for (final day in days)
            Flexible(
              child: Container(
                width: 172,
                height: 76,
                decoration: BoxDecoration(
                  color: style.fill,
                  borderRadius: style.radius,
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      copy.date(
                        DateTime(month.month.year, month.month.month, day),
                      ),
                      style: style.note,
                    ),
                    Text(
                      copy.duration(played[day]!),
                      style: style.size(18, FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }
    final length = DateTime(month.month.year, month.month.month + 1, 0).day;
    final best = played.values.reduce(math.max);
    final labels = {1, 5, 10, 15, 20, 25, length};
    return Row(
      key: const Key('journal-day-bars'),
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: 3,
      children: [
        for (var day = 1; day <= length; day++)
          Expanded(
            child: StarBridgeTooltip(
              message: played[day] == null
                  ? ''
                  : '${copy.date(DateTime(month.month.year, month.month.month, day))}'
                        ' · ${copy.duration(played[day]!)}',
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Container(
                    height: played[day] == null
                        ? 2
                        : math.max(4, 76 * played[day]! / best),
                    decoration: BoxDecoration(
                      color: played[day] == null
                          ? style.line
                          : style.accent.withValues(
                              alpha: played[day] == best ? 1 : .5,
                            ),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(2),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 20,
                    child: OverflowBox(
                      maxWidth: 40,
                      child: Text(
                        labels.contains(day) ? '$day' : '',
                        textAlign: TextAlign.center,
                        style: style.note.copyWith(fontSize: 11),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
