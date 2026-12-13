import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_danger_confirm.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../features/common/social_identity_text.dart';
import 'menu_bridge_style.dart';
import 'menu_friends_controls.dart' show menuFriendActionLabel;
import 'menu_native_popup.dart';
import 'menu_overlay_locale.dart';
import 'menu_profile_social.dart';

/// D117 part 2: friend commands on a visitor profile window in the game menu
/// (D156–D158 甲 as the default: no room invite, no RSI page). The window
/// knows command names only; [onCommand] goes to the primary engine, which
/// revalidates every command. Remove and block ask first in the same dialog
/// as the friends panel, and only that dialog sends 'confirm'.
class MenuProfileVisitorActions extends StatefulWidget {
  const MenuProfileVisitorActions({
    required this.window,
    required this.social,
    required this.callsign,
    required this.gameHandle,
    required this.onCommand,
    this.onMessage,
    this.onOpenRsi,
    this.onRefresh,
    this.answerLimit = const Duration(seconds: 20),
    super.key,
  });

  final String window;
  final MenuProfileSocial social;
  final String callsign, gameHandle;
  final void Function(String mode, String command) onCommand;

  /// D156 甲: opens the game menu's chat with this person (primary engine
  /// resolves the chat from the window's relationship row).
  final VoidCallback? onMessage;

  /// D163 甲: opens this citizen's RSI page in the game menu's own browser
  /// (the overlay line's `openRsiCitizen`; null in safe mode or without the
  /// browser tool). Takes the handle only; the address is built there.
  final Future<bool> Function(String handle)? onOpenRsi;

  /// Reads the window again after a command that got no answer in time.
  final VoidCallback? onRefresh;

  /// D117 R1 P1-4: how long a sent command may wait for its result.
  final Duration answerLimit;

  @override
  State<MenuProfileVisitorActions> createState() =>
      _MenuProfileVisitorActionsState();
}

class _MenuProfileVisitorActionsState extends State<MenuProfileVisitorActions> {
  static const _inline = ['accept', 'reject', 'send', 'cancel'];
  static const _menu = ['unblock', 'remove', 'block'];

  /// The result sequence seen when a command was sent: the buttons stay
  /// disabled until the primary engine answers with a newer one.
  int? _sentAt;

  /// D117 R2 P1: the result sequence the last command waits to pass. It
  /// outlives the answer limit, so a late result still replaces "unknown".
  int? _waitFrom;
  Timer? _answerTimer;
  bool _unknown = false;

  /// D117 R2 P2: "message" clicks the window has already explained, and
  /// whether the newest one is still on screen (until "message" is usable).
  late int _missSeen;
  bool _missShown = false;

  @override
  void initState() {
    super.initState();
    _missSeen = widget.social.chatMissed;
  }

  /// D117 R1 P1-3: the open remove/block question, retired with the window
  /// (account revoked, window closed or another window in this place).
  StarBridgeDialogRoute<bool>? _confirm;

  int get _seq => widget.social.result?.seq ?? 0;
  bool get _busy => widget.social.busy || _sentAt != null;

  void _settled() {
    _sentAt = null;
    _answerTimer?.cancel();
    _answerTimer = null;
  }

  void _retireConfirm() {
    final route = _confirm;
    _confirm = null;
    retireStarBridgeDialog(route);
  }

  @override
  void dispose() {
    _answerTimer?.cancel();
    _retireConfirm();
    super.dispose();
  }

  String get _handle =>
      widget.gameHandle.trim().replaceFirst(RegExp(r'^@'), '');

  @override
  void didUpdateWidget(covariant MenuProfileVisitorActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.window != widget.window) {
      _retireConfirm();
      _settled();
      _unknown = false;
      _waitFrom = null;
    } else if (_waitFrom != null && _seq > _waitFrom!) {
      _settled();
      _unknown = false;
      _waitFrom = null;
    }
    if (oldWidget.window != widget.window) {
      _missSeen = widget.social.chatMissed;
      _missShown = false;
    } else {
      if (widget.social.chatMissed > _missSeen) {
        _missSeen = widget.social.chatMissed;
        _missShown = true;
      }
      // The notice says "try again in a moment": it belongs to the re-read
      // (the primary engine marks it busy). Once that ends it goes, whatever
      // the relationship became; a failed read has its own line.
      if (!widget.social.busy) _missShown = false;
    }
  }

  Future<void> _run(String command) async {
    if (_busy) return;
    final before = _seq, window = widget.window;
    final danger = menuProfileCommandNeedsConfirm(command);
    final source = currentStarBridgeActivationSource;
    if (danger) {
      final ink = MenuBridgeColors.of(context);
      StarBridgeDialogRoute<bool>? route;
      bool? approved;
      try {
        approved = await showStarBridgeDialog<bool>(
          context,
          source: source,
          useRootNavigator: false,
          autofocusFallback: false,
          onRouteCreated: (created) => _confirm = route = created,
          builder: (dialogContext) => StarBridgeDangerConfirm(
            title: menuText(dialogContext, 'friends.confirmTitle.$command'),
            message: menuText(dialogContext, 'friends.confirm.$command'),
            actionLabel: menuText(
              dialogContext,
              'friends.confirmAction.$command',
            ),
            cancelLabel: menuText(dialogContext, 'menu.overlay.window.cancel'),
            target: SocialIdentityText(
              callsign: widget.callsign.isEmpty ? _handle : widget.callsign,
              gameId: _handle,
              callsignStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              gameIdColor: ink.muted,
              maxLines: 2,
            ),
          ),
        );
      } finally {
        if (identical(_confirm, route)) _confirm = null;
      }
      if (approved != true) return;
    }
    if (!mounted || widget.window != window || _busy || _seq != before) return;
    // Only the dialog's confirmation sends a dangerous command.
    runStarBridgeSynchronousActivation(source, () {
      setState(() {
        _sentAt = before;
        _waitFrom = before;
        _unknown = false;
      });
      _answerTimer = Timer(widget.answerLimit, _noAnswer);
      widget.onCommand(danger ? 'confirm' : 'run', command);
    });
  }

  /// D117 R1 P1-4: no answer in time. Say the result is unknown, read the
  /// window again and allow commands; nothing is sent again by itself.
  void _noAnswer() {
    if (!mounted || _sentAt == null) return;
    setState(() {
      _settled();
      _unknown = true;
    });
    widget.onRefresh?.call();
  }

  String _resultText(MenuProfileFriendResult result) {
    if (result.status == 'accepted') {
      return menuText(context, 'friends.success.${result.command}');
    }
    final key = 'friends.${result.error ?? 'rejected'}';
    final text = menuText(context, key);
    return text == key ? menuText(context, 'friends.rejected') : text;
  }

  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final actions = widget.social.actions;
    final result = widget.social.result;
    Widget button(String command) {
      final label = menuFriendActionLabel(context, command);
      return BridgeMenuAction(
        key: ValueKey('menu-profile-friend-$command'),
        label: label,
        onPressed: _busy ? null : () => unawaited(_run(command)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: switch (command) {
              'accept' => ink.green,
              'send' => ink.blue,
              _ => ink.muted,
            },
          ),
        ),
      );
    }

    StarBridgeMenuEntry entry(
      String id,
      String label,
      VoidCallback? activate, {
      bool danger = false,
      Object group = 'info',
    }) => StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('menu-profile-$id'),
      label: label,
      group: group,
      tone: danger ? StarBridgeMenuTone.danger : StarBridgeMenuTone.normal,
      onActivate: activate == null ? null : (_) => activate(),
      child: Text(label),
    );

    final entries = [
      if (widget.callsign.trim().isNotEmpty)
        entry(
          'copy-callsign',
          menuText(context, 'friends.copyCallsign'),
          () => unawaited(
            Clipboard.setData(ClipboardData(text: widget.callsign.trim())),
          ),
        ),
      if (_handle.isNotEmpty)
        entry(
          'copy-game-id',
          menuText(context, 'friends.copyGameId'),
          () => unawaited(Clipboard.setData(ClipboardData(text: _handle))),
        ),
      // D163 甲: not a friend command; it stays usable while one runs.
      if (_handle.isNotEmpty && widget.onOpenRsi != null)
        entry(
          'rsi',
          menuText(context, 'profile.visitor.actions.rsi'),
          () => unawaited(widget.onOpenRsi!(_handle)),
        ),
      for (final command in _menu)
        if (actions.contains(command))
          entry(
            'friend-$command',
            menuProfileCommandNeedsConfirm(command)
                ? '${menuFriendActionLabel(context, command)}…'
                : menuFriendActionLabel(context, command),
            _busy ? null : () => unawaited(_run(command)),
            danger: menuProfileCommandNeedsConfirm(command),
            group: 'friend',
          ),
    ];

    return Column(
      key: const ValueKey('menu-profile-visitor-actions'),
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          alignment: WrapAlignment.end,
          children: [
            // Review 12-03 P2-1: an unknown relationship greys these with
            // the reason below, never hides them.
            if (widget.social.relationship == 'unknown')
              for (final (id, key) in const [
                ('message', 'menu.overlay.friends.message'),
                ('send', 'friends.action.send'),
              ])
                BridgeMenuAction(
                  key: ValueKey('menu-profile-unknown-$id'),
                  label: menuText(context, key),
                  onPressed: null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    menuText(context, key),
                    style: TextStyle(fontSize: 12, color: ink.muted),
                  ),
                ),
            if (widget.onMessage != null &&
                widget.social.chat &&
                widget.social.relationship != 'blocked')
              BridgeMenuAction(
                key: const ValueKey('menu-profile-message'),
                label: menuText(context, 'menu.overlay.friends.message'),
                onPressed: widget.onMessage,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Text(
                  menuText(context, 'menu.overlay.friends.message'),
                  style: TextStyle(fontSize: 12, color: ink.blue),
                ),
              ),
            for (final command in _inline)
              if (actions.contains(command)) button(command),
            if (entries.isNotEmpty)
              MenuNativePopup(
                identity: ('menu-profile-more', widget.window),
                label: menuText(context, 'friends.moreActions'),
                entries: entries,
                builder: (context, controller, focus, toggle) =>
                    BridgeMenuAction(
                      key: const ValueKey('menu-profile-more'),
                      focusNode: focus,
                      label: menuText(context, 'friends.moreActions'),
                      onPressed: () =>
                          toggle(currentStarBridgeActivationSource),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text('⋯', style: TextStyle(color: ink.muted)),
                    ),
              ),
          ],
        ),
        if (_missShown)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              menuText(context, 'profile.visitor.actions.chatMissed'),
              key: const ValueKey('menu-profile-chat-missed'),
              style: TextStyle(fontSize: 12, color: ink.amber),
            ),
          ),
        if (widget.social.reading &&
            !widget.social.failed &&
            !widget.social.missing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              menuText(context, 'profile.visitor.actions.socialLoading'),
              key: const ValueKey('menu-profile-social-loading'),
              style: TextStyle(fontSize: 12, color: ink.muted),
            ),
          ),
        if (widget.social.failed || widget.social.missing)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(
              spacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  menuText(
                    context,
                    widget.social.failed
                        ? 'profile.visitor.actions.socialFailed'
                        : 'profile.visitor.actions.socialMissing',
                  ),
                  key: const ValueKey('menu-profile-social-failed'),
                  style: TextStyle(fontSize: 12, color: ink.amber),
                ),
                if (widget.onRefresh != null)
                  BridgeMenuAction(
                    key: const ValueKey('menu-profile-social-retry'),
                    label: menuText(context, 'profile.visitor.actions.retry'),
                    onPressed: widget.onRefresh,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    child: Text(
                      menuText(context, 'profile.visitor.actions.retry'),
                      style: TextStyle(fontSize: 12, color: ink.blue),
                    ),
                  ),
              ],
            ),
          ),
        if (_unknown)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              menuText(context, 'friends.outcomeUnknown'),
              key: const ValueKey('menu-profile-friend-unknown'),
              style: TextStyle(fontSize: 12, color: ink.amber),
            ),
          )
        else if (result != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _resultText(result),
              key: const ValueKey('menu-profile-friend-result'),
              style: TextStyle(
                fontSize: 12,
                color: result.status == 'accepted' ? ink.green : ink.amber,
              ),
            ),
          ),
      ],
    );
  }
}
