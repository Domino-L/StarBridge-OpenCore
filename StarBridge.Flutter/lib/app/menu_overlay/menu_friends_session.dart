import '../../shared/relay_services.dart';
import '../../features/common/sanction.dart';
import '../../features/common/last_online_days.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../presence/manual_presence.dart';
import 'menu_account_avatar.dart';
import '../../features/friends/friend_action_outcome.dart';
import '../../features/friends/friends_module.dart';
import 'menu_friend_avatar_cache.dart';
import 'menu_friends_availability.dart';
import 'menu_friends_session_rows.dart';
import '../../platform/window/menu_preview_window_port.dart';
import '../../platform/window/menu_read_feedback.dart';
import '../../platform/window/menu_profile_navigation.dart';
import '../../platform/window/menu_avatar_presentation.dart';

/// Primary-engine account-scoped directory and revalidated commands. The
/// renderer asks before removing or blocking (D118 甲); every command is
/// checked again here. No credentials, Host target refs or command authority
/// cross to the renderer.
final class MenuFriendsSession
    implements
        MenuFriendsReadLease,
        MenuAvatarPresentation,
        MenuFriendsActionLease,
        MenuChatTargets,
        MenuProfileTargets {
  MenuFriendsSession(
    this._port,
    this._send, {
    DateTime Function()? now,
    this.openSafety,
    this.presence,
    this.identity,
    this.identityChanges,
  }) : _now = now ?? DateTime.now {
    if (_port is FriendsActivityPort) {
      _activity = (_port as FriendsActivityPort).changes.listen((_) {
        if (_disposed || !_active) return;
        _activityPending = true;
        _drainActivity();
      });
    }
    _availability = MenuFriendsAvailability(
      _port,
      () => _active && !_disposed,
      () => _view['state'] == 'ready',
      () => _emit(_view),
      () => unawaited(_read(silent: true)),
      searching: () => _query != null,
      project: (snapshot) => _project(snapshot, mediaOnly: true),
    );
    presence?.addListener(_presenceChanged);
    identityChanges?.addListener(_presenceChanged);
    _subscription = _port.invalidations.listen((_) {
      if (_disposed) return;
      _identityEpoch++;
      _ownAvatar.clear();
      _busy = _requiresRefresh = false;
      _feedback = null;
      _sanction = null;
      _outcome = null;
      _section = 'friends';
      _query = null;
      _retire();
      if (_active) unawaited(_read());
    });
  }
  final FriendsPort _port;

  /// Primary-engine guide hook; fired only for a confirmed request in the
  /// same account scope, including when the returned directory needs a read.
  VoidCallback? onRequestSent;
  final VoidCallback? openSafety;
  Sanction? _sanction;
  final ManualPresenceController? presence;
  final ({String name, String handle, String? avatar})? Function()? identity;
  // Late identity updates re-project without retiring commands or re-reading.
  final Listenable? identityChanges;
  late final _ownAvatar = MenuAccountAvatar(() => _emit(_view));
  late final _peerAvatars = MenuFriendAvatarCache(_peerAvatarChanged);
  FriendsSnapshot? _lastSnapshot;
  bool _showAvatars = true;
  @override
  set showAvatars(bool value) {
    if (_disposed || value == _showAvatars) return;
    _showAvatars = value;
    _ownAvatar.enabled = value;
    _peerAvatars.clear();
    final snapshot = _lastSnapshot;
    if (snapshot != null && _active) {
      _project(snapshot, mediaOnly: true);
    } else {
      _emit(_view);
    }
  }

  void _clearPeerAvatars() {
    _lastSnapshot = null;
    _peerAvatars.clear();
  }

  void _peerAvatarChanged() {
    final snapshot = _lastSnapshot;
    if (!_disposed &&
        _active &&
        snapshot != null &&
        _view['state'] == 'ready') {
      _project(snapshot, mediaOnly: true);
    }
  }

  Object? _presenceScope;
  int _presenceSerial = 0;
  String get _presenceKey {
    if (_presenceScope != presence?.snapshot.scope) {
      _presenceScope = presence?.snapshot.scope;
      _presenceSerial++;
    }
    return 'self$_presenceSerial';
  }

  void _presenceChanged() {
    if (!_disposed && _active) _emit(_view);
  }

  final DateTime Function() _now;
  final void Function(Map<String, Object?>) _send;
  void _publish(Map<String, Object?> view) =>
      _send(_showAvatars ? view : withoutMenuAvatars(view));
  late final StreamSubscription<void> _subscription;
  StreamSubscription<void>? _activity;
  bool _activityPending = false;
  void _drainActivity() {
    if (_activityPending &&
        !_disposed &&
        _active &&
        !_reading &&
        !_busy &&
        !_requiresRefresh &&
        _query == null) {
      _activityPending = false;
      unawaited(_read(silent: true));
    }
  }

  late final MenuFriendsAvailability _availability;
  int _epoch = 0;
  int _identityEpoch = 0;
  int _serial = 0;
  Map<String, FriendRow> _targets = {};
  bool _active = false, _reading = false, _disposed = false;
  bool _silentRead = false;
  // A 10s background refresh usually changes nothing; resending the whole
  // view (inline avatars included) re-parses it and rebuilds every open menu
  // panel. Only that refresh may skip an identical view; every other emit,
  // including action results the menu awaits, is always delivered.
  bool _quietEmit = false;
  String? _lastPublished;
  int _readSerial = 0;
  MenuReadFeedback? _readFeedback;
  bool _busy = false, _requiresRefresh = false;
  String _section = 'friends';
  String? _query, _feedback;
  DateTime? _readAt;
  Map<String, Object?> _view = const {'state': 'idle'};

  /// The last command's result, shown on its own row instead of moving lists.
  MenuFriendOutcome? _outcome;

  /// The key of a row kept in place after it left this list; display and
  /// chat only, never a command target.
  String? _keptKey;
  String? _keptIdentity;

  /// Who each key shown since the last retirement belonged to, so a command
  /// confirmed on a renewed key can find the same person (never across a
  /// section, search or account change: those retire it).
  final _people = <String, ({String identity, String relation})>{};
  bool get _commands =>
      _port is FriendsCommandPort &&
      (_port as FriendsCommandPort).commandsAvailable;
  bool _allowed(FriendRow row, String action) =>
      _commands &&
      row.targetRef != null &&
      row.actions.contains(action) &&
      friendActionsFor(row.relationship).contains(action);
  @override
  MenuChatTarget? chatTarget(String key) {
    final row = _targets[key];
    if (_disposed ||
        !_active ||
        !_fresh ||
        _busy ||
        _requiresRefresh ||
        row == null ||
        row.chatTargetRef == null ||
        row.chatTargetRef!.isEmpty ||
        row.relationship == 'blocked') {
      return null;
    }
    return MenuChatTarget(
      row.chatTargetRef!,
      menuFriendText(row.callsign.isEmpty ? row.gameId : row.callsign),
      avatar: menuFriendAvatar(row.avatar),
      stableKey: row.conversationKey,
      presence: friendSharedConversationPresence(row),
      lastOnlineDays: resolveLastOnlineDays(row.shared),
      gameId: menuFriendText(row.gameId),
    );
  }

  bool get _fresh =>
      _readAt != null &&
      !_now().isBefore(_readAt!) &&
      _now().difference(_readAt!) < const Duration(seconds: 30);
  void _emit(Map<String, Object?> view) {
    _view = view;
    if (!_active || _disposed) return;
    final own = view['state'] == 'signedOut' ? null : identity?.call();
    final ownPhoto = _ownAvatar.read(own?.avatar);
    final next = <String, Object?>{
      ...view,
      ...relayServices.packet,
      'readFeedback': _reading && !_silentRead ? _readFeedback?.wire : null,
      'interactive': true,
      'scope': 'friends$_identityEpoch',
      'section': _section,
      'query': _query ?? '',
      'busy': _busy,
      'refreshing': _reading && !_silentRead,
      'feedback': _feedback ?? '',
      if (_sanction != null) 'sanction': _sanction!.toWire(),
      'requiresRefresh': _requiresRefresh,
      if (own != null)
        'identity': {
          'name': menuFriendText(own.name),
          'handle': menuFriendText(own.handle),
          'avatar': ownPhoto,
        },
      'chatKeys': [
        for (final key in _targets.keys)
          if (chatTarget(key) != null) key,
      ],
      'notMigratedChatKeys': [
        if (!_reading && !_requiresRefresh && _fresh)
          for (final entry in _targets.entries)
            if (entry.key != _keptKey &&
                entry.value.relationship == 'friend' &&
                entry.value.chatTargetRef == null)
              entry.key,
      ],
      if (presence != null && view['state'] != 'signedOut')
        'self': {
          'key': _presenceKey,
          'status': presence!.selfKey,
          'change': presence!.canChange,
          'busy': presence!.busy,
          'failed': presence!.failed,
        },
      'actions': {
        if (!_busy && !_requiresRefresh && _fresh)
          for (final entry in _targets.entries)
            if (entry.key != _keptKey)
              entry.key: entry.value.actions
                  .where((a) => _allowed(entry.value, a))
                  .toList(),
      },
    };
    final encoded = jsonEncode(next);
    if (_quietEmit && encoded == _lastPublished) return;
    _lastPublished = encoded;
    _publish(next);
  }

  @override
  void act(String action, String key, String value) {
    if (_disposed || !_active) return;
    if (action == 'serviceUpdate') {
      _emit(_view);
      relayServices.requested?.call();
      return;
    }
    if (_busy || (RelayService.friends.blocked && action != 'presence' && action != 'accountSafety')) return;
    if (action == 'accountSafety') {
      if (_sanction != null && key.isEmpty && value.isEmpty) openSafety?.call();
      return;
    }
    if (action == 'presence') {
      if (key == _presenceKey &&
          presence?.canChange == true &&
          const {'online', 'invisible'}.contains(value)) {
        unawaited(
          presence!.select(
            value == 'online'
                ? PresenceVisibility.online
                : PresenceVisibility.invisible,
          ),
        );
      }
      return;
    }
    if (action == 'refresh') {
      _sanction = null;
      _outcome = null;
      _retire(keepDisplay: true);
      unawaited(_read(reconcile: true));
      return;
    }
    if (action == 'section' &&
        const {'friends', 'incoming', 'outgoing', 'blocked'}.contains(value)) {
      _section = value;
      _query = null;
      _outcome = null;
      if (!_requiresRefresh) _feedback = null;
      _retire();
      if (_requiresRefresh) {
        _emit({'state': 'unavailable'});
      } else {
        unawaited(_read());
      }
      return;
    }
    if (action == 'search') {
      final query = value.trim();
      if (query.length < 2 ||
          query.length > 128 ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(value)) {
        _feedback = 'invalidSearch';
        _emit(_view);
        return;
      }
      _section = 'search';
      _query = query;
      _outcome = null;
      if (!_requiresRefresh) _feedback = null;
      _retire();
      if (_requiresRefresh) {
        _emit({'state': 'unavailable'});
      } else {
        unawaited(_read());
      }
      return;
    }
    if (action == 'run' || action == 'confirm') {
      // Removing and blocking arrive only as 'confirm', which the renderer
      // sends from its confirmation dialog alone; 'run' never carries them,
      // so no single-step path executes a dangerous command.
      if (!menuFriendCommandNames.contains(value) ||
          menuFriendDangerCommands.contains(value) != (action == 'confirm')) {
        return;
      }
      // A kept row is display only; it never carries a command.
      if (key == _keptKey) return;
      // The renderer may still hold a key that a background read renewed
      // (e.g. while its confirmation dialog was open): find the same person
      // with the same relation, or explain on their row why nothing ran.
      var current = key;
      final known = _people[key];
      if (!_targets.containsKey(key) && known != null) {
        current =
            _targets.entries
                .where(
                  (e) =>
                      e.key != _keptKey &&
                      friendIdentityKey(e.value) == known.identity &&
                      e.value.relationship == known.relation,
                )
                .firstOrNull
                ?.key ??
            key;
      }
      final row = _targets[current];
      if (_requiresRefresh || !_fresh || row == null || !_allowed(row, value)) {
        final identity = row == null ? known?.identity : friendIdentityKey(row);
        if (identity != null) _explainChanged(identity, value);
        return;
      }
      unawaited(_execute(value, current, row));
    }
  }

  void _explainChanged(String identity, String action) {
    _outcome = (
      identity: identity,
      action: action,
      error: 'targetChanged',
      kept: null,
      index: 0,
      requests: false,
    );
    final snapshot = _lastSnapshot;
    if (snapshot != null && _view['state'] == 'ready') {
      _project(snapshot, mediaOnly: true);
    }
  }

  Future<void> _execute(String action, String key, FriendRow row) async {
    final ref = row.targetRef!;
    final person = friendIdentityKey(row);
    final (index, fromRequests) = menuFriendRowIndex(_view, key);
    _outcome = null;
    final identity = _identityEpoch;
    _epoch++;
    _reading = false;
    _port.cancelPending();
    _busy = true;
    _feedback = null;
    _sanction = null;
    _emit(_view);
    FriendCommandResult result;
    try {
      result = await (_port as FriendsCommandPort)
          .execute(action, ref)
          .timeout(const Duration(seconds: 15));
    } on Object {
      result = const FriendCommandResult('unknown');
    }
    if (_disposed || identity != _identityEpoch) return;
    _busy = false;
    if (action == 'send' && result.status == 'accepted') onRequestSent?.call();
    final directory = result.directory;
    if (result.status == 'accepted' &&
        directory != null &&
        directory.query == null) {
      _feedback = 'success.$action';
      _outcome = (
        identity: person,
        action: action,
        error: null,
        kept: _query == null ? menuFriendKeptRow(directory, row, action) : null,
        index: index,
        requests: fromRequests,
      );
      if (!_active) {
        _requiresRefresh = true;
        return;
      }
      if (_query != null) {
        // Stay on these results; renewing the same search brings this row
        // back with its new relation ("等待对方处理 · 撤回").
        _retire(keepDisplay: true);
        unawaited(_read());
        return;
      }
      if (_project(directory)) return;
    }
    if (result.status == 'rejected' &&
        friendDefiniteRefusals.contains(result.error) &&
        _active) {
      // Nothing was written: the row says why and a read renews references.
      _feedback = null;
      _outcome = (
        identity: person,
        action: action,
        error: result.error,
        kept: null,
        index: index,
        requests: fromRequests,
      );
      _retire(keepDisplay: true);
      unawaited(_read());
      return;
    }
    _requiresRefresh = true;
    _sanction = result.sanction;
    _feedback = result.status == 'rejected' ? 'rejected' : 'unknown';
    _targets = {};
    _emit({'state': 'unavailable'});
  }

  @override
  MenuProfileTarget? profileTarget(String key) {
    final row = _targets[key];
    // The read identity is independent of rotating one-use command targets.
    final chat = row?.chatTargetRef;
    final useChat = chat != null && chat.isNotEmpty;
    final ref = useChat ? chat : row?.targetRef;
    if (_disposed || !_active || row == null || ref == null || ref.isEmpty) {
      return null;
    }
    final epoch = _epoch;
    final identity = _identityEpoch;
    return MenuProfileTarget(
      source: useChat ? 'conversation' : 'friend',
      reference: ref,
      query: row.gameId,
      avatar: menuFriendAvatar(row.avatar),
      isAccountCurrent: () => !_disposed && identity == _identityEpoch,
      isCurrent: () =>
          !_disposed &&
          _active &&
          epoch == _epoch &&
          (useChat ? _targets[key]?.chatTargetRef : _targets[key]?.targetRef) ==
              ref,
    );
  }

  @override
  void show(bool visible) {
    if (_disposed || visible == _active) return;
    // Hiding keeps only the basic display (no target keys) for the next
    // opening of this identity and list; reopening showed a 2.6 s loading
    // screen every time (build16 window traces, 2026-10-22).
    final resume = visible ? _takeResume() : null;
    if (!visible) {
      final basic = _basicDisplay();
      _resume = basic == null
          ? null
          : (_identityEpoch, _section, _query, basic);
    }
    _active = visible;
    _retire(display: resume);
    _availability.stopPolling();
    if (visible) {
      if (_requiresRefresh) {
        _emit({'state': 'unavailable'});
      } else {
        unawaited(_read());
      }
      _availability.startPolling();
    }
  }

  (int, String, String?, Map<String, Object?>)? _resume;
  Map<String, Object?>? _takeResume() {
    final resume = _resume;
    _resume = null;
    if (resume == null) return null;
    final (epoch, section, query, display) = resume;
    return epoch == _identityEpoch && section == _section && query == _query
        ? display
        : null;
  }

  // Never carry target keys or detailed shared fields into a kept display.
  Map<String, Object?>? _basicDisplay() => _view['state'] == 'ready'
      ? <String, Object?>{
          'state': 'ready',
          'incoming': _view['incoming'] ?? 0,
          'matched': _view['matched'] ?? 0,
          'syncedAt': _view['syncedAt'],
          for (final group in const ['rows', 'requests'])
            group: [
              for (final row in (_view[group] as List? ?? const []))
                if (row is Map)
                  {
                    'name': row['name'],
                    'presence': row['presence'],
                    'avatar': row['avatar'],
                  },
            ],
        }
      : null;
  void _retire({bool keepDisplay = false, Map<String, Object?>? display}) {
    // A manual renewal may keep basic display in this exact account/query.
    final previous = display ?? (keepDisplay ? _basicDisplay() : null);
    _readFeedback = null;
    _lastPublished = null;
    _clearPeerAvatars();
    _epoch++;
    _targets = {};
    _keptKey = null;
    _people.clear();
    _readAt = null;
    _reading = false;
    _port.cancelPending();
    _view = previous ?? {'state': _active ? 'loading' : 'idle'};
    if (_active) {
      _emit(_view);
    } else {
      _publish(_view);
    }
  }

  Future<void> _read({bool reconcile = false, bool silent = false}) async {
    try {
      await _readCore(reconcile: reconcile, silent: silent);
    } finally {
      _quietEmit = false;
      _drainActivity();
    }
  }

  Future<void> _readCore({bool reconcile = false, bool silent = false}) async {
    if ((silent && RelayService.friends.blocked) ||
        _disposed ||
        !_active ||
        _reading ||
        _busy ||
        (_requiresRefresh && !reconcile)) {
      return;
    }
    _reading = true;
    _silentRead = silent;
    _readFeedback = silent
        ? null
        : MenuReadFeedback(++_readSerial, currentMenuReadOrigin);
    if (!silent) _emit(_view);
    final epoch = _epoch;
    FriendsReadResult result;
    try {
      result = await _port
          .read(query: _query)
          .timeout(
            const Duration(seconds: 24),
            onTimeout: () {
              if (!_disposed && epoch == _epoch) _port.cancelPending();
              return const FriendsReadResult(FriendsReadState.unavailable);
            },
          );
    } on Object {
      result = const FriendsReadResult(FriendsReadState.unavailable);
    }
    if (_disposed || !_active || epoch != _epoch) return;
    _reading = false;
    _readFeedback = null;
    // The rest of this read is synchronous; only its own emit may be skipped.
    _quietEmit = silent;
    final snapshot = result.snapshot;
    if (_availability.keepReadyWhileBlocked(result)) return;
    if (result.state != FriendsReadState.ready ||
        snapshot == null ||
        snapshot.query != _query) {
      final cached =
          _query == null &&
              _section == 'friends' &&
              result.transientFailure &&
              (_view['state'] == 'ready' || _view['retrying'] == true)
          ? _view['rows']
          : null;
      _targets = {};
      _readAt = null;
      _keptKey = null;
      final failure = <String, Object?>{
        'state': result.state == FriendsReadState.signedOut
            ? 'signedOut'
            : 'unavailable',
        if (cached is List) ...{
          'retrying': true,
          'rows': [
            for (final row in cached.whereType<Map>())
              if (row['kept'] != true)
                {
                  'name': row['name'],
                  'presence': 'unknown',
                  if (row['identityUnavailable'] == true)
                    'identityUnavailable': true,
                },
          ],
        },
      };
      _view = failure;
      _clearPeerAvatars();
      _emit(failure);
      return;
    }
    if (reconcile) {
      // Only a command with an unknown outcome leaves relationships to check.
      _sanction = null;
      _feedback = _requiresRefresh ? 'reviewed' : null;
      _requiresRefresh = false;
    }
    if (!_project(snapshot)) {
      _targets = {};
      _keptKey = null;
      _emit({'state': 'unavailable'});
    }
  }

  bool _project(FriendsSnapshot snapshot, {bool mediaOnly = false}) {
    // Only bounded inline avatars and opaque UI keys cross engines; no target
    // refs, action grants, URLs, endpoints or unfiltered shared maps.
    final matched = _query != null
        ? snapshot.groups[FriendsSection.friends] ?? const <FriendRow>[]
        : const <FriendRow>[];
    var rows = _query != null
        ? [...matched, ...snapshot.results]
        : snapshot.groups[FriendsSection.values.byName(_section)] ?? const [];
    var requests = _section == 'friends' && _query == null
        ? snapshot.groups[FriendsSection.incoming] ?? const <FriendRow>[]
        : const <FriendRow>[];
    if (rows.length + requests.length > 5000) {
      _targets = {};
      _clearPeerAvatars();
      return false;
    }
    // A person who just left this list stays where they were, read-only.
    final outcome = _outcome;
    var kept = outcome?.kept;
    if (outcome != null && kept != null) {
      final present = [
        ...rows,
        ...requests,
      ].any((r) => friendIdentityKey(r) == outcome.identity);
      if (present) {
        // The person is visible again (accepted into this list): no copy.
        kept = null;
      } else if (outcome.requests && _section == 'friends' && _query == null) {
        requests = [...requests]
          ..insert(outcome.index.clamp(0, requests.length), kept);
      } else {
        rows = [...rows]..insert(outcome.index.clamp(0, rows.length), kept);
      }
    }
    _lastSnapshot = snapshot;
    final currentRefs = {
      ...rows,
      ...requests,
    }.map((row) => row.targetRef).toSet();
    _peerAvatars.retain(currentRefs);
    final previous = {
      for (final e in _targets.entries)
        if (e.key != _keptKey) e.value.targetRef: e.key,
    };
    final keptKey = _keptKey;
    final seen = <String>{};
    _targets = {};
    _keptKey = null;
    final display = <Map<String, Object?>>[];
    final requestDisplay = <Map<String, Object?>>[];
    var avatarBudget = 512 * 1024;
    for (final row in [...rows, ...requests]) {
      final isKept = identical(row, kept) && kept != null;
      final ref = row.targetRef;
      String? key;
      if (isKept) {
        // Display and chat only; never offered actions (see _emit). Its key
        // is reused only for the same person.
        final person = friendIdentityKey(row);
        key = keptKey != null && _keptIdentity == person
            ? keptKey
            : 'f${++_serial}';
        _keptKey = key;
        _keptIdentity = person;
        _targets[key] = row;
      } else if (ref != null && ref.isNotEmpty && seen.add(ref)) {
        key = previous[ref] ?? 'f${++_serial}';
        _targets[key] = row;
        _people[key] = (
          identity: friendIdentityKey(row),
          relation: row.relationship,
        );
      }
      final image = _showAvatars ? _peerAvatars.read(row) : null;
      final avatar = image != null && image.length <= avatarBudget
          ? image
          : null;
      avatarBudget -= avatar?.length ?? 0;
      final destination = display.length < rows.length
          ? display
          : requestDisplay;
      destination.add(
        menuFriendRowWire(
          row,
          key: key,
          avatar: avatar,
          outcome: menuFriendOutcomeFor(_outcome, row),
          kept: isKept,
        ),
      );
    }
    if (!mediaOnly) _readAt = _now();
    // Bounded: renewed keys pile up only while one list stays open.
    if (_people.length > 4096) {
      _people.removeWhere((key, _) => !_targets.containsKey(key));
    }
    _emit({
      'state': 'ready',
      'incoming': snapshot.groups[FriendsSection.incoming]?.length ?? 0,
      'matched': matched.length,
      if (RelayService.friends.blocked || snapshot.refreshedAt != null)
        'syncedAt': (snapshot.refreshedAt ?? _readAt)
            ?.toUtc()
            .toIso8601String(),
      'rows': display,
      'requests': requestDisplay,
    });
    return true;
  }

  @override
  void dispose() {
    presence?.removeListener(_presenceChanged);
    identityChanges?.removeListener(_presenceChanged);
    if (_disposed) return;
    show(false);
    _disposed = true;
    _availability.dispose();
    _ownAvatar.dispose();
    unawaited(_activity?.cancel());
    _epoch++;
    unawaited(_subscription.cancel());
    unawaited(_port.close());
  }
}
