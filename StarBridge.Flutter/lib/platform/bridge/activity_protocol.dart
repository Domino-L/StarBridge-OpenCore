import 'dart:async';

import 'package:flutter/foundation.dart';

import 'activity_scope_handoff.dart';
import 'bridge_client_session.dart';

const activityConnectionEvent = 'organizationActivities.connectionChanged';
const activityPermissionRead = 'communities.readActivityPermissions';
const activityPermissionSave = 'communities.saveActivityPermissions';

/// The Host routes main fleet grants to the HK resource server (older Hosts
/// send the permission methods to the relay, which has no main fleet grants).
const activityFleetPermissionsCapability = 'officialFleet.activityPermissions';
const activityResolveNotice = 'notificationInbox.resolveActivity';
const activityReminderRead = 'organizationActivities.readReminder';
const activityReminderSet = 'organizationActivities.setReminder';
const activityEventsCapability = 'organizationActivities.events';
const activityEventCreate = 'organizationActivities.createEvent';
const activityEventSignup = 'organizationActivities.signupEvent';
const activityEventUpdate = 'organizationActivities.updateEvent';
const activityEventCancel = 'organizationActivities.cancelEvent';
const activityEventDelete = 'organizationActivities.deleteEvent';
const activityEventWrites = {
  activityEventCreate,
  activityEventSignup,
  activityEventUpdate,
  activityEventCancel,
  activityEventDelete,
};
const activityPollCreate = 'organizationActivities.createPoll';
const activityPollBallot = 'organizationActivities.submitBallot';
const activityPollEnd = 'organizationActivities.endPoll';
const activityPollDelete = 'organizationActivities.deletePoll';
const activityScopedReads = {
  'organizationActivities.read',
  activityReminderRead,
  activityPermissionRead,
};
const activityScopedWrites = {
  ...activityEventWrites,
  activityPollCreate,
  activityPollBallot,
  activityPollEnd,
  activityPollDelete,
  activityReminderSet,
  activityPermissionSave,
};

bool activityResponseMethod(String name) =>
    name == 'organizationActivities.setScope' ||
    name == activityResolveNotice ||
    activityScopedReads.contains(name) ||
    activityScopedWrites.contains(name);

typedef ActivityOrganization = ({String type, String id});
typedef ActivityNavigationStamp = ({
  int account,
  int? connection,
  int mode,
  int owner,
  int capability,
  int scope,
});

/// Created by one UI activation and carried by that navigation to its reader.
final class ActivityOpening {
  ActivityOpening._(
    this._protocol,
    this.target,
    this.poll,
    this.event,
    this._stamp,
    this._current, [
    this.eventRow,
  ]);
  final ActivityProtocol _protocol;
  final ActivityOrganization target;
  final String? poll, event;

  /// The schedule row the host resolved for a notice (a past schedule is not
  /// in the main list). Already checked by the host; never holds account IDs.
  final Map<String, Object?>? eventRow;
  final ActivityNavigationStamp _stamp;
  final bool Function() _current;
  bool _used = false, _cancelled = false;

  bool get navigationCurrent {
    final now = _protocol.navigationStamp;
    return !_cancelled &&
        _current() &&
        _protocol._ownsScope &&
        (_protocol.visible || _protocol.canReprobe) &&
        now.account == _stamp.account &&
        (_stamp.connection == null || now.connection == _stamp.connection) &&
        now.mode == _stamp.mode &&
        now.owner == _stamp.owner &&
        now.capability == _stamp.capability;
  }

  bool get current =>
      !_used &&
      navigationCurrent &&
      _protocol.connection.value == _stamp.connection;

  void cancel() => _cancelled = true;

  bool take(BridgeClientSession session, ActivityOrganization target) {
    final valid =
        current && session == _protocol.session && target == this.target;
    _used = true;
    return valid;
  }
}

final class ActivityProtocol extends ChangeNotifier {
  ActivityProtocol._(this.session) {
    block.addListener(notifyListeners);
    session.capabilitiesChanged.listen((_) => notifyListeners());
    ActivityScopeHandoff.of(session).menuOwnsScope.addListener(() {
      windowChanged();
    });
    session.observeGenerationChanges((_, _) {
      _navigationRevision++;
      _accountAbsent = false;
      connection.value = null;
      readConnection.value = null;
      block.value = null;
      _eventsFeature = false;
      notifyListeners();
    });
  }

  static final _sessions = Expando<ActivityProtocol>();
  static ActivityProtocol of(BridgeClientSession session) =>
      _sessions[session] ??= ActivityProtocol._(session);

  final BridgeClientSession session;
  final connection = ValueNotifier<int?>(null);
  // Only bridge traffic and relay state can invalidate an established read.
  final readConnection = ValueNotifier<int?>(null);
  final block = ValueNotifier<String?>(null);
  bool _accountAbsent = false;
  // The host capability only says the host forwards schedules. The relay
  // serves them only when the latest main read listed the events feature.
  bool _eventsFeature = false;
  int _navigationRevision = 0;
  int _scopeRevision = 0;
  void scopeChanged() => _scopeRevision++;
  bool get accountAbsent => _accountAbsent;

  void windowChanged() => _navigationRevision++;

  bool get _supported =>
      !session.isClosed &&
      !_accountAbsent &&
      session.hostCapabilities.contains(activityScopeMethod);
  bool get visible => _supported && block.value == null;

  /// The Host simply does not offer the activity methods (D151). Blocked,
  /// signed-out and closed sessions are not this case (D204).
  bool get notOffered =>
      !session.isClosed &&
      !_accountAbsent &&
      !session.hostCapabilities.contains(activityScopeMethod);

  /// The host forwards schedules. Paths that only pass schedule data along
  /// (inbox notices, notice clicks, menu forwarding, the reminder setting)
  /// use this: the relay itself sends no schedule data while schedules are
  /// off, and these paths may run before any activity page has been read.
  bool get eventsForwarded =>
      visible && session.hostCapabilities.contains(activityEventsCapability);

  /// Schedules are shown: the host forwards them and the latest main read
  /// listed the events feature.
  bool get eventsVisible => eventsForwarded && _eventsFeature;

  /// Records the `features` of a successful main read, or clears them after
  /// a failed read. Only a change notifies listeners.
  void observeEventsFeature(bool available) {
    if (_eventsFeature == available) return;
    _eventsFeature = available;
    notifyListeners();
  }

  bool get canReprobe =>
      _supported &&
      const {
        'activities.unavailable',
        'ACTIVITIES_UNAVAILABLE',
      }.contains(block.value);
  void accountChanged() {
    _navigationRevision++;
    _accountAbsent = true;
    block.value = null;
    notifyListeners();
    if (session.hostCapabilities.contains(activityScopeMethod)) {
      unawaited(_readAccount());
    }
  }

  Future<void> _readAccount() async {
    try {
      await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
    } on BridgeClientException {
      // The account gate stays closed until the current account is known.
    }
  }

  bool get _ownsScope => !ActivityScopeHandoff.of(session).menuOwnsScope.value;

  ActivityNavigationStamp get navigationStamp => (
    account: session.activeGeneration,
    connection: connection.value,
    mode: session.connectionModeRevision,
    owner: _navigationRevision,
    capability: session.hostCapabilityRevision,
    scope: _scopeRevision,
  );

  ActivityOpening? opening(
    ActivityOrganization target, {
    required bool Function() current,
    String? poll,
    String? event,
    Map<String, Object?>? eventRow,
  }) => (visible || canReprobe) && _ownsScope
      ? ActivityOpening._(
          this,
          target,
          poll,
          event,
          navigationStamp,
          current,
          event != null && eventRow?['eventId'] == event ? eventRow : null,
        )
      : null;

  void observeAccount(String state) {
    final absent = !const {
      'signedIn',
      'legacySignedIn',
      'credentialTemporarilyUnavailable',
    }.contains(state);
    if (_accountAbsent == absent) return;
    _accountAbsent = absent;
    _navigationRevision++;
    notifyListeners();
  }

  bool acceptsConnection(Object? value) =>
      value is! int || connection.value == null || value >= connection.value!;

  bool acceptConnection(Object? value, {bool affectsRead = false}) {
    if (!acceptsConnection(value)) return false;
    if (value is int) {
      connection.value = value;
      if (affectsRead) readConnection.value = value;
    }
    return true;
  }

  void rememberBlock(String code) {
    if (code == 'activities.upgradeRequired' ||
        code == 'activities.unavailable' ||
        code == 'ACTIVITIES_UNAVAILABLE') {
      block.value = code;
    }
  }
}
