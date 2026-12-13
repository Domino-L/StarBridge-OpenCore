import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/activity_scope_handoff.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'organization_activity_read_payload.dart';
import 'organization_activity_read_state.dart';
import 'organization_activity_scope.dart';
import 'organization_announcement_day.dart';
import 'organization_event.dart';
import 'organization_poll.dart';

export '../../platform/bridge/activity_scope_handoff.dart'
    show activityScopeMethod, activityReadMethod, activityInvalidatedEvent;

export 'organization_activity_scope.dart'
    show OrganizationActivityScope, reprobeOrganizationActivities;
export 'organization_activity_read_state.dart'
    show
        OrganizationActivityTarget,
        OrganizationActivityStatus,
        activityTargetFromNotification,
        activityError,
        isActivityScopeUnsupported;

typedef ActivityReadStamp = ({
  int epoch,
  int account,
  int? connection,
  OrganizationActivityScope scope,
  String reference,
});

final class OrganizationActivityReader extends ChangeNotifier {
  OrganizationActivityReader(
    this.session,
    this.target, {
    DateTime Function()? now,
    String? profileSourceRef,
  }) : _now = now ?? DateTime.now,
       _projection = OrganizationActivityReadProjection(
         target,
         profileSourceRef,
       ) {
    _menuOwnsScope.addListener(_onMenuChanged);
    protocol.addListener(_onProtocol);
    _connection = protocol.readConnection.value;
    protocol.readConnection.addListener(_onConnection);
    session.hostCapabilityChanges.addListener(_onCapabilities);
    _generation = session.observeGenerationChanges((_, _) {
      _restartedForConnection = null;
      focusedPoll = focusedEvent = null;
      focusRevision++;
      _restart();
    });
    _events = session.events.listen(_onEvent);
    session.closedChanged.addListener(_onSessionClosed);
  }

  final BridgeClientSession session;
  final OrganizationActivityTarget target;
  final DateTime Function() _now;
  final OrganizationActivityReadProjection _projection;
  static const cacheLifetime = Duration(minutes: 5);
  static const menuWait = Duration(seconds: 3);
  static const _budgetError = 'activities.readBudgetExceeded';
  late final protocol = ActivityProtocol.of(session);
  late final void Function() _generation;
  late final StreamSubscription<BridgeEnvelope> _events;
  int? _connection, _restartedForConnection;
  late final _menuOwnsScope = ActivityScopeHandoff.of(session).menuOwnsScope;
  bool get _available =>
      !_disposed && !session.isClosed && !_menuOwnsScope.value;
  bool get _canRead => _active && _available;
  bool automaticRetry = false;
  int? retryAfterSeconds;
  bool menuWaiting = false;
  DateTime? _readAt;
  int _writeRevision = 0;
  OrganizationActivityScope? _scope;
  ActivityOpening? _navigationOpening;
  Timer? _retry, _menuTimer;
  VoidCallback? _budgetRetry;
  bool _active = false, _disposed = false;
  Completer<ActivityReadStamp?>? _flight;
  Completer<ActivityReadStamp?>? _queued;
  ActivityReadStamp? lastRead;
  bool _invalidated = false;
  bool _pendingRefresh = false;
  bool get refreshing =>
      complete != null && (_flight != null || _pendingRefresh);
  int _epoch = 0;

  OrganizationActivityStatus status = OrganizationActivityStatus.loading;
  bool? complete;
  bool canCreatePoll = false, canCreateEvent = false;

  /// Days the organization's announcements are about (D520); none from
  /// servers or Hosts that do not send them.
  List<ActivityAnnouncementDay> announcementDays = const [];
  PollPage polls = const PollPage();
  OrganizationEventPage _eventsPage = const OrganizationEventPage();
  bool get eventsVisible => protocol.eventsVisible;

  bool scheduleDialogAvailable(ActivityReadStamp? opened) =>
      _active &&
      eventsVisible &&
      opened?.account == session.activeGeneration &&
      (status == OrganizationActivityStatus.ready ||
          status == OrganizationActivityStatus.loading);
  List<OrganizationEvent> get events {
    if (!eventsVisible) return const [];
    final extra = _noticeEvent;
    if (extra == null ||
        extra.id != focusedEvent ||
        _eventsPage.events.any((event) => event.id == extra.id)) {
      return _eventsPage.events;
    }
    return [..._eventsPage.events, extra];
  }

  // A notice for a past schedule opens it from the row the host resolved; it
  // is shown only while it is the focused event and not in the main list.
  OrganizationEvent? _noticeEvent;
  String? organizationTimeZone;
  int? organizationTimeZoneOffsetMinutes;
  String? focusedPoll, focusedEvent;
  int focusRevision = 0;
  String? readError;
  int get epoch => _epoch;

  ActivityReadStamp? get stamp {
    final scope = _scope;
    final reference = scope?.reference;
    if (!_available ||
        scope == null ||
        !scope.registered ||
        reference == null) {
      return null;
    }
    return (
      epoch: _epoch,
      account: session.activeGeneration,
      connection: protocol.connection.value,
      scope: scope,
      reference: reference,
    );
  }

  void _cancelQueued() {
    _queued?.complete(null);
    _queued = null;
    lastRead = null;
  }

  void _onCapabilities() {
    if (!session.hostCapabilities.contains(activityScopeMethod) ||
        status == OrganizationActivityStatus.upgrade) {
      _restart();
    } else {
      _eventsPage = const OrganizationEventPage();
      if (eventsVisible) {
        unawaited(refresh());
      } else {
        focusedEvent = null;
      }
    }
    notifyListeners();
  }

  void _onConnection() {
    final previous = _connection;
    _connection = protocol.readConnection.value;
    if (_connection == null) {
      _restartedForConnection = null;
    } else if (_scope != null &&
        _scope?.reference != null &&
        _connection != _restartedForConnection &&
        (previous != null || status == OrganizationActivityStatus.ready)) {
      _restartedForConnection = _connection;
      _restart(preserveProjection: true);
    }
  }

  void _onSessionClosed() {
    _retireRead('bridge.disconnected');
    if (_active) notifyListeners();
  }

  // A schedule feature change made by this reader's own read is not a
  // protocol transition, so it must not restart or retire this reader.
  bool _featureChanging = false;

  void _observeEventsFeature(bool available) {
    _featureChanging = true;
    try {
      protocol.observeEventsFeature(available);
    } finally {
      _featureChanging = false;
    }
  }

  void _onProtocol() {
    if (_featureChanging) return;
    if (_canRead &&
        protocol.visible &&
        _scope == null &&
        _flight == null &&
        retryAfterSeconds == null) {
      _restart();
      return;
    }
    final code =
        protocol.block.value ??
        (protocol.accountAbsent ? 'activities.unauthenticated' : null);
    if (code == null || status != OrganizationActivityStatus.ready) {
      return;
    }
    _retireRead(code);
    scheduleMicrotask(() {
      if (_active && readError == code) notifyListeners();
    });
  }

  void focusEvent(String id) {
    if (!eventsVisible || status != OrganizationActivityStatus.ready) return;
    focusedPoll = null;
    focusedEvent = id;
    focusRevision++;
    unawaited(refresh(afterChange: true));
  }

  void open(ActivityOpening opening) {
    if (!_canRead || !opening.current) return;
    if (_scope?.registered != true) {
      if (_flight == null) _restart(opening: opening);
      return;
    }
    if (!opening.take(session, target)) return;
    _applyOpening(opening);
    opening.cancel();
    if (focusedEvent != null) unawaited(refresh(afterChange: true));
  }

  void _applyOpening(ActivityOpening opening) {
    focusedPoll = opening.poll;
    focusedEvent = protocol.eventsForwarded ? opening.event : null;
    _noticeEvent = readActivityNoticeRow(focusedEvent, opening.eventRow);
    focusRevision++;
  }

  Future<Map<String, Object?>> request(
    String method, [
    Map<String, Object?> fields = const {},
  ]) {
    final scope = _scope;
    if (!_canRead || scope == null || !protocol.visible) {
      throw const BridgeClientException('activities.staleScope');
    }
    if ((activityEventWrites.contains(method) ||
            fields['kind'] == 'event' ||
            fields.containsKey('eventHistory') ||
            fields.containsKey('eventGoingPage')) &&
        !eventsVisible) {
      throw const BridgeClientException('activities.upgradeRequired');
    }
    if (activityScopedReads.contains(method) && retryAfterSeconds != null) {
      throw BridgeRemoteException(
        _budgetError,
        retryable: true,
        activityDetails: {'retryAfterSeconds': retryAfterSeconds},
      );
    }
    return scope
        .request(method, fields)
        .then(
          (value) {
            if (identical(_scope, scope) &&
                retryAfterSeconds == null &&
                !_pendingRefresh &&
                _flight == null &&
                readError == _budgetError) {
              readError = null;
              automaticRetry = false;
              notifyListeners();
            }
            return value;
          },
          onError: (Object error, StackTrace stack) {
            // The host found the schedule routes unmapped: the relay turned
            // schedules off. Only the schedule state goes; polls stay.
            if (activityError(error) == 'activities.eventsUnavailable' &&
                identical(_scope, scope)) {
              _observeEventsFeature(false);
              notifyListeners();
            }
            if (activityError(error) == _budgetError &&
                identical(_scope, scope)) {
              _waitForBudget(
                _retrySeconds(error),
                retryMain:
                    !fields.containsKey('pollHistory') &&
                    !fields.containsKey('eventHistory') &&
                    !fields.containsKey('eventGoingPage'),
              );
              notifyListeners();
            }
            Error.throwWithStackTrace(error, stack);
          },
        );
  }

  void acceptWrite(Map value) {
    final body = value.cast<String, Object?>();
    // The refresh after a write is a main read: its features count too.
    _observeEventsFeature(hasActivityEventsFeature(body));
    _accept(body);
    _writeRevision++;
    _readAt = _now();
    notifyListeners();
  }

  void acceptWriteReadLimit(Object? seconds) {
    _writeRevision++;
    _waitForBudget(seconds);
    notifyListeners();
  }

  Future<PollPage> history(Map<String, Object?> cursor) async {
    final data = await request(activityReadMethod, {'pollHistory': cursor});
    return _projection.pollPage(data);
  }

  Future<OrganizationEventPage> eventHistory([
    Map<String, Object?>? cursor,
  ]) async {
    final before = stamp;
    try {
      return await _readEvents('eventHistory', {
        if (cursor?['startsAt'] case final String time) 'startsAt': time,
        if (cursor?['eventId'] case final String id) 'eventId': id,
      });
    } on Object catch (error) {
      final code = activityError(error);
      if (before != null &&
          before == stamp &&
          code != _budgetError &&
          !retryableActivityHistoryError(
            error,
            sessionClosed: session.isClosed,
          )) {
        _retireRead(code);
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<OrganizationEvent?> eventGoingPage(String id, String after) async {
    final page = await _readEvents('eventGoingPage', {
      'eventId': id,
      'afterAccountId': after,
    });
    return page.events.where((event) => event.id == id).firstOrNull;
  }

  Future<OrganizationEventPage> _readEvents(
    String key,
    Map<String, Object?> fields,
  ) async {
    final before = stamp;
    final data = await request(activityReadMethod, {key: fields});
    if (!eventsVisible || before == null || before != stamp) {
      throw const BridgeClientException('activities.staleScope');
    }
    return _projection.eventPage(data);
  }

  DateTime? _budgetUntil;
  void setActive(bool active, {ActivityOpening? opening}) {
    if (_active == active) return;
    _active = active;
    if (!active) {
      // History budgets retain only their cursor retry.
      _pendingRefresh |= retryAfterSeconds == null && _retry?.isActive == true;
      _retry?.cancel();
      _menuTimer?.cancel();
      menuWaiting = false;
      if (ActivityScopeHandoff.of(session).menuRelayed) _restart();
      return;
    }
    if (_menuOwnsScope.value) {
      _watchMenu();
      return;
    }
    if (opening?.current == true && _scope?.registered == true) {
      open(opening!);
    }
    if (retryAfterSeconds != null) {
      final left = (_budgetUntil ?? _now()).difference(_now()).inMilliseconds;
      if (left > 0) {
        _armBudgetTimer((left / 1000).ceil());
        return;
      }
      retryAfterSeconds = null;
    }
    if (_budgetRetry != null || _pendingRefresh) {
      _resumeBudgetRetry();
      return;
    }
    final readAt = _readAt;
    if (_scope?.registered == true &&
        readAt != null &&
        _now().difference(readAt) < cacheLifetime) {
      return;
    }
    unawaited(refresh(opening: opening));
  }

  void _watchMenu() {
    _menuTimer?.cancel();
    if (!_active || complete != null) return;
    _menuTimer = Timer(menuWait, () {
      menuWaiting = true;
      notifyListeners();
    });
  }

  void _onMenuChanged() {
    if (_menuOwnsScope.value) {
      _releaseScope();
      _watchMenu();
    } else {
      _menuTimer?.cancel();
      menuWaiting = false;
      if (_active) unawaited(refresh());
    }
    scheduleMicrotask(() {
      if (_active && !_disposed) notifyListeners();
    });
  }

  void _releaseScope() {
    _epoch++;
    _navigationOpening?.cancel();
    _navigationOpening = null;
    _scope?.close();
    _scope = null;
    _flight?.complete(null);
    _flight = null;
    _cancelQueued();
    _invalidated = false;
    _pendingRefresh = false;
    _budgetRetry = retryAfterSeconds == null
        ? null
        : () => unawaited(refresh());
  }

  void _restart({ActivityOpening? opening, bool preserveProjection = false}) {
    _releaseScope();
    _navigationOpening = opening;
    _readAt = null;
    _pendingRefresh = false;
    if (!preserveProjection) {
      _retry?.cancel();
      _budgetRetry = null;
      retryAfterSeconds = null;
      automaticRetry = false;
      _clear();
      _noticeEvent = null;
      readError = null;
      status = OrganizationActivityStatus.loading;
    }
    if (session.isClosed) {
      _setReadFailure('bridge.disconnected');
      return;
    }
    if (_menuOwnsScope.value) _watchMenu();
    if (_active) {
      scheduleMicrotask(() {
        if (_active && !_disposed) notifyListeners();
      });
      unawaited(refresh(opening: opening));
    }
  }

  void _clear() {
    complete = null;
    polls = const PollPage();
    _eventsPage = const OrganizationEventPage();
    organizationTimeZone = null;
    organizationTimeZoneOffsetMinutes = null;
    canCreatePoll = canCreateEvent = false;
    announcementDays = const [];
  }

  void _setReadFailure(String code) {
    _clear();
    _readAt = null;
    _noticeEvent = null;
    readError = code;
    status = switch (code) {
      'activities.upgradeRequired' => OrganizationActivityStatus.upgrade,
      'activities.unauthenticated' ||
      'ACTIVITIES_UNAUTHENTICATED' ||
      'account.reauthorization_required' => OrganizationActivityStatus.signIn,
      'activities.scopeRequired' ||
      'ACTIVITIES_SCOPE_REQUIRED' ||
      'ACTIVITY_MEMBERSHIP_REQUIRED' ||
      'ACTIVITY_FORBIDDEN' => OrganizationActivityStatus.notAllowed,
      _ when isActivityScopeUnsupported(code) =>
        OrganizationActivityStatus.notOffered,
      _ => OrganizationActivityStatus.unavailable,
    };
    _observeEventsFeature(false);
  }

  void _retireRead(String code) {
    _releaseScope();
    _retry?.cancel();
    _budgetRetry = null;
    retryAfterSeconds = null;
    automaticRetry = false;
    _setReadFailure(code);
  }

  static Object? _retrySeconds(Object error) => error is BridgeRemoteException
      ? error.activityDetails['retryAfterSeconds']
      : null;

  // The page owns its cursor and checks that it is still open before retrying.
  void retryPageAfterBudget(ActivityReadStamp? opened, VoidCallback retry) {
    if (opened == null || opened != stamp || retryAfterSeconds == null) return;
    _budgetRetry = () {
      if (_canRead && opened == stamp) retry();
    };
  }

  void _resumeBudgetRetry() {
    if (!_canRead || retryAfterSeconds != null) return;
    final retry = _budgetRetry;
    _budgetRetry = null;
    retry?.call();
    if (_pendingRefresh) unawaited(refresh());
  }

  void _waitForBudget(Object? seconds, {bool retryMain = true}) {
    final wait = seconds is int && seconds > 0 && seconds <= 60 ? seconds : 60;
    _retry?.cancel();
    _budgetRetry = retryMain ? () => unawaited(refresh()) : () {};
    if (retryMain) _pendingRefresh = true;
    retryAfterSeconds = wait;
    readError = _budgetError;
    automaticRetry = true;
    if (complete == null) status = OrganizationActivityStatus.unavailable;
    _budgetUntil = _now().add(Duration(seconds: wait));
    if (_active) _armBudgetTimer(wait);
  }

  void _armBudgetTimer(int wait) {
    _retry?.cancel();
    retryAfterSeconds = wait;
    _retry = Timer.periodic(const Duration(seconds: 1), (timer) {
      final remaining = wait - timer.tick;
      if (remaining > 0) {
        retryAfterSeconds = remaining;
        if (_active) notifyListeners();
        return;
      }
      timer.cancel();
      retryAfterSeconds = null;
      if (_canRead) {
        _resumeBudgetRetry();
        notifyListeners();
      }
    });
  }

  void _onEvent(BridgeEnvelope event) {
    if (_disposed || session.isClosed) return;
    if (event.name == activityConnectionEvent) {
      if (_scope == null && !_active) return;
      final generation = event.payload['connectionGeneration'];
      if (generation == null ||
          generation != _restartedForConnection &&
              generation != lastRead?.connection) {
        _restartedForConnection = protocol.connection.value;
        _restart(preserveProjection: true);
      }
      return;
    }
    if (event.name == 'account.changed' ||
        event.name == 'bootstrap.invalidated') {
      focusedPoll = focusedEvent = null;
      focusRevision++;
      _restart();
      return;
    }
    if (protocol.block.value != null) {
      return;
    }
    final scope = _scope;
    if (event.name == activityInvalidatedEvent &&
        scope?.registered == true &&
        event.sessionGeneration == scope!.generation &&
        event.payload['schemaVersion'] == 1 &&
        event.payload['scopeRef'] == scope.reference &&
        !_invalidated) {
      if (!_active || retryAfterSeconds != null) {
        _pendingRefresh = true;
        return;
      }
      _invalidated = true;
      final epoch = _epoch;
      scheduleMicrotask(() {
        if (_epoch != epoch || !_available) return;
        _invalidated = false;
        if (!_active) {
          _pendingRefresh = true;
          return;
        }
        if (_flight != null) {
          _pendingRefresh = true;
        } else {
          unawaited(refresh());
        }
      });
    }
  }

  Future<ActivityReadStamp?> refresh({
    ActivityOpening? opening,
    bool afterChange = false,
  }) {
    if (!_available || (!protocol.visible && opening?.current != true)) {
      return Future.value(null);
    }
    if (retryAfterSeconds != null) {
      if (afterChange) _pendingRefresh = true;
      return Future.value(null);
    }
    // A visible write may finish after its page is hidden. Its verification
    // remains allowed; automatic/background refreshes wait for visibility.
    if (!_active && !(afterChange && _scope?.registered == true)) {
      _pendingRefresh = true;
      return Future.value(null);
    }
    if (_flight case final flight?) {
      return afterChange
          ? (_queued ??= Completer<ActivityReadStamp?>()).future
          : flight.future;
    }
    final flight = _flight = Completer<ActivityReadStamp?>();
    _pendingRefresh = false;
    unawaited(_refresh(flight, opening));
    scheduleMicrotask(() {
      if (!_disposed && identical(_flight, flight)) notifyListeners();
    });
    return flight.future;
  }

  Future<void> _refresh(
    Completer<ActivityReadStamp?> flight,
    ActivityOpening? opening,
  ) async {
    _retry?.cancel();
    final epoch = _epoch;
    final revision = _writeRevision;
    bool current() =>
        _available && _epoch == epoch && _writeRevision == revision;
    ActivityReadStamp? result;
    try {
      for (var attempt = 0; attempt < 2 && current(); attempt++) {
        try {
          if (_scope case final scope?
              when scope.reference != null && !scope.registered) {
            scope.close();
            _scope = null;
          }
          final scope = _scope ??= OrganizationActivityScope(session, target);
          if (scope.reference == null) {
            final intent = attempt == 0 ? opening : null;
            await scope.open(opening: intent);
            if (intent != null && scope.openedExplicitly && current()) {
              _applyOpening(intent);
            }
          }
          if (!current()) return;
          final body = await scope.request(activityReadMethod, {
            // The host only checks the focus; it is never sent to the relay.
            if (protocol.eventsForwarded && focusedEvent != null)
              'eventId': focusedEvent,
          });
          if (!current() || !identical(_scope, scope)) return;
          _observeEventsFeature(hasActivityEventsFeature(body));
          _accept(body);
          status = OrganizationActivityStatus.ready;
          if (retryAfterSeconds == null) {
            readError = null;
            automaticRetry = false;
          }
          // Recovery can refresh under a replacement scope. That response
          // cannot verify a write against the previous scope.
          final hasTarget = _projection.targetRow(body) != null;
          _readAt = hasTarget || complete == true ? _now() : null;
          result = lastRead = attempt == 0 && hasTarget ? stamp : null;
          break;
        } on Object catch (error) {
          if (!current()) return;
          final code = activityError(error);
          if (code == 'bridge.stale_generation' ||
              code == 'activities.staleScope') {
            _scope?.close();
            _scope = null;
            if (attempt == 0 && _active) continue;
          }
          rethrow;
        }
      }
    } on Object catch (error) {
      if (!current()) return;
      lastRead = null;
      final code = activityError(error);
      if (code == _budgetError) {
        _waitForBudget(_retrySeconds(error));
      } else {
        _pendingRefresh = false;
        _setReadFailure(code);
        automaticRetry =
            status == OrganizationActivityStatus.unavailable &&
            !const {
              'activities.staleScope',
              'activities.unavailable',
              'ACTIVITIES_UNAVAILABLE',
              'bridge.stale_generation',
            }.contains(code);
        if (automaticRetry && _active) {
          _retry = Timer(
            const Duration(seconds: 30),
            () => unawaited(refresh()),
          );
        }
      }
    } finally {
      opening?.cancel();
      if (identical(_flight, flight)) {
        _flight = null;
        flight.complete(result);
        final queued = _queued;
        _queued = null;
        if (queued != null) queued.complete(refresh(afterChange: true));
        if (_pendingRefresh && _canRead && retryAfterSeconds == null) {
          unawaited(refresh());
        }
        notifyListeners();
      }
    }
  }

  void _accept(Map<String, Object?> body) {
    final (_, full) = readActivityResponseHeader(body);
    _clear();
    complete = full;
    polls = _projection.pollPage(body);
    final row = _projection.targetRow(body);
    if (row == null) return;
    final rights = row['viewerCapabilities'];
    canCreatePoll = rights is Map && rights['canCreatePoll'] == true;
    canCreateEvent = rights is Map && rights['canCreateEvent'] == true;
    announcementDays = parseAnnouncementDays(row['announcementDays']);
    if (eventsVisible) {
      _eventsPage = _projection.eventPage(body);
      // Communities and the official main fleet both carry their zone when
      // they have one; the compose window then uses it (ORGANIZATION).
      organizationTimeZone = row['timeZone'] as String?;
      organizationTimeZoneOffsetMinutes = row['timeZoneOffsetMinutes'] as int?;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _active = false;
    _retry?.cancel();
    _menuTimer?.cancel();
    _releaseScope();
    _menuOwnsScope.removeListener(_onMenuChanged);
    protocol.removeListener(_onProtocol);
    protocol.readConnection.removeListener(_onConnection);
    session.hostCapabilityChanges.removeListener(_onCapabilities);
    session.closedChanged.removeListener(_onSessionClosed);
    _generation();
    unawaited(_events.cancel());
    super.dispose();
  }
}
