import '../../shared/discarded_async_result.dart';

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'bridge_social_spaces.dart';
import 'core_party_view_leases.dart';

final class SocialSpacesController extends ChangeNotifier {
  SocialSpacesController(this.bridge) {
    final session = bridge.session;
    _observeGeneration = session.observeGenerationChanges((_, _) => _reset());
    session.hostCapabilityChanges.addListener(_capabilityChanged);
    _available = bridge.available;
    _events = session.events.listen((event) {
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _reset();
      } else if (event.name == 'socialSpaces.changed' && active) {
        unawaited(refreshHistory());
      }
    });
  }

  final BridgeSocialSpaces bridge;
  late final void Function() _observeGeneration;
  late final StreamSubscription<BridgeEnvelope> _events;
  late bool _available;
  bool _closed = false;
  int _scope = 0, _list = 0, _chat = 0;
  bool active = false;

  SocialSpaceKind kind = SocialSpaceKind.party;
  List<SocialSpace>? spaces;
  int? next;
  bool listing = false;
  String? listError, accessError;

  SocialSpace? selected;
  List<SocialSpaceMember> members = const [];
  final _messages = <int, SocialSpaceMessage>{};
  List<SocialSpaceMessage> get messages =>
      _messages.values.toList()
        ..sort((a, b) => a.sequence.compareTo(b.sequence));
  int? _historyGeneration, _oldest, _forward;
  bool get hasHistory => _historyGeneration == bridge.session.activeGeneration;
  int lastRead = 0;
  bool reading = false, marking = false, sending = false, hasOlder = false;
  String? chatError;
  ({String body, String id, int? replyToId})? _pendingSend;
  bool get isOwner => selected?.isOwner == true;
  bool get unreadShown => (_forward ?? 0) > lastRead;
  bool get usable => active && bridge.available;
  int get scope => _scope;
  int get selectionScope => _chat;
  bool knowsScope(int value, {int? selection}) =>
      !_closed &&
      usable &&
      _scope == value &&
      (selection == null || _chat == selection);

  void _capabilityChanged() {
    final value = bridge.available;
    if (_available == value) return;
    _available = value;
    _reset();
  }

  void setActive(bool value) {
    if (_closed || active == value) return;
    active = value;
    if (value) SocialSpaceViewing.of(bridge.session)._viewer = this;
    if (value) {
      _hold(selected);
      unawaited(refreshList());
      if (selected != null) {
        unawaited(refreshHistory());
        unawaited(refreshMembers());
      }
    } else {
      // Retire requests whose destination is leaving the viewport.
      _list++;
      _chat++;
      listing = reading = sending = marking = false;
      _release(selected);
      notifyListeners();
    }
  }

  void _reset() {
    if (_closed) return;
    _scope++;
    _list++;
    spaces = null;
    next = null;
    listing = false;
    listError = accessError = null;
    _select(null);
    notifyListeners();
    if (active) unawaited(refreshList());
  }

  void switchKind(SocialSpaceKind value) {
    if (kind == value) return;
    kind = value;
    _list++;
    spaces = null;
    next = null;
    listing = false;
    listError = accessError = null;
    _select(null);
    notifyListeners();
    unawaited(refreshList());
  }

  /// When reopening a room after an accepted invitation or successful create,
  /// use the authoritative returned/refreshed room even beyond the first page.
  void showSpace(SocialSpace room) {
    if (!usable) return;
    if (selected?.ref == room.ref) return;
    if (kind != room.ref.kind) switchKind(room.ref.kind);
    accessError = null;
    _select(room);
    notifyListeners();
    unawaited(refreshHistory());
    unawaited(refreshMembers());
  }

  void updateSpace(SocialSpace room) {
    if (!usable || selected?.ref != room.ref) return;
    selected = room;
    final current = spaces;
    if (current != null) {
      spaces = [
        for (final item in current)
          if (item.ref == room.ref) room else item,
      ];
    }
    notifyListeners();
  }

  void unselect() {
    accessError = null;
    _select(null);
    notifyListeners();
    unawaited(refreshList());
  }

  void _select(SocialSpace? room) {
    _chat++;
    if (selected?.ref != room?.ref) _release(selected);
    selected = room;
    if (active) _hold(room);
    _historyGeneration = _oldest = _forward = null;
    lastRead = 0;
    reading = marking = sending = hasOlder = false;
    chatError = null;
    _messages.clear();
    members = const [];
    _pendingSend = null;
  }

  // C6: the menu may show the same PARTY; only the last viewer deactivates.
  void _hold(SocialSpace? room) {
    if (room != null) {
      CorePartyViewLeases.of(bridge.session).hold(this, room.ref);
    }
  }

  void _release(SocialSpace? room) {
    if (room?.ref.kind == SocialSpaceKind.party &&
        CorePartyViewLeases.of(bridge.session).release(this, room!.ref)) {
      unawaited(bridge.deactivate(room.ref));
    }
  }

  Future<void> refreshList({
    bool more = false,
    bool preserveError = false,
  }) async {
    if (_closed || !active || listing || (more && next == null)) return;
    final ticket = ++_list;
    listing = true;
    if (!preserveError) listError = null;
    notifyListeners();
    var discarded = false;
    try {
      final page = await bridge.list(kind, more ? next : null);
      if (_closed || ticket != _list) return;
      final byRef = {
        if (more)
          for (final row in spaces ?? const <SocialSpace>[]) row.ref: row,
        for (final row in page.items.where((room) => room.ref.kind == kind))
          row.ref: row,
      };
      spaces = byRef.values.toList();
      listError = null;
      next = page.next;
      if (byRef[selected?.ref] case final updated?) selected = updated;
    } on DiscardedAsyncResult {
      discarded = true;
      return;
    } on Object catch (error) {
      if (_closed || ticket != _list) return;
      listError = socialSpaceError(error);
      if (listError == 'forbidden' ||
          listError == 'signIn' ||
          listError == 'authorize') {
        spaces = null;
        next = null;
        _select(null);
      }
    } finally {
      if (!_closed && ticket == _list) {
        listing = false;
        if (!discarded) notifyListeners();
      }
    }
  }

  Future<void> refreshHistory({bool older = false, bool quiet = false}) async {
    final room = selected;
    if (!usable || room == null || reading || (older && !hasOlder)) return;
    final ticket = _chat;
    final fromLatest = !older && (_forward ?? 0) == 0;
    reading = true;
    if (!quiet) {
      chatError = null;
      notifyListeners();
    }
    var discarded = false;
    try {
      final history = await bridge.history(
        room.ref,
        before: older ? _oldest : null,
        after: older ? null : _forward,
        current: () => !_closed && ticket == _chat && active,
      );
      if (_closed || ticket != _chat) return;
      if (history.generation != bridge.session.activeGeneration ||
          (_historyGeneration != null &&
              _historyGeneration != history.generation)) {
        _reset();
        return;
      }
      _historyGeneration = history.generation;
      if (history.lastRead > lastRead) lastRead = history.lastRead;
      final page = history.messages;
      for (final item in page) {
        _messages[item.sequence] = item;
      }
      if (page.isNotEmpty) {
        final low = page.map((row) => row.sequence).reduce(min);
        final high = page.map((row) => row.sequence).reduce(max);
        _oldest = min(_oldest ?? low, low);
        if (!older) _forward = max(_forward ?? high, high);
      } else if (fromLatest) {
        _forward = 0;
      }
      if (older || fromLatest) {
        hasOlder = (_oldest ?? 0) > 1 && page.isNotEmpty;
      }
    } on DiscardedAsyncResult {
      discarded = true;
      return;
    } on Object catch (error) {
      if (_closed || ticket != _chat) return;
      final key = socialSpaceError(error);
      if (key == 'forbidden' ||
          key == 'authorize' ||
          key == 'signIn' ||
          key == 'notFound') {
        _select(null);
        unawaited(refreshList());
        accessError = key;
        notifyListeners();
      } else if (!quiet || chatError == null) {
        chatError = key;
      }
    } finally {
      if (!_closed && ticket == _chat) {
        reading = false;
        if (!discarded) notifyListeners();
      }
    }
  }

  Future<void> refreshMembers() async {
    final room = selected;
    if (!usable || room == null) return;
    final ticket = _chat;
    try {
      final value = await bridge.members(room.ref);
      if (_closed || ticket != _chat) return;
      members = value;
      notifyListeners();
    } on DiscardedAsyncResult {
      return;
    } on Object {
      // A roster problem does not suppress messages already authorized by Core.
      // The roster dialog displays its own explicit read result.
    }
  }

  Future<bool> send(
    String body, {
    int? replyToId,
    String? clientMessageId,
  }) async {
    final room = selected;
    if (!usable || room == null || !hasHistory || sending || body.isEmpty) {
      return false;
    }
    final ticket = _chat;
    final previous = _pendingSend;
    final id =
        clientMessageId ??
        (previous?.body == body && previous?.replyToId == replyToId
            ? previous!.id
            : _messageId());
    _pendingSend = (body: body, id: id, replyToId: replyToId);
    sending = true;
    chatError = null;
    notifyListeners();
    var discarded = false;
    try {
      final message = await bridge.write(
        'send',
        (value) => SocialSpaceMessage.fromJson(value as Map),
        ref: room.ref,
        fields: {'clientMessageId': id, 'body': body, 'replyToId': ?replyToId},
      );
      if (_closed || ticket != _chat) return false;
      _pendingSend = null;
      _messages[message.sequence] = message;
      return true;
    } on DiscardedAsyncResult {
      discarded = true;
      return false;
    } on Object catch (error) {
      if (_closed || ticket != _chat) return false;
      chatError = socialSpaceError(error, write: true);
      return false;
    } finally {
      if (!_closed && ticket == _chat) {
        sending = false;
        if (!discarded) notifyListeners();
      }
    }
  }

  Future<void> markRead() async {
    final room = selected;
    final through = _forward;
    if (!usable || room == null || through == null || !unreadShown || marking) {
      return;
    }
    final ticket = _chat;
    marking = true;
    chatError = null;
    notifyListeners();
    var discarded = false;
    try {
      final result = await bridge.write(
        'markRead',
        readInt,
        ref: room.ref,
        fields: {'through': through},
      );
      if (_closed || ticket != _chat) return;
      if (result < through) throw const FormatException();
      lastRead = max(lastRead, result);
    } on DiscardedAsyncResult {
      discarded = true;
      return;
    } on Object catch (error) {
      if (_closed || ticket != _chat) return;
      chatError = socialSpaceError(error, write: true);
    } finally {
      if (!_closed && ticket == _chat) {
        marking = false;
        if (!discarded) notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    final viewing = SocialSpaceViewing.of(bridge.session);
    if (identical(viewing._viewer, this)) viewing._viewer = null;
    if (active) _release(selected);
    _observeGeneration();
    bridge.session.hostCapabilityChanges.removeListener(_capabilityChanged);
    unawaited(_events.cancel());
    super.dispose();
  }
}

String _messageId() {
  final random = Random.secure();
  final suffix = List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  return 'sb-space-$suffix';
}

String socialSpaceError(Object error, {bool write = false}) {
  final code = error is BridgeClientException ? error.code : '';
  if (code == 'spaces.sign_in' ||
      code == 'account.reauthorization_required' ||
      code.endsWith('.identity_unavailable')) {
    return 'signIn';
  }
  if (code.endsWith('.forbidden') || code.endsWith('.permission_denied')) {
    return 'forbidden';
  }
  if (code.endsWith('.scope_required') || code.endsWith('.scope_missing')) {
    return 'authorize';
  }
  if (code.endsWith('.not_found') ||
      code == 'socialSpaces.target_unavailable') {
    return 'notFound';
  }
  if (code == 'spaces.targetChanged') return 'targetChanged';
  if (code == 'socialSpaces.rate_limited') return 'rateLimited';
  if (code.endsWith('.invalid_input') ||
      code.endsWith('.data_invalid') ||
      code.endsWith('.invalid_request') ||
      code.endsWith('.conflict') ||
      code.endsWith('.rejected')) {
    return 'rejected';
  }
  if (code == 'spaces.unavailable' ||
      code == 'socialSpaces.unavailable' ||
      code == 'host.capability_missing' ||
      code == 'account.credential_temporarily_unavailable') {
    return 'unavailable';
  }
  return write ? 'writeUnknown' : 'unavailable';
}

/// D413: per Host session, the space shown on an active groups/rooms page; its
/// messages never sound. One per session, never global state.
final class SocialSpaceViewing {
  SocialSpaceViewing._();
  static final _sessions = Expando<SocialSpaceViewing>();
  static SocialSpaceViewing of(BridgeClientSession session) =>
      _sessions[session] ??= SocialSpaceViewing._();

  SocialSpacesController? _viewer;

  SpaceRef? get current {
    final viewer = _viewer;
    return viewer != null && viewer.active ? viewer.selected?.ref : null;
  }
}
