import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../shared/visible_surface.dart';
import '../../local_records_port.dart';
import '../journal_controller.dart';
import '../journal_models.dart';
import '../journal_port.dart';
import 'journal_copy.dart';
import 'journal_index.dart';
import 'journal_overview.dart';
import 'journal_parts.dart';
import 'journal_places.dart';
import 'journal_timeline.dart';

const _maximumWidth = 1112.0;
const _indexWidth = 100.0;
const _indexFrom = 960.0;

/// The voyage journal: one month at a time, with older history below.
class JournalPage extends StatefulWidget {
  const JournalPage({
    required this.port,
    this.playtime,
    this.footer,
    this.achievement,
    this.now,
    super.key,
  });

  final JournalPort port;
  final JournalPlaytime? playtime;

  /// Record tools that are not part of the journal (import, date totals).
  final Widget? footer;
  final JournalAchievementLookup? achievement;
  final DateTime Function()? now;

  @override
  State<JournalPage> createState() => _JournalPageState();
}

class _JournalPageState extends State<JournalPage> with VisibleSurface {
  late JournalController _controller;
  final _scroll = ScrollController();
  final _anchors = <String, GlobalKey>{};
  String _current = 'month';
  List<String> _order = const ['month'];

  @override
  void initState() {
    _controller = JournalController(widget.port, now: widget.now);
    _scroll.addListener(_followScroll);
    super.initState();
  }

  @override
  void didUpdateWidget(JournalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port) {
      _controller.dispose();
      _controller = JournalController(widget.port, now: widget.now);
      _show(surfaceVisible);
    }
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) => _show(visible);

  void _show(bool visible) {
    final controller = _controller;
    scheduleMicrotask(() {
      if (!mounted || controller != _controller) return;
      final first = visible && !controller.visible;
      unawaited(controller.setVisible(visible));
      if (first && controller.history == null && !controller.loadingHistory) {
        unawaited(controller.loadHistory());
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  GlobalKey _anchor(String id) => _anchors[id] ??= GlobalKey();

  void _jump(String id) {
    final target = _anchors[id]?.currentContext;
    if (target == null) return;
    setState(() => _current = id);
    Scrollable.ensureVisible(
      target,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _followScroll() {
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox) return;
    var current = 'month';
    for (final id in _order) {
      final box = _anchors[id]?.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached) continue;
      if (box.localToGlobal(Offset.zero, ancestor: viewport).dy > 140) break;
      current = id;
    }
    if (current != _current) setState(() => _current = current);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final copy = JournalCopy(context, lookup: widget.achievement);
      return LayoutBuilder(
        builder: (context, box) {
          final result = _controller.month;
          final month = result?.data;
          final history = _controller.history?.data;
          final anchors = month == null
              ? const <JournalAnchor>[]
              : _index(copy, month, history);
          final indexed = box.maxWidth >= _indexFrom && anchors.length > 2;
          _order = [for (final anchor in anchors) anchor.id];
          final side = math.max(24.0, (box.maxWidth - _maximumWidth) / 2);
          final right = indexed ? side + _indexWidth + 4 : side;
          return Stack(
            children: [
              SingleChildScrollView(
                key: const Key('journal-scroll'),
                controller: _scroll,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    JournalBanner(copy, inset: side, playtime: widget.playtime),
                    Padding(
                      padding: EdgeInsets.fromLTRB(side, 14, right, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ..._body(copy, result, history),
                          ?widget.footer,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (indexed)
                Positioned(
                  right: math.max(8, side - 12),
                  top:
                      journalBannerHeight(
                        MediaQuery.sizeOf(context).width,
                        MediaQuery.sizeOf(context).height,
                      ) +
                      60,
                  bottom: 16,
                  width: _indexWidth,
                  child: JournalIndex(
                    anchors: anchors,
                    current: _current,
                    onSelect: _jump,
                  ),
                ),
            ],
          );
        },
      );
    },
  );

  List<JournalAnchor> _index(
    JournalCopy copy,
    JournalMonth month,
    JournalHistory? history,
  ) {
    final older = history == null
        ? const <JournalHistoryMonth>[]
        : journalOlderMonths(history, month.month);
    final sections = [
      if (month.ships.isNotEmpty) (id: 'ships', label: copy.t('ships')),
      if (month.places.isNotEmpty) (id: 'places', label: copy.t('places')),
      if (month.moments.length > 1) (id: 'moments', label: copy.t('moments')),
      if (month.days.isNotEmpty || older.isNotEmpty)
        (id: 'timeline', label: copy.t('timeline')),
    ];
    // A short page needs no index.
    if (month.days.length < 3 && older.isEmpty) return const [];
    return [
      (id: 'month', label: copy.t('thisMonth'), sub: false),
      for (final section in sections)
        (id: section.id, label: section.label, sub: false),
      if (older.isNotEmpty) ...[
        for (final m in older)
          if (m.month.year == month.month.year)
            (
              id: journalMonthId(m.month),
              label: copy.monthName(m.month.month),
              sub: true,
            ),
        for (final year in {
          for (final m in older)
            if (m.month.year != month.month.year) m.month.year,
        })
          (id: '$year', label: copy.t('year', {'year': year}), sub: true),
      ],
    ];
  }

  Widget _message(String text, {VoidCallback? onRetry, JournalCopy? copy}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: JournalCard(
          child: Builder(
            builder: (context) => Column(
              spacing: 10,
              children: [
                Text(text, style: JournalStyle(context).body),
                if (onRetry != null)
                  JournalButton(
                    copy!.t('retry'),
                    key: const Key('journal-retry'),
                    onPressed: onRetry,
                  ),
              ],
            ),
          ),
        ),
      );

  List<Widget> _body(
    JournalCopy copy,
    JournalResult<JournalMonth>? result,
    JournalHistory? history,
  ) {
    final state = result?.state;
    // The record tools below explain an off or unconfirmed record.
    if (state == LocalRecordsState.off ||
        state == LocalRecordsState.confirmationRequired) {
      return const [];
    }
    final month = result?.data;
    if (month == null) {
      return [
        if (state == null)
          _message(copy.t('loading'))
        else
          _message(
            copy.t('unavailable'),
            onRetry: _controller.load,
            copy: copy,
          ),
      ];
    }
    final first = month.firstRecordedDate;
    final empty = month.days.isEmpty;
    // Older logs are only read while the game is closed: say so, or the
    // missing days look lost.
    final waiting = month.backfillWaitingForGame
        ? KeyedSubtree(
            key: const Key('journal-backfill-waiting'),
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _message(copy.t('backfill.waiting')),
            ),
          )
        : null;
    if (empty && first == null && (history?.months.isEmpty ?? true)) {
      return [
        ?waiting,
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: JournalEmpty(copy, key: const Key('journal-empty')),
        ),
      ];
    }
    final shown = month.month;
    final older = history == null
        ? const <JournalHistoryMonth>[]
        : journalOlderMonths(history, shown);
    final current = DateTime(month.today.year, month.today.month);
    final canGoBack =
        older.isNotEmpty ||
        (first != null && DateTime(first.year, first.month).isBefore(shown));
    final ships = month.ships.length > 3;
    final places = month.places.length > 3;
    final moments = month.moments.length > 3;
    final key = ValueKey(journalMonthId(shown));
    Widget anchored(String id, Widget child) =>
        KeyedSubtree(key: _anchor(id), child: child);

    return [
      anchored(
        'month',
        JournalSwitcher(
          copy: copy,
          month: shown,
          onPrevious: canGoBack ? _controller.previousMonth : null,
          onNext: shown.isBefore(current) ? _controller.nextMonth : null,
          onCurrent: shown == current ? null : _controller.currentMonth,
        ),
      ),
      ?waiting,
      const SizedBox(height: 14),
      if (empty)
        _message(copy.t('emptyMonth'))
      else ...[
        JournalOverview(copy: copy, month: month),
        const SizedBox(height: 12),
        // Without a full section below, the index points at the top cards.
        if (!ships && month.ships.isNotEmpty) SizedBox(key: _anchor('ships')),
        if (!places && month.places.isNotEmpty)
          SizedBox(key: _anchor('places')),
        if (!moments && month.moments.length > 1)
          SizedBox(key: _anchor('moments')),
        JournalHighlights(
          copy: copy,
          month: month,
          onShips: ships ? () => _jump('ships') : null,
          onPlaces: places ? () => _jump('places') : null,
          onMoments: moments ? () => _jump('moments') : null,
        ),
        if (ships)
          anchored(
            'ships',
            JournalShipSection(key: key, copy: copy, month: month),
          ),
        if (places)
          anchored(
            'places',
            JournalPlaceSection(key: key, copy: copy, month: month),
          ),
        if (moments)
          anchored(
            'moments',
            JournalMomentSection(key: key, copy: copy, month: month),
          ),
      ],
      if (month.days.isNotEmpty || older.isNotEmpty) ...[
        anchored(
          'timeline',
          JournalHeading(
            copy.t('timeline'),
            [
              copy.monthName(shown.month),
              if ((month.totals.playSeconds ?? 0) >= 3600)
                copy.t('summary.hours', {
                  'hours': copy.number(month.totals.playSeconds! ~/ 3600),
                }),
              if (month.totals.activeDays case final days?)
                copy.t('summary.days', {'count': days}),
            ].join(' · '),
          ),
        ),
        JournalDays(key: key, copy: copy, month: month),
        if (history != null)
          JournalOlder(
            copy: copy,
            port: widget.port,
            history: history,
            selected: shown,
            keys: _anchor,
          ),
      ],
      if (first != null &&
          first.year == shown.year &&
          first.month == shown.month)
        Padding(
          padding: const EdgeInsets.only(left: 2, top: 4),
          child: Builder(
            builder: (context) => Text(
              copy.t('since', {'date': copy.date(first)}),
              style: JournalStyle(context).note,
            ),
          ),
        ),
      const SizedBox(height: 16),
    ];
  }
}
