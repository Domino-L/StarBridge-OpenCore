import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../common/user_avatar_menu.dart';
import '../common/user_interaction.dart';
import '../friends/friends_module.dart';
import 'direct_messages_contract.dart';

/// The right-click menu of one conversation in the chat list (context menus,
/// batch 2): open / the relation actions the server offers right now (add
/// friend; accept or reject a request; withdraw one's own request) ── view
/// profile / copy callsign / copy game ID. Existing actions only; read,
/// pin, mute and delete need host support first. Removing and blocking stay
/// on the friends page with their confirmation (D118).
///
/// [row] receives the menu's focus node and must attach it to the row's own
/// focusable control: one Tab stop, the menu key and Shift+F10 open the menu
/// on the row, and focus comes back to it when the menu closes.
class DirectMessageRowMenu extends StatefulWidget {
  const DirectMessageRowMenu({
    required this.conversation,
    required this.onOpen,
    required this.row,
    this.onViewProfile,
    super.key,
  });

  final Conversation conversation;
  final VoidCallback onOpen;

  /// The page's own profile opener (the same one the row avatar uses). The
  /// popped-out chat window has no interaction scope, so without it the
  /// shared [userProfileOpener] would offer nothing there.
  final VoidCallback? onViewProfile;
  final Widget Function(FocusNode focus) row;

  @override
  State<DirectMessageRowMenu> createState() => _DirectMessageRowMenuState();
}

class _DirectMessageRowMenuState extends State<DirectMessageRowMenu> {
  /// The relation read when the menu opens. Add friend runs only on the
  /// one-use reference this read returned, never on the list's state word.
  FriendRow? _social;
  bool _busy = false;
  int _epoch = 0;
  StreamSubscription<void>? _subscription;
  UserInteractionPort? _port;

  UserTarget get _target => UserTarget(
    'conversation',
    widget.conversation.ref,
    query: widget.conversation.gameId,
  );

  void _forget() {
    _epoch++;
    _social = null;
    _busy = false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final port = UserInteractionScope.maybeOf(context)?.port;
    if (identical(port, _port)) return;
    _forget();
    _subscription?.cancel();
    _port = port;
    _subscription = port?.invalidations.listen((_) {
      if (mounted) setState(_forget);
    });
  }

  @override
  void didUpdateWidget(DirectMessageRowMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.conversation.ref != widget.conversation.ref ||
        oldWidget.conversation.state != widget.conversation.state) {
      _forget();
    }
  }

  @override
  void dispose() {
    _epoch++;
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _read() async {
    final port = _port;
    // A friend needs no read: the menu has nothing relation-dependent then.
    if (port == null || _busy || widget.conversation.state == 'friend') return;
    final current = ++_epoch;
    setState(() => _social = null);
    FriendRow? result;
    try {
      result = await port.social(_target);
    } on Object {
      /* The rest of the menu stays usable. */
    }
    if (!mounted || current != _epoch) return;
    setState(() => _social = result);
  }

  /// Relation actions offered here, in menu order. None of them asks first
  /// (D118 甲: only remove and block confirm, and those are not offered).
  static const relationActions = ['accept', 'reject', 'send', 'cancel'];

  Future<void> _command(String action, FriendRow row) async {
    final port = _port, reference = row.targetRef;
    if (port == null || reference == null || _busy) return;
    final current = _epoch;
    setState(() => _busy = true);
    FriendCommandResult result;
    try {
      result = await port.execute(action, reference);
    } on Object {
      result = const FriendCommandResult('unknown', error: 'outcomeUnknown');
    }
    if (!mounted || current != _epoch) return;
    // The reference is spent: the next opening reads again.
    setState(() {
      _busy = false;
      _social = null;
    });
    showFriendCommandOutcome(context, result, action);
  }

  List<StarBridgeMenuEntry> _entries(BuildContext context) {
    final strings = AppStrings.of(context);
    final conversation = widget.conversation, ref = conversation.ref;
    StarBridgeMenuEntry item(
      String id,
      String label,
      String group,
      VoidCallback? run,
    ) => StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('direct-menu-$id-$ref'),
      label: label,
      group: group,
      onActivate: run == null
          ? null
          : (source) => runStarBridgeSynchronousActivation<void>(source, run),
      child: Text(label),
    );
    StarBridgeMenuEntry copy(String id, String label, String value) =>
        item(id, label, 'info', () {
          unawaited(Clipboard.setData(ClipboardData(text: value)));
        });
    final avatar = conversation.avatar;
    final profile =
        widget.onViewProfile ??
        userProfileOpener(
          context,
          _target,
          avatarImageData: avatar != null && avatar.startsWith('data:image/')
              ? avatar
              : null,
        );
    final name = conversation.name.trim(), gameId = conversation.gameId.trim();
    final social = _social;
    return [
      item(
        'open',
        strings.text('avatar.sendMessage'),
        'primary',
        widget.onOpen,
      ),
      if (social != null &&
          social.relationship != 'self' &&
          social.targetRef != null)
        for (final action in relationActions)
          if (social.actions.contains(action))
            item(
              action,
              strings.text('friends.action.$action'),
              'primary',
              _busy ? null : () => unawaited(_command(action, social)),
            ),
      if (profile != null)
        item('profile', strings.text('friends.viewProfile'), 'info', profile),
      // A row without a callsign shows the game ID as its name: then only
      // the game ID item is offered, never a "callsign" that is not one.
      if (name.isNotEmpty && name != gameId)
        copy('copy-callsign', strings.text('friends.copyCallsign'), name),
      if (gameId.isNotEmpty)
        copy('copy-game-id', strings.text('friends.copyGameId'), gameId),
    ];
  }

  @override
  Widget build(BuildContext context) => NativeViewportMenu(
    builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
      contextMenu: true,
      closeOnWindowDeactivate: true,
      // The row keeps its avatar button as a separate reader node.
      mergeContextSemantics: false,
      semanticLabel: AppStrings.of(context).text('friends.moreActions'),
      onOpen: () {
        leaseOpen();
        unawaited(_read());
      },
      onClose: leaseClose,
      entries: _entries(context),
      builder: (context, controller, focus, toggle) => StarBridgeContextRegion(
        focusNode: focus,
        toggle: toggle,
        childOwnsFocus: true,
        child: widget.row(focus),
      ),
    ),
  );
}
