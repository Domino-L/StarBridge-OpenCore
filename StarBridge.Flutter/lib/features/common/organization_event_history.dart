import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_layout.dart';
import 'organization_activity_metrics.dart';
import 'organization_activity_read_notice.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_calendar.dart';
import 'organization_event_history_rows.dart';
import 'organization_event_view.dart';
import 'organization_event_reminder.dart' show eventErrorText;
import 'organization_poll_actions.dart';

void openEventDetails(
  BuildContext context,
  OrganizationActivityReader reader,
  PollActions actions,
  OrganizationEvent event, {
  OrganizationEvent? Function()? resolveEvent,
  ValueChanged<StarBridgeDialogRoute<void>>? onRouteCreated,
}) {
  final stamp = reader.stamp;
  final lookup =
      resolveEvent ??
      () =>
          reader.events.where((row) => row.id == event.id).firstOrNull ?? event;
  unawaited(
    showStarBridgeDialog<void>(
      context,
      useRootNavigator: false,
      onRouteCreated: onRouteCreated,
      builder: OrganizationActivityTime.capture(
        context,
        (context) => ListenableBuilder(
          listenable: reader,
          builder: (context, _) {
            final available =
                reader.scheduleDialogAvailable(stamp) && reader.stamp == stamp;
            final current = available ? lookup() : null;
            return ActivityScheduleDialogViewport(
              child: Dialog(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: ActivityMetrics.of(context)(
                      ActivityPx.composeWidth,
                    ),
                  ),
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(
                      ActivityMetrics.of(context)(ActivityPx.composePadX),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Align(
                          alignment: Alignment.centerRight,
                          child: CloseButton(
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ),
                        if (current != null)
                          OrganizationEventView(
                            event: current,
                            now: reader.polls.now,
                            reader: reader,
                            actions: actions,
                            readOnly: true,
                          )
                        else
                          Text(
                            activityStringOf(
                              context,
                              'activity.event.notFound',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class OrganizationEventHistory extends StatefulWidget {
  const OrganizationEventHistory({
    required this.reader,
    required this.actions,
    required this.stamp,
    required this.onInvalidated,
    this.initialMonth = false,
    this.monthShown,
    super.key,
  });
  final OrganizationActivityReader reader;
  final PollActions actions;
  final ActivityReadStamp stamp;
  final VoidCallback onInvalidated;

  /// Opens on the month calendar ("日历 ›") instead of the list.
  final bool initialMonth;

  /// The month the calendar shows, or null while the list shows; the page
  /// draws the large month beside the diagonal from it.
  final ValueNotifier<DateTime?>? monthShown;
  @override
  State<OrganizationEventHistory> createState() => _EventHistoryState();
}

class _EventHistoryState extends State<OrganizationEventHistory> {
  OrganizationActivityReader get _reader => widget.reader;
  final _past = <String, OrganizationEvent>{};
  Map<String, Object?>? _cursor;
  bool _pastTab = false, _loaded = false, _loading = false;
  late bool _month = widget.initialMonth;
  String? _error;
  DateTime? _monthStart;
  StarBridgeDialogRoute<void>? _details;

  bool get _current =>
      mounted && _reader.eventsVisible && widget.stamp == _reader.stamp;

  void _closeDetails() {
    retireStarBridgeDialog(_details, includeClosing: true);
    _details = null;
  }

  void _openDetails(OrganizationEvent event) {
    if (!_current || _details?.isActive == true) return;
    openEventDetails(
      context,
      _reader,
      widget.actions,
      event,
      resolveEvent: () => _current && _error == null
          ? _reader.events.where((row) => row.id == event.id).firstOrNull ??
                _past[event.id]
          : null,
      onRouteCreated: (route) => _details = route,
    );
  }

  @override
  void initState() {
    super.initState();
    if (_month) scheduleMicrotask(() => unawaited(_load()));
  }

  @override
  void dispose() {
    _closeDetails();
    super.dispose();
  }

  Future<void> _load([Map<String, Object?>? retryCursor]) async {
    if (!_current ||
        _loading ||
        _reader.retryAfterSeconds != null ||
        (_loaded && _cursor == null)) {
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final opened = widget.stamp;
    final cursor = Map<String, Object?>.of(retryCursor ?? _cursor ?? const {});
    try {
      final page = await _reader.eventHistory(cursor);
      if (!_current) return;
      setState(() {
        for (final event in page.events) {
          _past[event.id] = event;
        }
        final next = page.cursor;
        _cursor =
            next?['eventId'] == _cursor?['eventId'] &&
                next?['startsAt'] == _cursor?['startsAt']
            ? null
            : next;
        _loaded = true;
      });
    } on Object catch (error) {
      if (!_current) return;
      final code = activityError(error);
      if (code == 'activities.readBudgetExceeded') {
        _reader.retryPageAfterBudget(opened, () {
          if (_current &&
              opened == _reader.stamp &&
              ModalRoute.of(context)?.isActive != false &&
              (_pastTab || _month)) {
            unawaited(_load(cursor));
          }
        });
        return;
      }
      _closeDetails();
      setState(() {
        _past.clear();
        _cursor = null;
        _loaded = false;
        _error = code;
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (!_current) widget.onInvalidated();
      }
    }
  }

  void _choosePast(bool value) {
    setState(() {
      _pastTab = value;
      _month = false;
    });
    if (value && !_loaded && _error == null) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final wall = OrganizationActivityTime.of(context);
    final now = _reader.polls.now;
    final upcoming = _reader.events
        .where((event) => !event.started.isBefore(now))
        .toList();
    final expired =
        {
          ..._past,
          if (_loaded)
            for (final event in _reader.events)
              if (event.phase(now) == EventPhase.past) event.id: event,
        }.values.toList()..sort((left, right) {
          final time = right.started.compareTo(left.started);
          return time == 0 ? right.id.compareTo(left.id) : time;
        });
    final rows = _pastTab ? expired : upcoming;
    final showHistoryError = (_pastTab || _month) && _error != null;
    final months = <(int, int), List<OrganizationEvent>>{};
    for (final event in rows) {
      final start = wall(event.started);
      months.putIfAbsent((start.year, start.month), () => []).add(event);
    }
    final selectedMonth = _monthStart ?? wall(now);
    final shown = _month
        ? DateTime(selectedMonth.year, selectedMonth.month)
        : null;
    if (widget.monthShown case final notifier? when notifier.value != shown) {
      scheduleMicrotask(() {
        if (mounted) notifier.value = shown;
      });
    }
    void changeMonth(int offset) => setState(() {
      _monthStart = DateTime(selectedMonth.year, selectedMonth.month + offset);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: s(ActivityPx.allEventsTabsTop),
          ),
          child: ActivityHistorySectionLabel(
            activityStringOf(context, 'activity.history.title'),
            activityStringOf(context, 'activity.history.hint'),
          ),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: s(ActivityPx.allEventsTabsGap),
              children: [
                _HistoryTab(
                  key: const Key('activity-event-upcoming'),
                  label: activityStringOf(
                    context,
                    'activity.history.upcoming',
                    {'count': upcoming.length},
                  ),
                  selected: !_pastTab && !_month,
                  choose: () => _choosePast(false),
                ),
                _HistoryTab(
                  key: const Key('activity-event-past'),
                  label: activityStringOf(context, 'activity.history.past'),
                  selected: _pastTab && !_month,
                  choose: () => _choosePast(true),
                ),
              ],
            ),
            Padding(
              padding: EdgeInsets.only(
                right: OrganizationActivitySizing.isCompact(context)
                    ? 0
                    : s(ActivityPx.allEventsMonthLinkInset),
              ),
              child: TextButton(
                key: const Key('activity-event-month'),
                onPressed: () {
                  setState(() => _month = !_month);
                  if (_month && !_loaded && _error == null) unawaited(_load());
                },
                style: TextButton.styleFrom(
                  foregroundColor: colors.textPrimary,
                  minimumSize: Size.zero,
                  padding: EdgeInsets.symmetric(
                    horizontal: s(ActivityPx.allEventsChevronInset),
                    vertical: s(ActivityPx.allEventsTabPadding),
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: activityButtonText(
                    context,
                    s(ActivityPx.allEventsDetail),
                  ),
                ),
                child: Text(
                  _month
                      ? activityStringOf(context, 'activity.history.showList')
                      : activityStringOf(context, 'activity.history.showMonth'),
                ),
              ),
            ),
          ],
        ),
        if (_month && !showHistoryError)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: s(ActivityPx.allEventsSectionGap)),
              child: ActivityEventCalendar(
                month: selectedMonth,
                events: [
                  ..._reader.events.where(
                    (event) => event.phase(now) != EventPhase.past,
                  ),
                  ...expired,
                ],
                polls: _reader.polls.active,
                announcementDays: _reader.announcementDays,
                now: now,
                wall: wall,
                openEvent: _openDetails,
                changeMonth: changeMonth,
              ),
            ),
          ),
        Expanded(
          flex: _month && !showHistoryError ? 0 : 1,
          child: ListView(
            shrinkWrap: _month,
            key: ValueKey((_pastTab, _month)),
            primary: false,
            padding: EdgeInsets.only(
              top: _month ? 0 : s(ActivityPx.allEventsFirstMonthGap),
            ),
            children: [
              if (showHistoryError)
                Text(eventErrorText(context, _error!))
              else if (_month)
                const SizedBox.shrink()
              else ...[
                for (final (index, month) in months.entries.indexed) ...[
                  if (index > 0)
                    SizedBox(height: s(ActivityPx.allEventsMonthGap)),
                  _HistoryMonth(
                    month: month.key.$2,
                    count: month.value.length,
                    year: month.key.$1 == wall(now).year ? null : month.key.$1,
                  ),
                  for (final event in month.value)
                    EventHistoryRow(
                      key: ValueKey('activity-all-events-row:${event.id}'),
                      event: event,
                      past: _pastTab,
                      open: () => _openDetails(event),
                    ),
                ],
                if (rows.isEmpty && (!_pastTab || !_loading))
                  Text(
                    _pastTab
                        ? activityStringOf(context, 'activity.history.noPast')
                        : activityStringOf(
                            context,
                            'activity.history.noUpcoming',
                          ),
                  ),
              ],
              if (_pastTab || _month) ...[
                if (_loading)
                  Text(activityStringOf(context, 'activity.common.loading'))
                else if (_cursor != null || !_loaded)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _reader.retryAfterSeconds != null
                        ? const ActivityDisabledRetry(
                            Key('activity-event-history-next'),
                          )
                        : TextButton(
                            key: const Key('activity-event-history-next'),
                            onPressed: _load,
                            child: Text(
                              _error == null
                                  ? activityStringOf(
                                      context,
                                      'activity.common.more',
                                    )
                                  : activityStringOf(
                                      context,
                                      'activity.common.retry',
                                    ),
                            ),
                          ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class ActivityHistorySectionLabel extends StatelessWidget {
  const ActivityHistorySectionLabel(this.title, this.hint, {super.key});
  final String title, hint;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    return Text.rich(
      TextSpan(
        style: TextStyle(
          color: colors.textSecondary,
          fontSize: s(ActivityPx.allEventsDetail),
          letterSpacing: s(ActivityPx.allEventsHintTracking),
        ),
        children: [
          TextSpan(
            text: title,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: s(ActivityPx.allEventsLabel),
              fontWeight: FontWeight.w700,
              letterSpacing: s(ActivityPx.allEventsTracking),
            ),
          ),
          const TextSpan(text: '　'),
          TextSpan(text: hint),
        ],
      ),
    );
  }
}

class _HistoryTab extends StatelessWidget {
  const _HistoryTab({
    required this.label,
    required this.selected,
    required this.choose,
    super.key,
  });
  final String label;
  final bool selected;
  final VoidCallback choose;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: choose,
        style: TextButton.styleFrom(
          foregroundColor: selected ? colors.textPrimary : colors.textSecondary,
          minimumSize: Size.zero,
          padding: EdgeInsets.only(bottom: s(ActivityPx.allEventsTabPadding)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: activityButtonText(
            context,
            s(ActivityPx.allEventsTabsText),
          ),
          shape: const RoundedRectangleBorder(),
        ).copyWith(side: const WidgetStatePropertyAll(BorderSide.none)),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected
                    ? OrganizationActivityPalette.eventHistoryTab
                    : Colors.transparent,
                width: s(ActivityPx.allEventsTabUnderline),
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.only(bottom: s(ActivityPx.allEventsTabPadding)),
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

class _HistoryMonth extends StatelessWidget {
  const _HistoryMonth({required this.month, required this.count, this.year});

  final int month, count;
  final int? year;

  @override
  Widget build(BuildContext context) {
    final s = ActivityMetrics.of(context);
    final colors = context.tokens.colors;
    final monthLabel = activityMonth(
      month,
      Localizations.maybeLocaleOf(context),
    );
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: s(ActivityPx.allEventsMonthHeight),
      ),
      child: Text.rich(
        TextSpan(
          style: TextStyle(
            fontSize: s(ActivityPx.allEventsLabel),
            letterSpacing: s(ActivityPx.allEventsTracking),
            color: colors.textSecondary,
          ),
          children: [
            TextSpan(
              text: year == null
                  ? monthLabel
                  : activityStringOf(context, 'activity.date.withYearMonth', {
                      'year': year!,
                      'month': monthLabel,
                    }),
              style: TextStyle(
                color: colors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: activityStringOf(context, 'activity.history.monthCount', {
                'count': count,
              }),
            ),
          ],
        ),
      ),
    );
  }
}
