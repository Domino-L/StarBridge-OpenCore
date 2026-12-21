import 'package:flutter/material.dart';

import '../../../../design_system/styles/journal_palette.dart';
import '../journal_models.dart';
import '../journal_port.dart';
import 'journal_copy.dart';
import 'journal_parts.dart';
import 'journal_places.dart';

const _firstDays = 4;
const _wall = 'assets/profile-wallpapers/sc-qhd-interior-grd-brt.jpg';

/// Days of one month, newest first.
class JournalDays extends StatefulWidget {
  const JournalDays({
    required this.copy,
    required this.month,
    this.picture = true,
    super.key,
  });

  final JournalCopy copy;
  final JournalMonth month;

  /// Gives the newest first visit of the month a wide picture.
  final bool picture;

  @override
  State<JournalDays> createState() => _JournalDaysState();
}

class _JournalDaysState extends State<JournalDays> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final copy = widget.copy;
    final days = [...widget.month.days]
      ..sort((a, b) => b.date.compareTo(a.date));
    final shown = _all ? days : days.take(_firstDays).toList();
    final wide = widget.picture
        ? days.where((d) => d.star?.kind == JournalKind.firstPlace).firstOrNull
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final day in shown) _day(context, day, identical(day, wide)),
        if (days.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 14),
            child: Center(
              child: JournalButton(
                copy.t('expandRange', {
                  'from': copy.date(days.last.date),
                  'to': copy.date(days[shown.length].date),
                }),
                key: const Key('journal-more-days'),
                onPressed: () => setState(() => _all = true),
              ),
            ),
          ),
      ],
    );
  }

  String _names(List<String> ids, String Function(String) name, String key) {
    final copy = widget.copy;
    final first = ids.take(2).map(name).join(copy.t('list'));
    return ids.length > 2
        ? copy.t(key, {'names': first, 'count': ids.length})
        : first;
  }

  Widget _day(BuildContext context, JournalDay day, bool wide) {
    final style = JournalStyle(context);
    final copy = widget.copy;
    final month = widget.month;
    final ships = _names(
      day.shipIds,
      (id) => copy.ship(month.shipCatalog, id),
      'day.ships',
    );
    final places = _names(
      day.placeIds,
      (id) => copy.place(month.placeCatalog, id),
      'day.places',
    );
    final done = [
      if ((day.missions ?? 0) > 0)
        copy.t('day.missions', {'count': day.missions!}),
      if ((day.achievements ?? 0) > 0)
        copy.t('day.achievements', {'count': day.achievements!}),
      if ((day.shipsDestroyed ?? 0) > 0)
        copy.t('day.destroyed', {'count': day.shipsDestroyed!}),
    ].join(' · ');
    final star = day.star;
    final mark = star == null ? null : '★ ${copy.moment(star, month)}';
    final shipPicture = day.shipIds
        .map((id) => month.shipCatalog[id]?.image)
        .nonNulls
        .firstOrNull;
    final placePicture = day.placeIds
        .map((id) => journalPlaceArt(month.placeCatalog[id]))
        .nonNulls
        .firstOrNull;
    final picture = star != null && star.kind == JournalKind.firstPlace
        ? journalSubjectPicture(copy, month, star).$1 ?? shipPicture
        : shipPicture ?? placePicture;
    final date = SizedBox(
      width: 80,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(copy.weekday(day.date, month.today), style: style.head),
          Text(copy.date(day.date), style: style.note),
        ],
      ),
    );
    final time = day.playSeconds ?? 0;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: JournalCard(
        key: Key('journal-day-${day.date.month}-${day.date.day}'),
        padding: EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: style.radius,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide && mark != null)
                LayoutBuilder(
                  builder: (context, box) => SizedBox(
                    height: (box.maxWidth / 4.5).clamp(140.0, 240.0),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const JournalPicture(
                          _wall,
                          fallback: journalPlaceIcon,
                          alignment: Alignment(0, -.45),
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                JournalPalette.sideShade,
                                JournalPalette.faintShade,
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 16,
                          right: 16,
                          bottom: 12,
                          child: Text(
                            mark,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.size(
                              20,
                              FontWeight.w700,
                              JournalStyle.starOnPicture,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              LayoutBuilder(
                builder: (context, box) {
                  final narrow = box.maxWidth < 620;
                  return ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 84),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      child: Row(
                        spacing: 16,
                        children: [
                          date,
                          if (!narrow)
                            JournalThumb(
                              picture,
                              width: 120,
                              height: 60,
                              fallback: journalShipIcon,
                            ),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // A day listed only for an award or a contract
                                // was not necessarily played: say nothing about
                                // ships then.
                                if (ships.isNotEmpty || time > 0)
                                  Text(
                                    ships.isEmpty
                                        ? copy.t('day.noShip')
                                        : ships,
                                    style: ships.isEmpty
                                        ? style.note
                                        : style.strong,
                                  ),
                                if (places.isNotEmpty)
                                  Text(places, style: style.size(13)),
                                if (done.isNotEmpty)
                                  Text(done, style: style.note),
                                if (narrow && mark != null && !wide)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: JournalMark(mark),
                                  ),
                              ],
                            ),
                          ),
                          if (!narrow && mark != null && !wide)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 260),
                              child: JournalMark(mark),
                            ),
                          SizedBox(
                            width: 112,
                            child: Text(
                              time > 0 ? copy.duration(time) : '',
                              textAlign: TextAlign.right,
                              style: style.size(17, FontWeight.w700),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Earlier months of this year, then earlier years. Each opens in place.
class JournalOlder extends StatelessWidget {
  const JournalOlder({
    required this.copy,
    required this.port,
    required this.history,
    required this.selected,
    required this.keys,
    super.key,
  });

  final JournalCopy copy;
  final JournalPort port;
  final JournalHistory history;
  final DateTime selected;

  /// Targets for the side index, by month or year.
  final GlobalKey Function(String) keys;

  @override
  Widget build(BuildContext context) {
    final older = journalOlderMonths(history, selected);
    final months = older.where((m) => m.month.year == selected.year).toList();
    final years = <int, List<JournalHistoryMonth>>{};
    for (final month in older) {
      if (month.month.year == selected.year) continue;
      (years[month.month.year] ??= []).add(month);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final month in months)
          JournalPastMonth(
            key: keys(journalMonthId(month.month)),
            copy: copy,
            port: port,
            history: history,
            month: month,
            title: copy.monthName(month.month.month),
          ),
        if (years.isNotEmpty) const SizedBox(height: 8),
        for (final year in years.entries)
          JournalPastYear(
            key: keys('${year.key}'),
            copy: copy,
            port: port,
            history: history,
            year: year.key,
            months: year.value,
          ),
      ],
    );
  }
}

String journalMonthId(DateTime month) => '${month.year}-${month.month}';

/// History months before the selected one, newest first.
List<JournalHistoryMonth> journalOlderMonths(
  JournalHistory history,
  DateTime selected,
) =>
    history.months.where((m) => m.month.isBefore(selected)).toList()
      ..sort((a, b) => b.month.compareTo(a.month));

String _summary(
  JournalCopy copy,
  JournalHistory history, {
  required int? seconds,
  required int days,
  required String? ship,
}) => [
  if (seconds != null && seconds >= 3600)
    copy.t('summary.hours', {'hours': copy.number(seconds ~/ 3600)})
  else if (seconds != null && seconds > 0)
    copy.duration(seconds),
  copy.t('summary.days', {'count': days}),
  if (ship != null)
    copy.t('summary.top', {'ship': copy.ship(history.shipCatalog, ship)}),
].join(' · ');

class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.copy,
    required this.title,
    required this.summary,
    required this.open,
    required this.onToggle,
  });

  final JournalCopy copy;
  final String title;
  final String summary;
  final bool open;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: JournalCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          spacing: 12,
          children: [
            SizedBox(width: 80, child: Text(title, style: style.head)),
            Expanded(child: Text(summary, style: style.note)),
            JournalButton(
              copy.t(open ? 'collapse' : 'expand'),
              onPressed: onToggle,
            ),
          ],
        ),
      ),
    );
  }
}

class JournalPastMonth extends StatefulWidget {
  const JournalPastMonth({
    required this.copy,
    required this.port,
    required this.history,
    required this.month,
    required this.title,
    super.key,
  });

  final JournalCopy copy;
  final JournalPort port;
  final JournalHistory history;
  final JournalHistoryMonth month;
  final String title;

  @override
  State<JournalPastMonth> createState() => _JournalPastMonthState();
}

class _JournalPastMonthState extends State<JournalPastMonth> {
  JournalRead? _read;
  JournalMonth? _data;
  bool _open = false;
  bool _failed = false;

  @override
  void dispose() {
    _read?.cancel();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_open) {
      _read?.cancel();
      setState(() => _open = false);
      return;
    }
    final read = _read = JournalRead();
    setState(() {
      _open = true;
      _failed = false;
    });
    if (_data != null) return;
    final result = await widget.port.month(
      month: widget.month.month,
      read: read,
    );
    if (!mounted || read.cancelled) return;
    setState(() {
      _data = result.data;
      _failed = result.data == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    final month = widget.month;
    final data = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PeriodRow(
          copy: widget.copy,
          title: widget.title,
          summary: _summary(
            widget.copy,
            widget.history,
            seconds: month.playSeconds,
            days: month.activeDays,
            ship: month.topModelId,
          ),
          open: _open,
          onToggle: _toggle,
        ),
        if (_open)
          if (data != null)
            JournalDays(copy: widget.copy, month: data, picture: false)
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text(
                widget.copy.t(_failed ? 'unavailable' : 'loading'),
                style: style.note,
              ),
            ),
      ],
    );
  }
}

class JournalPastYear extends StatefulWidget {
  const JournalPastYear({
    required this.copy,
    required this.port,
    required this.history,
    required this.year,
    required this.months,
    super.key,
  });

  final JournalCopy copy;
  final JournalPort port;
  final JournalHistory history;
  final int year;
  final List<JournalHistoryMonth> months;

  @override
  State<JournalPastYear> createState() => _JournalPastYearState();
}

class _JournalPastYearState extends State<JournalPastYear> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final months = widget.months;
    int? seconds;
    final tops = <String, int>{};
    for (final month in months) {
      if (month.playSeconds case final value?) {
        seconds = (seconds ?? 0) + value;
      }
      if (month.topModelId case final id?) {
        tops[id] = (tops[id] ?? 0) + 1;
      }
    }
    final top = tops.entries.fold<MapEntry<String, int>?>(
      null,
      (best, e) => best == null || e.value > best.value ? e : best,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _PeriodRow(
          copy: widget.copy,
          title: widget.copy.t('year', {'year': widget.year}),
          summary: _summary(
            widget.copy,
            widget.history,
            seconds: seconds,
            days: months.fold(0, (sum, m) => sum + m.activeDays),
            ship: top?.key,
          ),
          open: _open,
          onToggle: () => setState(() => _open = !_open),
        ),
        if (_open)
          Padding(
            padding: const EdgeInsets.only(left: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final month in months)
                  JournalPastMonth(
                    key: ValueKey(journalMonthId(month.month)),
                    copy: widget.copy,
                    port: widget.port,
                    history: widget.history,
                    month: month,
                    title: widget.copy.monthName(month.month.month),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
