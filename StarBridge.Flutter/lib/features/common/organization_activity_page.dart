import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_all_events.dart';
import 'organization_activity_copy.dart';
import 'organization_activity_directory.dart';
import 'organization_activity_fillers.dart';
import 'organization_activity_layout.dart';
import 'organization_activity_artwork.dart';
import 'organization_activity_read_notice.dart';
import 'organization_activity_shelf_states.dart';
import 'organization_activity_stage.dart';
import 'organization_activity_reader.dart';
import 'organization_activity_time.dart';
import 'organization_event.dart';
import 'organization_event_compose.dart';
import 'organization_event_history.dart';
import 'organization_event_shelf.dart';
import 'organization_event_view.dart';
import 'organization_holo_art.dart';
import 'organization_poll.dart';
import 'organization_poll_actions.dart';
import 'organization_poll_compose.dart';
import 'organization_poll_history.dart';
import 'organization_poll_view.dart';

typedef ActivityAnnouncement = ({
  String title,
  String body,
  String attribution,
  VoidCallback? open,
});

class OrganizationActivityPage extends StatefulWidget {
  const OrganizationActivityPage({
    required this.title,
    this.art,
    this.session,
    this.target,
    this.profileSourceRef,
    this.opening,
    this.announcement,
    this.history,
    this.rally,
    this.rallyStart,
    this.rallyFallback,
    this.announcementReadFeedback,
    this.announcementAction,
    this.notOffered = true,
    super.key,
  });

  final String title;
  final OrganizationHoloArt? art;
  final BridgeClientSession? session;
  final OrganizationActivityTarget? target;
  final String? profileSourceRef;
  final ActivityOpening? opening;
  final ActivityAnnouncement? announcement;
  final VoidCallback? history;
  final Widget? rally, rallyStart, rallyFallback;
  final Widget? announcementReadFeedback;
  final Widget? announcementAction;
  // Host offers no activity methods (D151): rows say "coming soon" (D204).
  final bool notOffered;

  @override
  State<OrganizationActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<OrganizationActivityPage> {
  OrganizationActivityReader? _reader;
  PollActions? _pollActions, _eventActions;
  String? _stageEvent;
  ActivityReadStamp? _historyStamp;
  // "日历 ›" opens the all-events page on its month; "全部日程" on the list.
  bool _historyCalendar = false;
  // Only the viewer's own "‹ 回到眼下" plays the close in reverse.
  bool _historyClosedByViewer = false;
  final _calendarMonth = ValueNotifier<DateTime?>(null);
  String? _stagePoll, _lastAutomaticPoll;
  (String, GlobalKey)? _stagePollIdentity;
  int? _seenFocus;
  Timer? _clock;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible =
        TickerMode.valuesOf(context).enabled &&
        NativeViewportScope.isActive(context);
    if (_visible && !visible) widget.opening?.cancel();
    _visible = visible;
    _reader?.setActive(visible, opening: visible ? widget.opening : null);
    _scheduleClock();
  }

  @override
  void didUpdateWidget(OrganizationActivityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.target != widget.target ||
        oldWidget.profileSourceRef != widget.profileSourceRef) {
      _bind();
      _reader?.setActive(_visible, opening: widget.opening);
    } else if (widget.opening case final opening?
        when oldWidget.opening != opening && _visible) {
      _reader?.open(opening);
    }
  }

  void _bind() {
    _stagePoll = _lastAutomaticPoll = null;
    _stagePollIdentity = null;
    _seenFocus = null;
    _stageEvent = null;
    _historyStamp = null;
    _pollActions?.dispose();
    _eventActions?.dispose();
    _reader?.removeListener(_scheduleClock);
    _reader?.dispose();
    final session = widget.session, target = widget.target;
    _reader = session == null || session.isClosed || target == null
        ? null
        : OrganizationActivityReader(
            session,
            target,
            profileSourceRef: widget.profileSourceRef,
          );
    _pollActions = _reader == null ? null : PollActions(_reader!);
    _eventActions = _reader == null ? null : PollActions(_reader!);
    _reader?.addListener(_scheduleClock);
  }

  void _scheduleClock() {
    _clock?.cancel();
    final reader = _reader;
    if (!_visible ||
        reader == null ||
        (reader.polls.active.isEmpty && reader.events.isEmpty)) {
      return;
    }
    final page = reader.polls;
    final now = page.now;
    var next = const Duration(seconds: 30);
    for (final poll in page.active) {
      final remaining = poll.closesAt.difference(now);
      if (remaining > Duration.zero && remaining < next) next = remaining;
    }
    for (final event in reader.events) {
      for (final instant in [
        event.started.subtract(const Duration(minutes: 30)),
        event.closes,
        event.started,
        event.ends,
      ]) {
        final remaining = instant.difference(now);
        if (remaining > Duration.zero && remaining < next) next = remaining;
      }
    }
    _clock = Timer(next, () {
      if (!mounted) return;
      final expired = page.polls.any(
        (poll) => !poll.closed(now) && poll.closed(page.now),
      );
      if (expired) unawaited(_reader?.refresh());
      setState(_scheduleClock);
    });
  }

  void _compose() {
    final actions = _pollActions;
    if (actions == null) return;
    unawaited(
      showStarBridgeDialog<void>(
        context,
        useRootNavigator: false,
        builder: (_) => OrganizationPollCompose(
          organization: widget.title,
          actions: actions,
        ),
      ),
    );
  }

  Future<void> _manageEvent(OrganizationEvent event, String method) async {
    final reader = _reader, actions = _eventActions;
    if (reader == null || actions == null || !reader.eventsVisible) return;
    final stamp = reader.stamp;
    final deleting = method == activityEventDelete;
    final confirmed = await showStarBridgeDialog<bool>(
      context,
      useRootNavigator: false,
      builder: (context) => ListenableBuilder(
        listenable: reader,
        builder: (context, _) =>
            !reader.scheduleDialogAvailable(stamp) || reader.stamp != stamp
            ? AlertDialog(
                content: Text(
                  activityStringOf(context, 'activity.common.unavailable'),
                ),
                actions: [
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate: (_) => Navigator.of(context).pop(false),
                    child: Text(
                      activityStringOf(context, 'activity.common.dismiss'),
                    ),
                  ),
                ],
              )
            : AlertDialog(
                title: Text(
                  deleting
                      ? activityStringOf(
                          context,
                          'activity.directory.deleteEvent',
                        )
                      : activityStringOf(
                          context,
                          'activity.compose.cancelEvent',
                        ),
                ),
                content: Text(
                  deleting
                      ? activityStringOf(
                          context,
                          'activity.directory.deleteEventBody',
                        )
                      : activityStringOf(
                          context,
                          'activity.compose.notifyCancel',
                          {'count': event.going},
                        ),
                ),
                actions: [
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate: (_) => Navigator.of(context).pop(false),
                    child: Text(
                      activityStringOf(context, 'activity.common.back'),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(
                      deleting
                          ? activityStringOf(
                              context,
                              'activity.directory.confirmDelete',
                            )
                          : activityStringOf(
                              context,
                              'activity.compose.confirmCancel',
                            ),
                    ),
                  ),
                ],
              ),
      ),
    );
    if (confirmed != true ||
        !mounted ||
        !identical(reader, _reader) ||
        reader.stamp != stamp ||
        !reader.eventsVisible) {
      return;
    }
    if (await actions.submit(method, event.revisionCommand) &&
        deleting &&
        mounted) {
      setState(() => _stageEvent = null);
    }
  }

  void _openEvent(OrganizationEvent event) => _selectEvent(event.id);

  void _selectEvent(String id) => setState(() {
    _stagePoll = null;
    _stageEvent = id;
    _reader?.focusedPoll = null;
    if (_reader?.focusedEvent != id) _reader?.focusedEvent = null;
  });

  Future<void> _composeEvent({
    OrganizationEvent? original,
    OrganizationPoll? poll,
  }) async {
    final reader = _reader, actions = _eventActions;
    if (reader == null || actions == null || !reader.eventsVisible) return;
    final account = reader.session.activeGeneration;
    final id = await showStarBridgeDialog<String>(
      context,
      useRootNavigator: false,
      builder: (_) => OrganizationEventCompose(
        organizationName: widget.title,
        reader: reader,
        actions: actions,
        original: original,
        poll: poll,
      ),
    );
    if (mounted &&
        id != null &&
        identical(reader, _reader) &&
        reader.eventsVisible &&
        reader.session.activeGeneration == account) {
      _selectEvent(id);
    }
  }

  void _eventHistory({bool calendar = false}) => setState(() {
    _historyStamp = _reader?.stamp;
    _historyCalendar = calendar;
    _historyClosedByViewer = false;
  });

  GlobalKey _stagePollKey(String id) {
    if (_stagePollIdentity?.$1 != id) _stagePollIdentity = (id, GlobalKey());
    return _stagePollIdentity!.$2;
  }

  void _closeEventHistory() => setState(() {
    _historyStamp = null;
    _historyClosedByViewer = true;
  });

  Widget? _conversion(
    OrganizationPoll poll,
    DateTime now, {
    BuildContext? historyContext,
  }) {
    if (_reader?.eventsVisible != true || !poll.schedule || !poll.closed(now)) {
      return null;
    }
    final converted =
        poll.convertedEventId ??
        _reader!.events
            .where((row) => row.fromPollId == poll.id)
            .firstOrNull
            ?.id;
    if (converted != null) {
      return TextButton(
        key: const Key('activity-event-converted'),
        onPressed: () {
          if (historyContext != null) Navigator.of(historyContext).pop();
          _selectEvent(converted);
          if (_reader?.events.any((row) => row.id == converted) != true) {
            _reader?.focusEvent(converted);
          }
        },
        child: Text(activityStringOf(context, 'activity.poll.convertedOpen')),
      );
    }
    if (_reader?.canCreateEvent != true ||
        convertibleEventSlots(poll, now).isEmpty) {
      return null;
    }
    return OutlinedButton(
      key: const Key('activity-event-convert'),
      onPressed: () => _composeEvent(poll: poll),
      child: Text(activityStringOf(context, 'activity.compose.convert')),
    );
  }

  void _history() {
    final reader = _reader;
    if (reader == null) return;
    unawaited(
      showStarBridgeDialog<void>(
        context,
        useRootNavigator: false,
        builder: OrganizationActivityTime.capture(
          context,
          (_) => OrganizationPollHistory(
            reader: reader,
            actions: _pollActions,
            scheduleConversion: (context, poll, now) =>
                _conversion(poll, now, historyContext: context),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _clock?.cancel();
    _pollActions?.dispose();
    _eventActions?.dispose();
    _reader?.removeListener(_scheduleClock);
    _reader?.dispose();
    _calendarMonth.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _reader ?? const AlwaysStoppedAnimation(0),
    builder: (context, _) {
      // A service without activities for this scope reads like no reader:
      // "coming soon" rows, nothing sent (D214 C1).
      final scopeOff = _reader?.status == OrganizationActivityStatus.notOffered;
      final reading = _reader != null && !scopeOff;
      final status = scopeOff
          ? OrganizationActivityStatus.ready
          : _reader?.status ?? OrganizationActivityStatus.ready;
      final ready = status == OrganizationActivityStatus.ready;
      final rally = ready ? widget.rally : null;
      // An announcement has its own source: a failed or pending activity read
      // keeps it on the stage.
      final announcement = widget.announcement;
      final notice = !ready && announcement != null;
      final loading =
          status == OrganizationActivityStatus.loading &&
          _reader?.menuWaiting != true;
      final history = ready ? widget.history : null;
      final page = _reader?.polls;
      final now = page?.now ?? DateTime.now();
      final active = page?.active.firstOrNull;
      final focused = (
        _reader?.focusedPoll,
        _reader?.focusedEvent,
        _reader?.focusRevision,
      );
      if (_seenFocus != focused.$3) {
        _seenFocus = focused.$3;
        _stagePoll = focused.$1;
        _stageEvent = focused.$2;
      }
      final showEvents = ready && _reader?.eventsVisible == true;
      // Before the first read lists the feature, a notice's focus must survive.
      if (ready && _reader?.eventsVisible != true) _stageEvent = null;
      if (!showEvents || !_visible || _reader?.stamp != _historyStamp) {
        _historyStamp = null;
      }
      final events = showEvents ? _reader!.events : const <OrganizationEvent>[];
      final upcoming = events
          .where((event) => event.phase(now) != EventPhase.past)
          .toList();
      if (_stageEvent != _reader?.focusedEvent &&
          events.any(
            (event) =>
                event.id == _stageEvent && event.phase(now) == EventPhase.past,
          )) {
        _stageEvent = null;
      }
      final soon = upcoming
          .where((event) => event.phase(now) == EventPhase.soon)
          .firstOrNull;
      final wall = OrganizationActivityTime.of(context);
      final day = wall(now);
      final today = DateTime.utc(day.year, day.month, day.day);
      final tomorrow = today.add(const Duration(days: 1));
      bool closesToday(OrganizationPoll poll) {
        final close = wall(poll.closesAt);
        return DateTime.utc(
          close.year,
          close.month,
          close.day,
        ).isBefore(tomorrow);
      }

      final untilToday = page?.active
          .where((poll) => !poll.hasVoted && closesToday(poll))
          .firstOrNull;
      final auto = rally == null && _stagePoll == null && _stageEvent == null;
      if (!showEvents && rally == null && active != null) {
        _lastAutomaticPoll = active.id;
      }
      final selectedId =
          _stagePoll ??
          (auto
              ? showEvents
                    ? (soon == null ? untilToday?.id : null)
                    : _lastAutomaticPoll
              : null);
      final selectedEventId = showEvents
          ? _stageEvent ??
                (auto && selectedId == null
                    ? (soon ?? upcoming.firstOrNull)?.id
                    : null)
          : null;
      final selectedEvent = events
          .where((event) => event.id == selectedEventId)
          .firstOrNull;
      final missingEvent =
          showEvents && selectedEventId != null && selectedEvent == null;
      final remainingEvents = upcoming
          .where((event) => event.id != selectedEvent?.id)
          .toList();
      final upcomingSoon = remainingEvents
          .where((event) => event.phase(now) == EventPhase.soon)
          .toList();
      final upcomingLater = remainingEvents
          .where((event) => event.phase(now) != EventPhase.soon)
          .toList();
      final monday = today.subtract(Duration(days: day.weekday - 1));
      final nextMonday = monday.add(const Duration(days: 7));
      final weekCount = upcoming.where((event) {
        final date = wall(event.started);
        final day = DateTime.utc(date.year, date.month, date.day);
        return !day.isBefore(monday) && day.isBefore(nextMonday);
      }).length;
      final selected = page?.polls
          .where((poll) => poll.id == selectedId)
          .firstOrNull;
      final otherPolls =
          page?.active.where((poll) => poll.id != selected?.id) ??
          const <OrganizationPoll>[];
      final createPoll = ready && _reader?.canCreatePoll == true
          ? _compose
          : null;
      final art = widget.art;
      final image = art?.image(
        fit: BoxFit.fill,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
      final missingFocusedPoll =
          ready && selectedId != null && _reader?.focusedPoll == selectedId;
      final defaultStage =
          selected == null &&
          !missingFocusedPoll &&
          selectedEvent == null &&
          !missingEvent;
      final eventActions = _eventActions;
      final eventPhase = selectedEvent?.phase(now);
      final clearEvent =
          eventPhase == EventPhase.soon || eventPhase == EventPhase.running;
      void openRally() => setState(() {
        _stageEvent = _stagePoll = null;
        _reader?.focusedPoll = null;
        _reader?.focusedEvent = null;
      });
      String t(String key) => activityText(context, key);
      ActivityShelf eventShelf(String id, List<OrganizationEvent> rows) => (
        id: id,
        label: rows.first.title,
        content: OrganizationEventShelf(
          events: rows,
          now: now,
          weekCount: weekCount,
          actions: eventActions!,
          open: _openEvent,
        ),
        open: () => _openEvent(rows.first),
      );
      final shelves = <ActivityShelf>[
        if (!defaultStage && rally != null)
          (
            id: 'rally',
            label: t('rally'),
            content: InkWell(onTap: openRally, child: rally),
            open: openRally,
          ),
        if (upcomingSoon.isNotEmpty)
          eventShelf('event-soon', [...upcomingSoon, ...upcomingLater]),
        for (final poll in otherPolls.where(closesToday))
          _shelfPoll(
            poll,
            now,
            image == null ? null : ActivityWindowArtwork(child: image),
          ),
        if (upcomingSoon.isEmpty && upcomingLater.isNotEmpty)
          eventShelf('event-upcoming', upcomingLater),
        for (final poll in otherPolls.where((poll) => !closesToday(poll)))
          _shelfPoll(
            poll,
            now,
            image == null ? null : ActivityWindowArtwork(child: image),
          ),
        if ((!defaultStage || rally != null) && announcement != null)
          (
            id: 'announcement',
            label: announcement.title,
            // D501: the row uses its room for the attribution and the start
            // of the body, not only the title.
            content: ActivityAnnouncementShelf(announcement: announcement),
            open: announcement.open,
          ),
      ];
      final realShelves = shelves.length;
      shelves.addAll(
        activityFillerShelves(
          context,
          free: 3 - shelves.length,
          reading: reading,
          notOffered: widget.notOffered || scopeOff,
          scheduleRow:
              ready &&
              (scopeOff || _reader?.readError == null) &&
              (!showEvents || upcoming.isEmpty),
          showEvents: showEvents,
          pollRow: active == null,
          createPoll: createPoll,
        ),
      );
      final layout = OrganizationActivityLayout(
        key: const Key('organization-activity-page'),
        title: widget.title,
        art: widget.art,
        clearStage: clearEvent || defaultStage && rally != null,
        halfStage:
            rally == null &&
            active == null &&
            selected == null &&
            (eventPhase == EventPhase.upcoming ||
                defaultStage && announcement != null),
        calendar: showEvents ? () => _eventHistory(calendar: true) : null,
        animateClose: _historyClosedByViewer,
        allEvents: _historyStamp == null
            ? null
            : ActivityAllEventsDeck(
                back: _closeEventHistory,
                calendar: _historyCalendar,
                monthShown: _calendarMonth,
                reader: _reader!,
                actions: eventActions!,
                stamp: _historyStamp!,
                current: activityCurrentItems(
                  locale: Localizations.maybeLocaleOf(context),
                  shelves: shelves,
                  event: selectedEvent,
                  poll: selected,
                  rally: defaultStage && rally != null ? openRally : null,
                  announcement: defaultStage && rally == null
                      ? announcement?.title
                      : null,
                  now: now,
                  wall: wall,
                ),
              ),
        stage: selectedEvent != null
            ? OrganizationEventView(
                key: ValueKey('event:${selectedEvent.id}'),
                event: selectedEvent,
                now: now,
                reader: _reader!,
                actions: eventActions!,
                weekCount: weekCount,
                readOnly: eventPhase == EventPhase.past,
                edit: selectedEvent.canEdit
                    ? () => _composeEvent(original: selectedEvent)
                    : null,
                manage: selectedEvent.cancelled && selectedEvent.canDelete
                    ? () => _manageEvent(selectedEvent, activityEventDelete)
                    : !selectedEvent.canEdit && selectedEvent.canCancel
                    ? () => _manageEvent(selectedEvent, activityEventCancel)
                    : null,
                open: () => openEventDetails(
                  context,
                  _reader!,
                  eventActions,
                  selectedEvent,
                ),
              )
            : missingEvent
            ? Text(activityStringOf(context, 'activity.event.notFound'))
            : ready && selected != null
            ? OrganizationPollView(
                key: _stagePollKey(selected.id),
                poll: selected,
                now: now,
                actions: _pollActions,
                scheduleConversion: _conversion(selected, now),
                leaderBackground: image == null
                    ? null
                    : ActivityWindowArtwork(child: image),
              )
            : missingFocusedPoll
            ? Text(activityStringOf(context, 'activity.error.pollMissing'))
            : rally == null
            ? _stage(
                context,
                notice ? OrganizationActivityStatus.ready : status,
                announcement,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: widget.announcementReadFeedback == null ? 0 : 12,
                children: [
                  rally,
                  ?widget.announcementReadFeedback,
                  ?widget.announcementAction,
                ],
              ),
        stageOwnsScroll: ready && selected != null,
        shelves: ready
            ? [for (final shelf in shelves) shelf.content]
            : activityReadStatusShelves(
                context,
                loading: loading,
                heading: _readHeading(context, status),
                detailKey: _statusCopy(status).$2,
                retry: _retry(status),
                retryDisabled: _reader?.retryAfterSeconds != null,
              ),
        // The schedule row always shows; the poll and teams rows only when
        // they fit whole.
        optionalShelvesFrom: ready ? realShelves : 1,
        directory: (visibleShelves) => ActivityDirectory(
          overflow: ready ? shelves.skip(visibleShelves) : const [],
          history: history,
          ready: ready && reading,
          preview: !reading,
          notOffered: widget.notOffered || scopeOff,
          createPoll: createPoll,
          pollHistory: ready && reading ? _history : null,
          allEvents: showEvents ? _eventHistory : null,
          createEvent: showEvents && _reader?.canCreateEvent == true
              ? () => _composeEvent()
              : null,
        ),
      );
      final Widget body = showEvents
          ? ActivityScheduleDialogViewport(child: layout)
          : layout;
      return activityWithReadFeedback(context, _reader, body);
    },
  );

  ActivityShelf _shelfPoll(OrganizationPoll poll, DateTime now, Widget? image) {
    void open() => setState(() {
      _stageEvent = null;
      _stagePoll = poll.id;
      _reader?.focusedEvent = null;
    });
    return (
      id: 'poll:${poll.id}',
      label: poll.title,
      content: OrganizationPollView(
        key: ValueKey('shelf:${poll.id}'),
        poll: poll,
        now: now,
        actions: _pollActions,
        shelf: true,
        open: open,
        leaderBackground: image,
      ),
      open: open,
    );
  }

  Widget _stage(
    BuildContext context,
    OrganizationActivityStatus status,
    ActivityAnnouncement? announcement,
  ) => activityStatusStage(
    context,
    status: status,
    reader: _reader,
    announcement: announcement,
    announcementReadFeedback: widget.announcementReadFeedback,
    history: widget.history,
    rallyFallback: widget.rallyFallback,
    rallyStart: widget.rallyStart,
    announcementAction: widget.announcementAction,
  );

  (String, String?) _statusCopy(OrganizationActivityStatus status) =>
      activityStatusCopy(
        status,
        automaticRetry:
            _reader?.automaticRetry == true &&
            _reader?.retryAfterSeconds == null,
      );

  String _readHeading(BuildContext context, OrganizationActivityStatus s) =>
      activityReadHeading(context, s, _reader);

  VoidCallback? _retry(OrganizationActivityStatus status) =>
      activityReadRetry(status, _reader);
}
