import '../../shared/discarded_async_result.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'bridge_social_spaces.dart';
import 'group_unread_ledger.dart';
import 'social_spaces_controller.dart';

/// The messages page's conversation filter (C7, D433).
enum MessagesFilter { all, friends, groups, trade }

/// C7 (user 11-29 "群聊放到聊天那里"): SCM Core ordinary groups live in the
/// messages page beside private and trade conversations. The page's own group
/// chat is a [SocialSpacesController] fixed to groups (history, send, members,
/// management in its title bar). Core lists carry no unread or last message,
/// so each group's line comes from one passive newest-message read (the same
/// read as D413), refreshed when the page shows, on the Core chat hint (at
/// most once per [interval]) and never while the page is hidden.
final class MessageGroups extends ChangeNotifier {
  MessageGroups(
    BridgeClientSession session, {
    DateTime Function()? now,
    BridgeSocialSpaces? bridge,
    bool Function() Function()? captureMenuReadScope,
    this.menuActive,
  }) : chat = SocialSpacesController(
         bridge ??
             BridgeSocialSpaces(
               session,
               captureMenuReadScope: captureMenuReadScope,
             ),
       ),
       ledger = GroupUnreadLedger.of(session),
       _now = now ?? DateTime.now {
    chat.switchKind(SocialSpaceKind.group);
    chat.addListener(_chatChanged);
    ledger.addListener(notifyListeners);
    _hints = session.events.listen((event) {
      if (event.name == 'account.changed') _pendingKey = null;
      if (event.name == 'socialSpaces.changed' ||
          event.name == 'account.changed') {
        _schedule();
      }
    });
  }

  /// The most groups whose newest message is read in one pass.
  static const maxGroups = 20;

  /// The shortest time between two passes.
  static const interval = Duration(seconds: 5);

  final SocialSpacesController chat;
  final bool Function()? menuActive;
  void reconcileMenuVisibility() => _apply(_holders.isNotEmpty);

  /// Shared with the title bar's count and the D413 background reader.
  final GroupUnreadLedger ledger;
  final DateTime Function() _now;
  late final StreamSubscription<BridgeEnvelope> _hints;
  MessagesFilter filter = MessagesFilter.all;
  Future<bool> Function()? confirmLeave;
  int invitations = 0;
  bool _visible = false, _closed = false, _pending = false;
  Future<void>? _reading;
  DateTime? _last;
  Timer? _wait;
  List<SpaceRef> _listed = const [];

  BridgeSocialSpaces get bridge => chat.bridge;
  List<SocialSpace> get groups => chat.spaces ?? const [];
  SocialSpace? get selected => chat.selected;
  GroupLine? line(SpaceRef ref) => ledger.line(ref);
  int get unread => ledger.value;

  /// Whether a private or trade conversation shows under the current filter.
  bool includes(String state) => switch (filter) {
    MessagesFilter.all => true,
    MessagesFilter.friends => state == 'friend',
    MessagesFilter.trade => state == 'trade',
    MessagesFilter.groups => false,
  };

  bool get showsGroups =>
      filter == MessagesFilter.all || filter == MessagesFilter.groups;

  void setFilter(MessagesFilter value) {
    if (filter == value) return;
    filter = value;
    notifyListeners();
  }

  // R1 P1-1: every widget showing groups (the filter bar, the group chat,
  // the menu's groups side) holds visibility; the page reads while any does,
  // so a narrow layout that swaps the list for the chat keeps it usable.
  final _holders = <Object>{};
  static final _direct = Object();

  void hold(Object holder, bool shown) {
    shown ? _holders.add(holder) : _holders.remove(holder);
    // R3 P1: holds come from build (initState, didChangeDependencies); the
    // chat and scope notify after it, once, with the final holder set. The
    // set itself changes at once, so a narrow swap never reads as hidden.
    if (_applyQueued) return;
    _applyQueued = true;
    scheduleMicrotask(() {
      _applyQueued = false;
      _apply(_holders.isNotEmpty);
    });
  }

  bool _applyQueued = false;

  /// Tests and simple owners: one shared holder.
  void setVisible(bool value) => hold(_direct, value);

  void _apply(bool value) {
    if (_closed) return;
    value = value && menuActive?.call() != false;
    if (_visible != value) {
      _visible = value;
      if (!value && menuActive != null) {
        _wait?.cancel();
        _wait = null;
        _pending = false;
      }
      chat.setActive(value);
      if (value) _schedule();
    }
    _openPending();
    _syncShowing();
  }

  // R1 P1-2/3: only a group really shown (selected while the page shows)
  // counts as read; hiding, Back or a failed open never pins it at 0.
  void _syncShowing() => ledger.showing(_visible ? chat.selected?.ref : null);

  void open(SocialSpace group) {
    chat.showSpace(group);
    _syncShowing();
    notifyListeners();
  }

  /// A reminder click: show the groups and open [key] once it is listed
  /// (or just the groups filter when the key is unknown).
  void openKey(String? key) {
    if (key == null) {
      setFilter(MessagesFilter.groups);
      return;
    }
    _pendingKey = key;
    _openPending();
  }

  String? _pendingKey;

  void _openPending() {
    final key = _pendingKey;
    // R1 P1-3: only a usable (shown) chat can really open it.
    if (key == null || _holders.isEmpty || !chat.usable) return;
    for (final group in groups) {
      if (group.ref.key == key) {
        _pendingKey = null;
        open(group);
        return;
      }
    }
  }

  void close() {
    if (chat.selected != null) chat.unselect();
    _syncShowing();
  }

  void _chatChanged() {
    _openPending();
    _syncShowing();
    final listed = [for (final group in groups) group.ref];
    if (!listEquals(listed, _listed)) {
      _listed = listed;
      _schedule();
    }
    notifyListeners();
  }

  void _schedule() {
    if (_closed || !_visible) return;
    _pending = true;
    if (_reading != null || _wait != null) return;
    final last = _last;
    final wait = last == null
        ? Duration.zero
        : interval - _now().difference(last);
    if (wait > Duration.zero) {
      _wait = Timer(wait, () {
        _wait = null;
        if (_pending) _schedule();
      });
      return;
    }
    _pending = false;
    _last = _now();
    _reading = _pass().whenComplete(() {
      _reading = null;
      if (_pending) _schedule();
    });
  }

  Future<void> _pass() async {
    if (!bridge.available) return;
    try {
      final page = await bridge.invitations();
      invitations = page.items
          .where((invite) => invite.ref.kind == SocialSpaceKind.group)
          .length;
    } on DiscardedAsyncResult {
      return;
    } on Object {
      // The list stays usable without the invitations line.
    }
    for (final group in groups.take(maxGroups)) {
      if (_closed || !_visible) return;
      try {
        ledger.record(group.ref, await bridge.latest(group.ref));
      } on DiscardedAsyncResult {
        return;
      } on Object {
        // Membership can end between the list and this read.
      }
    }
    // Only a loaded list may forget groups (else the reader's lines go).
    if (chat.spaces != null) ledger.retain(_listed);
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _wait?.cancel();
    unawaited(_hints.cancel());
    chat.removeListener(_chatChanged);
    ledger.removeListener(notifyListeners);
    chat.dispose();
    super.dispose();
  }
}

/// Offers the groups to the messages page (and any page below).
class MessageGroupsScope extends InheritedNotifier<MessageGroups> {
  const MessageGroupsScope({
    required MessageGroups? groups,
    required super.child,
    super.key,
  }) : super(notifier: groups);

  static MessageGroups? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MessageGroupsScope>()
      ?.notifier;
}
