import 'dart:async';
import 'dart:math';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'organization_activity_strings.dart';
import 'organization_activity_reader.dart';
import 'organization_event.dart';
import 'organization_poll.dart';

const _unknown = 'ACTIVITY_WRITE_RESULT_UNKNOWN';
const _conflicts = {
  'ACTIVITY_OPERATION_CONFLICT',
  'ACTIVITY_EVENT_REVISION_CONFLICT',
  'ACTIVITY_SIGNUP_REVISION_CONFLICT',
  'ACTIVITY_POLL_CLOSED',
  'ACTIVITY_POLL_REVISION_CONFLICT',
  'ACTIVITY_BALLOT_REVISION_CONFLICT',
};

const _activityErrorKeys = <String, String>{
  'ACTIVITY_EVENT_LIMIT': 'activity.compose.eventLimit',
  'ACTIVITY_EVENT_NOT_FOUND': 'activity.event.notFound',
  'ACTIVITY_EVENT_CLOSED': 'activity.error.changed',
  'ACTIVITY_SIGNUP_CLOSED': 'activity.event.signupClosed',
  'ACTIVITY_EVENT_FULL': 'activity.error.full',
  'ACTIVITY_EVENT_CAPACITY_BELOW_SIGNUPS': 'activity.error.capacity',
  'ACTIVITY_POLL_ALREADY_CONVERTED': 'activity.error.converted',
  'ACTIVITY_POLL_NOT_CONVERTIBLE': 'activity.error.slot',
  'ACTIVITY_POLL_SLOT_NOT_CONVERTIBLE': 'activity.error.slot',
  'ACTIVITY_OPEN_POLL_LIMIT': 'activity.error.pollLimit',
  'ACTIVITY_CREATE_RATE_LIMITED': 'activity.compose.cooldown',
  'activities.readBudgetExceeded': 'activity.error.readLimit',
  'activities.upgradeRequired': 'activity.error.upgrade',
  'activities.unauthenticated': 'activity.error.signIn',
  'ACTIVITIES_UNAUTHENTICATED': 'activity.error.signIn',
  'ACTIVITY_WRITE_RESULT_UNKNOWN': 'activity.error.uncertain',
  'ACTIVITY_POLL_NOT_FOUND': 'activity.error.pollMissing',
  'ACTIVITIES_INVALID_REQUEST': 'activity.error.invalid',
  'ACTIVITIES_SCOPE_REQUIRED': 'activity.error.forbidden',
  'ACTIVITY_MEMBERSHIP_REQUIRED': 'activity.error.forbidden',
  'ACTIVITY_FORBIDDEN': 'activity.error.forbidden',
};

String pollErrorText(String code, [Locale? locale]) => activityString(
  locale,
  _activityErrorKeys[code] ?? 'activity.common.unavailable',
);

typedef _Intent = ({
  String method,
  Map<String, Object?> command,
  String? operationId,
  int accountGeneration,
});

final class PollActions extends ChangeNotifier {
  PollActions(this.reader) : _account = reader.session.activeGeneration {
    reader.addListener(_changed);
  }

  final OrganizationActivityReader reader;
  int _account;
  bool busy = false, checked = false, _disposed = false;
  ActivityReadStamp? _uncertainStamp, _writeStamp, _verified;
  Object? _inFlight;
  bool _readingBack = false;
  String? error;
  Timer? _createCooldown;
  final _reminders = <String, PollReminder>{};
  _Intent? _uncertain, _sentEvent;
  Set<String>? pendingChoices;
  String? pendingPoll, pendingEvent;
  EventResponse? pendingResponse;
  String? savedEventId;

  PollReminder reminderFor(String id) =>
      _reminders.putIfAbsent(id, () => PollReminder(reader, id, event: true));

  bool get uncertain => error == _unknown;
  bool get createRateLimited => _createCooldown?.isActive == true;
  bool get canRetry =>
      checked &&
      _verified != null &&
      _verified == reader.stamp &&
      reader.status == OrganizationActivityStatus.ready &&
      _uncertain?.operationId != null &&
      (!activityEventWrites.contains(_uncertain?.method) ||
          reader.eventsVisible) &&
      !busy &&
      !_readingBack;
  bool ownsUncertainWrite(Map<String, Object?>? command) =>
      uncertain && identical(_uncertain?.command, command);

  bool isPending(String id) => pendingPoll == id && (busy || uncertain);

  void _changed() {
    final account = reader.session.activeGeneration;
    if (_account != account ||
        reader.status == OrganizationActivityStatus.signIn) {
      _account = account;
      _createCooldown?.cancel();
      _uncertain = _sentEvent = null;
      pendingChoices = null;
      pendingPoll = pendingEvent = null;
      pendingResponse = null;
      error = null;
      checked = false;
    }
    final stamp = reader.stamp;
    if (_writeStamp != null && _writeStamp != stamp) {
      if (_sentEvent case final intent?
          when reader.session.activeGeneration == intent.accountGeneration &&
              reader.status != OrganizationActivityStatus.signIn) {
        _uncertainStamp = _writeStamp;
        _uncertain = intent;
        error = _unknown;
      }
      _sentEvent = null;
      _writeStamp = null;
      _inFlight = null;
      busy = false;
      if (_uncertain == null) {
        pendingChoices = null;
        pendingPoll = pendingEvent = null;
        pendingResponse = null;
      }
    }
    if (_verified != stamp ||
        reader.status != OrganizationActivityStatus.ready ||
        activityEventWrites.contains(_uncertain?.method) &&
            !reader.eventsVisible) {
      checked = false;
    }
    if (error == 'ACTIVITY_OPEN_POLL_LIMIT' &&
        reader.status == OrganizationActivityStatus.ready &&
        reader.polls.active.length < 10) {
      error = null;
    }
    final read = reader.lastRead;
    final intent = _uncertain;
    if (intent != null &&
        read != null &&
        read == stamp &&
        !identical(read, _uncertainStamp) &&
        _uncertainStamp?.connection != read.connection &&
        !_readingBack) {
      _verify(intent, read);
    }
    if (!_disposed) notifyListeners();
  }

  bool _confirmed(_Intent intent) {
    if (activityEventWrites.contains(intent.method)) {
      final id = intent.command['eventId'];
      final event = reader.events.where((row) => row.id == id).firstOrNull;
      return switch (intent.method) {
        activityEventSignup =>
          event != null &&
              (event.signupRevision ?? 0) >
                  (intent.command['expectedSignupRevision'] as int? ?? 0) &&
              event.response?.wire == intent.command['response'],
        activityEventCancel => event?.cancelled == true,
        activityEventCreate =>
          intent.command['fromPollId'] != null &&
              reader.events.any(
                (row) => row.fromPollId == intent.command['fromPollId'],
              ),
        _ => false,
      };
    }
    final pollId = intent.command['pollId'];
    final poll = reader.polls.polls
        .where((row) => row.id == pollId)
        .firstOrNull;
    if (intent.method == activityPollEnd) return poll?.status == 'ENDED';
    if (intent.method == activityPollBallot && poll != null && poll.hasVoted) {
      final choices = (intent.command['optionIds'] as List).toSet();
      final old = intent.command['expectedBallotRevision'] as int?;
      return poll.ballotRevision != null &&
          poll.ballotRevision! > (old ?? 0) &&
          setEquals<Object?>(choices, poll.selected);
    }
    return false;
  }

  void _settled() {
    _uncertain = null;
    _uncertainStamp = _verified = null;
    checked = false;
    pendingChoices = null;
    pendingPoll = pendingEvent = null;
    pendingResponse = null;
    error = null;
  }

  void _verify(_Intent intent, ActivityReadStamp read) {
    if (!identical(intent, _uncertain) ||
        read != reader.stamp ||
        read.account != intent.accountGeneration ||
        activityEventWrites.contains(intent.method) && !reader.eventsVisible ||
        reader.status != OrganizationActivityStatus.ready) {
      return;
    }
    if (_confirmed(intent)) {
      _settled();
    } else {
      _verified = read;
      checked = true;
    }
  }

  Future<void> refresh() async {
    if (busy || _readingBack) return;
    final intent = _uncertain;
    final started = reader.stamp;
    _readingBack = true;
    checked = false;
    notifyListeners();
    try {
      // A read already in flight may predate this write. Verification needs
      // the queued read's own reply, while ordinary refreshes still coalesce.
      final read = await reader.refresh(afterChange: intent != null);
      if (!_disposed && intent != null && read != null && read == started) {
        _verify(intent, read);
      }
    } finally {
      _readingBack = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<bool> retry() async {
    final intent = _uncertain;
    if (!canRetry || intent == null) return false;
    return _send(intent);
  }

  Future<bool> submit(String method, Map<String, Object?> command) async {
    if (busy ||
        uncertain ||
        ((method == activityPollCreate || method == activityEventCreate) &&
            createRateLimited)) {
      return false;
    }
    return _send((
      method: method,
      command: command,
      operationId: activityEventWrites.contains(method)
          ? _eventOperationId()
          : null,
      accountGeneration: reader.session.activeGeneration,
    ));
  }

  Future<bool> _send(_Intent intent) async {
    if (_disposed ||
        reader.status != OrganizationActivityStatus.ready ||
        reader.session.activeGeneration != intent.accountGeneration) {
      return false;
    }
    final stamp = reader.stamp;
    if (stamp == null) return false;
    final flight = _inFlight = Object();
    _writeStamp = stamp;
    _sentEvent = activityEventWrites.contains(intent.method) ? intent : null;
    bool current() =>
        !_disposed &&
        identical(flight, _inFlight) &&
        reader.stamp == stamp &&
        reader.session.activeGeneration == intent.accountGeneration;
    busy = true;
    checked = false;
    error = null;
    pendingPoll = intent.command['pollId'] as String?;
    pendingEvent = intent.command['eventId'] as String?;
    savedEventId = null;
    pendingResponse = EventResponse.values
        .where((value) => value.wire == intent.command['response'])
        .firstOrNull;
    pendingChoices = (intent.command['optionIds'] as List?)
        ?.cast<String>()
        .toSet();
    notifyListeners();
    try {
      final response = await reader.request(intent.method, {
        'command': intent.command,
        if (intent.operationId != null) 'operationId': intent.operationId,
      });
      if (!current()) return false;
      _sentEvent = null;
      if (activityEventWrites.contains(intent.method) &&
          (response['eventId'] is! String ||
              response['eventRevision'] is! int ||
              response['status'] is! String ||
              response['operationId'] != intent.operationId)) {
        throw const BridgeClientException(_unknown);
      }
      savedEventId = response['eventId'] as String?;
      _settled();
      if (response['activities'] case final Map data) {
        reader.acceptWrite(data);
      } else if (response['refreshError'] == 'activities.readBudgetExceeded') {
        reader.acceptWriteReadLimit(response['retryAfterSeconds']);
      } else {
        await reader.refresh(afterChange: true);
      }
      return true;
    } on Object catch (failure) {
      final code = activityError(failure);
      final payload = failure is BridgeRemoteException
          ? failure.activityDetails
          : const <String, Object?>{};
      if (!current()) return false;
      _sentEvent = null;
      if (code == _unknown ||
          code == 'bridge.timeout' ||
          code == 'bridge.disconnected' ||
          code == 'activities.staleScope') {
        _uncertainStamp = stamp;
        _uncertain = (
          method: intent.method,
          command: intent.command,
          operationId: intent.operationId ?? payload['operationId'] as String?,
          accountGeneration: intent.accountGeneration,
        );
        error = _unknown;
      } else {
        _settled();
        if (_conflicts.contains(code)) {
          await reader.refresh(afterChange: true);
          if (current()) error = 'conflict';
        } else {
          if (const {
            'ACTIVITY_EVENT_FULL',
            'ACTIVITY_SIGNUP_CLOSED',
            'ACTIVITY_EVENT_CLOSED',
            'ACTIVITY_POLL_ALREADY_CONVERTED',
          }.contains(code)) {
            await reader.refresh(afterChange: true);
          }
          if (!current()) return false;
          error = code;
          if (code == 'ACTIVITY_CREATE_RATE_LIMITED') {
            final seconds = payload['retryAfterSeconds'];
            _createCooldown?.cancel();
            _createCooldown = Timer(
              Duration(seconds: seconds is int && seconds > 0 ? seconds : 30),
              () {
                if (error == code) error = null;
                if (!_disposed) notifyListeners();
              },
            );
          }
        }
      }
      return false;
    } finally {
      if (!_disposed && identical(flight, _inFlight)) {
        if (_writeStamp != reader.stamp) {
          // The stale receipt can settle before the reader publishes its restart.
          _changed();
        } else {
          _inFlight = null;
          _writeStamp = null;
          _sentEvent = null;
          busy = false;
          notifyListeners();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _createCooldown?.cancel();
    reader.removeListener(_changed);
    for (final reminder in _reminders.values) {
      reminder.dispose();
    }
    super.dispose();
  }
}

String _eventOperationId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

final class PollReminder extends ChangeNotifier {
  PollReminder(this.reader, this.pollId, {this.event = false});

  final OrganizationActivityReader reader;
  final String pollId;
  final bool event;
  DateTime? remindedAt;
  bool globalEnabled = true;
  bool enabled = true, available = true, busy = false, _disposed = false;
  String? _errorCode;

  String? errorText([Locale? locale]) =>
      _errorCode == null ? null : pollErrorText(_errorCode!, locale);

  ({bool enabled, String id, int account})? _pending;
  ActivityReadStamp? _readBack;

  bool get uncertain => _pending?.account == reader.session.activeGeneration;
  bool get canRetry =>
      uncertain &&
      reader.eventsVisible &&
      reader.status == OrganizationActivityStatus.ready &&
      !busy &&
      _readBack != null &&
      _readBack == reader.stamp &&
      available &&
      globalEnabled;

  Future<void> read() => _request(activityReminderRead);

  Future<void> setEnabled(bool value) async {
    if (busy || _disposed || uncertain) return;
    if (!event) {
      await _request(activityReminderSet, value);
      return;
    }
    if (reader.stamp == null || !reader.eventsVisible) return;
    _pending = (
      enabled: value,
      id: _eventOperationId(),
      account: reader.session.activeGeneration,
    );
    await _request(activityReminderSet, value, _pending?.id);
  }

  Future<void> retry() async {
    if (!canRetry) return;
    final pending = _pending!;
    await _request(activityReminderSet, pending.enabled, pending.id);
  }

  Future<void> _request(String method, [bool? value, String? operation]) async {
    if (busy || _disposed) return;
    final stamp = reader.stamp;
    busy = true;
    _readBack = null;
    _errorCode = null;
    notifyListeners();
    try {
      final body = await reader.request(method, {
        if (event) ...{
          'kind': 'event',
          'eventId': pollId,
          'operationId': ?operation,
        } else ...{
          'pollId': pollId,
          if (reader.eventsVisible) 'kind': 'poll',
        },
        'enabled': ?value,
      });
      if (_disposed || reader.stamp != stamp) return;
      if (operation != null && body['enabled'] is! bool) {
        throw const BridgeClientException(_unknown);
      }
      enabled = event ? body['enabled'] != false : body['enabled'] == true;
      available = event
          ? body['available'] != false
          : body['available'] == true;
      globalEnabled = body['globalEnabled'] != false;
      remindedAt = DateTime.tryParse(body['remindedAt'] as String? ?? '');
      if (!uncertain || operation != null) {
        _pending = null;
      } else if (available && body['enabled'] is bool) {
        if (body['enabled'] == _pending!.enabled) {
          _pending = null;
        } else {
          _readBack = stamp;
        }
      }
    } on Object catch (failure) {
      if (_disposed || reader.stamp != stamp) return;
      final code = activityError(failure);
      _errorCode = code;
      if (operation != null &&
          !const {
            _unknown,
            'bridge.timeout',
            'bridge.disconnected',
            'activities.staleScope',
          }.contains(code)) {
        _pending = null;
      }
    } finally {
      if (!_disposed) {
        busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

String pollResult(OrganizationPoll poll, [Locale? locale]) =>
    switch (poll.leaders.toList()) {
      [] => activityString(locale, 'activity.poll.noVotes'),
      [final winner] => activityString(locale, 'activity.poll.result', {
        'label': winner.label,
        'count': winner.count,
      }),
      _ => activityString(locale, 'activity.poll.tied'),
    };
