import '../../shared/discarded_async_result.dart';

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import '../common/ordered_send_queue.dart';
import 'bridge_social_spaces.dart';
import 'group_pending_drafts.dart';
import 'core_party_view_leases.dart';

final class SocialSpacesController extends ChangeNotifier {
  SocialSpacesController(this.bridge) {
    final session = bridge.session;
    _outbox.listeners.add(_outboxChanged);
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
  bool reading = false, marking = false, hasOlder = false;
  String? chatError;
  late final _outbox = GroupPendingDrafts.of(bridge.session);
  List<SpaceOutgoing> get outgoing => _outbox.forRoom(selected?.ref);
  bool get sending =>
      outgoing.any((entry) => entry.state == DirectOutgoingState.sending);
  bool get saving =>
      outgoing.any((entry) => entry.drafts != null && !entry.saved);

  void _outboxChanged(SpaceRef? ref, SocialSpaceMessage? receipt) {
    if (_closed || selected == null || ref != null && ref != selected?.ref) {
      return;
    }
    if (receipt != null) {
      _messages[receipt.sequence] = receipt;
      // The queue notifies again after removing the local bubble.
      return;
    }
    notifyListeners();
  }

  bool get isOwner => selected?.isOwner == true;
  int _localRead = 0;
  int get displayedRead => max(lastRead, _localRead);
  bool get unreadShown => (_forward ?? 0) > displayedRead;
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
      listing = reading = marking = false;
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
    lastRead = _localRead = 0;
    reading = marking = hasOlder = false;
    chatError = null;
    _messages.clear();
    members = const [];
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
      _outbox.reconcile(room.ref, page);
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

  Future<void> restorePending(
    ConversationDrafts drafts,
    bool Function() current,
  ) async {
    final room = selected;
    if (room == null) return;
    final ticket = _chat;
    await _outbox.restore(
      bridge,
      room.ref,
      drafts,
      () => _messages.values,
      () => !_closed && ticket == _chat && current(),
    );
  }

  /// Synchronous acceptance only. Delivery and failure are visible in [outgoing].
  bool send(
    String body, {
    int? replyToId,
    String? clientMessageId,
    DraftSubmission? draft,
    ConversationDrafts? drafts,
  }) {
    final room = selected;
    if (_closed ||
        !usable ||
        room == null ||
        !hasHistory ||
        body.trim().isEmpty ||
        body.trim().length > 1000) {
      return false;
    }
    final key = 'group:${room.ref.key}';
    if (draft != null &&
        (draft.key != key ||
            (draft.value['text'] as String?)?.trim() != body.trim())) {
      return false;
    }
    final token =
        draft ??
        DraftSubmission(
          clientMessageId ?? 'sb-space-${newDraftMessageId()}',
          key,
          {
            'text': body,
            if (replyToId != null) 'reply': {'id': replyToId},
          },
        );
    _outbox.enqueue(bridge, room.ref, token, drafts);
    return true;
  }

  void retrySend(String id) {
    final room = selected;
    if (!_closed && usable && room != null && hasHistory) {
      _outbox.retry(room.ref, id);
    }
  }

  Future<void> markRead({bool localOnly = false}) async {
    final room = selected;
    final through = _forward;
    if (!usable || room == null || through == null || !unreadShown || marking) {
      return;
    }
    if (localOnly) {
      _localRead = through;
      notifyListeners();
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
    _outbox.listeners.remove(_outboxChanged);
    _observeGeneration();
    bridge.session.hostCapabilityChanges.removeListener(_capabilityChanged);
    unawaited(_events.cancel());
    super.dispose();
  }
}

enum RoomAdmission {
  create,
  acceptInvitation,
  approveApplication,
  revokeInvitation,
}

String socialSpaceError(
  Object error, {
  bool write = false,
  RoomAdmission? admission,
}) {
  final code = error is BridgeClientException ? error.code : '';
  if (code == 'socialSpaces.already_in_room') {
    return switch (admission) {
      RoomAdmission.create => 'alreadyInRoomCreate',
      RoomAdmission.acceptInvitation => 'alreadyInRoomInvite',
      RoomAdmission.approveApplication => 'alreadyInRoomApproval',
      RoomAdmission.revokeInvitation || null => 'rejected',
    };
  }
  if (code == 'socialSpaces.already_member') {
    return switch (admission) {
      RoomAdmission.acceptInvitation => 'alreadyMemberInvite',
      RoomAdmission.approveApplication => 'alreadyMemberApproval',
      _ => 'rejected',
    };
  }
  if (code == 'socialSpaces.invitation_not_pending') {
    return admission == RoomAdmission.revokeInvitation
        ? 'invitationNotPending'
        : 'rejected';
  }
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
      code == 'account.credential_temporarily_unavailable' ||
      code == 'account.scm_unreachable') {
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
