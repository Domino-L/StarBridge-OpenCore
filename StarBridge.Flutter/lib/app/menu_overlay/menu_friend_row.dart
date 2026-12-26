import '../../shared/relay_services.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_danger_confirm.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../features/common/last_online_days.dart';
import '../../features/common/social_identity_text.dart';
import '../localization/app_strings.dart';
import 'menu_avatar_actions.dart';
import 'menu_bridge_style.dart';
import 'menu_comms_panel.dart' show MenuInlineAvatar;
import 'menu_friends_controls.dart' show menuFriendActionLabel;
import 'menu_chrome_hint.dart';
import 'menu_friends_view.dart';
import 'menu_native_popup.dart';
import 'menu_overlay_locale.dart';

/// Only removing and blocking ask first (D118 甲), in a centred dialog with a
/// red action and focus on Cancel; the primary engine revalidates every run.
Future<void> runMenuFriendAction(
  BuildContext context, {
  required String action,
  required String key,
  required String name,
  required String gameId,
  required void Function(String action, String key, String value) onAction,
  InteractionSource? source,
}) async {
  final danger = action == 'remove' || action == 'block';
  if (danger) {
    final ink = MenuBridgeColors.of(context);
    final approved = await showStarBridgeDialog<bool>(
      context,
      source: source,
      useRootNavigator: false,
      autofocusFallback: false,
      builder: (dialogContext) => StarBridgeDangerConfirm(
        title: menuText(dialogContext, 'friends.confirmTitle.$action'),
        message: menuText(dialogContext, 'friends.confirm.$action'),
        actionLabel: menuText(dialogContext, 'friends.confirmAction.$action'),
        cancelLabel: menuText(dialogContext, 'menu.overlay.window.cancel'),
        target: SocialIdentityText(
          callsign: name,
          gameId: gameId,
          callsignStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
          gameIdColor: ink.muted,
          maxLines: 2,
        ),
      ),
    );
    if (approved != true || !context.mounted) return;
  }
  // The command keeps the source of the gesture that chose it.
  runStarBridgeSynchronousActivation(
    source ?? currentStarBridgeActivationSource,
    // Only the dialog's confirmation may send a dangerous command.
    () => onAction(danger ? 'confirm' : 'run', key, action),
  );
}

/// The popup row's status (暂离, 离线 3 天前, 游戏中 · 地点) never takes more
/// than this; the name and @ID get the rest of the row.
const double menuFriendStatusMaxWidth = 112;

/// One person in the friends panel (small window and game menu): avatar,
/// "呼号 @游戏ID", relation or presence, the row's own command result, inline
/// request buttons and a right-click menu (D119).
class MenuFriendRow extends StatelessWidget {
  const MenuFriendRow({
    required this.view,
    required this.row,
    this.request = false,
    this.onAction,
    this.onChat,
    this.onProfile,
    this.inWindow = false,
    this.compact,
    super.key,
  });

  final MenuFriendsView view;
  final MenuFriend row;
  final bool request;
  final void Function(String action, String key, String value)? onAction;
  final ValueChanged<String>? onChat;
  final ValueChanged<String>? onProfile;

  /// The friends small window closes its right-click menu when the window
  /// stops being active; inside the game overlay engine it stays off.
  final bool inWindow;

  /// Compact density shared with the small window; defaults to [inWindow].
  final bool? compact;
  bool get _compact => compact ?? inWindow;

  static const _inline = {'accept', 'reject', 'send', 'cancel', 'unblock'};
  static const _danger = {'remove', 'block'};

  String? get _relation => row.key == null ? null : view.relations[row.key];
  String get _gameId => view.gameIds[row.key] ?? '';
  bool get _commands =>
      onAction != null &&
      row.key != null &&
      !view.busy &&
      !view.requiresRefresh;

  /// The menus offer chat whenever the primary engine lists the key in
  /// chatKeys (it withholds them while busy or awaiting a refresh).
  bool get _chatOffered =>
      row.key != null && view.chatKeys.contains(row.key) && onChat != null;

  bool get _canChat =>
      row.key != null &&
      view.chatKeys.contains(row.key) &&
      onChat != null &&
      !view.busy &&
      !view.requiresRefresh;

  void _run(BuildContext context, String action, InteractionSource? source) =>
      unawaited(
        runMenuFriendAction(
          context,
          action: action,
          key: row.key!,
          name: row.name,
          gameId: _gameId,
          onAction: onAction!,
          source: source,
        ),
      );

  String _actionLabel(BuildContext context, String action) {
    final label = menuFriendActionLabel(context, action);
    return _danger.contains(action) ? '$label…' : label;
  }

  List<StarBridgeMenuEntry> _menu(BuildContext context) {
    final key = row.key;
    if (key == null) return const [];
    final allowed = _commands
        ? view.actions[key] ?? const <String>[]
        : const <String>[];
    StarBridgeMenuEntry command(String action) => StarBridgeMenuEntry(
      id: 'friend-$action-$key',
      controlKey: ValueKey('friend-$action-$key'),
      label: _actionLabel(context, action),
      tone: _danger.contains(action)
          ? StarBridgeMenuTone.danger
          : StarBridgeMenuTone.normal,
      group: _danger.contains(action) ? 'danger' : 'primary',
      onActivate: RelayService.friends.blocked
          ? null
          : (source) => _run(context, action, source),
      child: Text(_actionLabel(context, action)),
    );
    StarBridgeMenuEntry copy(String id, String label, String value) =>
        StarBridgeMenuEntry(
          id: '$id-$key',
          controlKey: ValueKey('$id-$key'),
          label: label,
          group: 'info',
          onActivate: (_) =>
              unawaited(Clipboard.setData(ClipboardData(text: value))),
          child: Text(label),
        );
    final message = menuText(context, 'menu.overlay.friends.message');
    final profile = menuText(context, 'menu.overlay.window.viewProfile');
    return [
      if (_chatOffered || view.notMigratedChatKeys.contains(key))
        StarBridgeMenuEntry(
          id: 'friend-chat-$key',
          controlKey: ValueKey('friend-chat-$key'),
          label: message,
          group: 'primary',
          onActivate: _chatOffered ? (_) => onChat!(key) : null,
          disabledReason: view.notMigratedChatKeys.contains(key)
              ? menuText(context, 'direct.menu.not_migrated')
              : null,
          child: Text(message),
        ),
      for (final action in const ['accept', 'reject', 'send', 'cancel'])
        if (allowed.contains(action)) command(action),
      if (allowed.contains('unblock')) command('unblock'),
      if (onProfile != null && !view.kept.contains(key))
        StarBridgeMenuEntry(
          id: 'friend-menu-profile-$key',
          controlKey: ValueKey('friend-menu-profile-$key'),
          label: profile,
          group: 'info',
          onActivate: (_) => onProfile!(key),
          child: Text(profile),
        ),
      if (row.name.trim().isNotEmpty)
        copy(
          'friend-menu-copy-callsign',
          menuText(context, 'friends.copyCallsign'),
          row.name.trim(),
        ),
      if (_gameId.trim().isNotEmpty)
        copy(
          'friend-menu-copy-game-id',
          menuText(context, 'friends.copyGameId'),
          _gameId.trim(),
        ),
      for (final action in _danger)
        if (allowed.contains(action)) command(action),
    ];
  }

  bool get _stale =>
      RelayService.presence.blocked || RelayService.friends.blocked;
  String _status(BuildContext context) {
    if (_stale && !request && (_relation == null || _relation == 'friend')) {
      return menuText(context, 'presence.unknown');
    }
    if (request) return menuText(context, 'menu.overlay.friends.requested');
    return switch (_relation) {
      'incoming' => menuText(context, 'menu.overlay.friends.requested'),
      'outgoing' => menuText(context, 'friends.relation.outgoing'),
      'blocked' => menuText(context, 'friends.relation.blocked'),
      'none' => menuText(context, 'friends.relation.none'),
      _ => switch (row.presence) {
        'inGame' => menuText(context, 'presence.inGame'),
        'online' => menuText(context, 'presence.online'),
        'away' => menuText(context, 'presence.away'),
        'offline' => offlineWithLastOnline(
          menuText(context, 'presence.offline'),
          view.lastOnlineDays[row.key],
          (Localizations.of<AppStrings>(context, AppStrings) ??
                  AppStrings.resolve(const Locale('zh', 'CN')))
              .locale,
        ),
        _ => menuText(context, 'presence.offline'),
      },
    };
  }

  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final friend = _relation == null || _relation == 'friend';
    // Presentation only: retain unknown in the source for privacy/event gates.
    final color = request || _relation == 'incoming'
        ? ink.amber
        : friend
        ? menuPresenceColor(
            _stale
                ? 'unknown'
                : row.presence == 'unknown'
                ? 'offline'
                : row.presence,
            context: context,
          )
        : ink.muted;
    final key = row.key;
    final allowed = _commands
        ? view.actions[key] ?? const <String>[]
        : const <String>[];
    final result = key == null ? null : view.results[key];
    final avatarActions = _menu(context)
        .where((entry) => !(entry.id as String).startsWith('friend-menu-copy'));
    // D573: a pending request at the top of the friends list keeps its
    // accept / reject on the row itself (one line, lighter list).
    // Search results (people not yet friends) do the same: 添加好友 on the
    // row, so the row and its left bar stay one line tall.
    final pendingInline =
        onAction != null &&
        (request && view.section == 'friends' ||
            view.section == 'search' && !_canChat);
    Widget inlineButtons() => Wrap(
      spacing: 4,
      children: [
        for (final action in allowed.where(_inline.contains))
          BridgeMenuAction(
            key: ValueKey('friend-inline-$action-$key'),
            label: menuFriendActionLabel(context, action),
            onPressed: RelayService.friends.blocked
                ? null
                : () =>
                      _run(context, action, currentStarBridgeActivationSource),
            padding: EdgeInsets.symmetric(
              horizontal: _compact ? 6 : 10,
              vertical: _compact ? 3 : 6,
            ),
            child: Container(
              // The positive command reads as a button, not a faint link.
              padding: action == 'send' || action == 'accept'
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
                  : EdgeInsets.zero,
              decoration: action == 'send' || action == 'accept'
                  ? BoxDecoration(
                      border: Border.all(
                        color: action == 'send' ? ink.blue : ink.green,
                      ),
                      borderRadius: BorderRadius.circular(3),
                    )
                  : null,
              child: Text(
                menuFriendActionLabel(context, action),
                style: TextStyle(
                  fontSize: 12,
                  color: switch (action) {
                    'accept' => ink.green,
                    'send' || 'unblock' => ink.blue,
                    _ => ink.muted,
                  },
                ),
              ),
            ),
          ),
      ],
    );
    final content = Container(
      key: ValueKey('friend-row-${key ?? row.name}'),
      // D573: the friends popup uses one-line 34 px rows; the game menu
      // keeps its two-line rows.
      margin: EdgeInsets.symmetric(vertical: _compact ? 1 : 3),
      // D1040 甲: presence is a dot on the avatar, not a bar down the side.
      padding: EdgeInsets.only(
        left: _compact ? 6 : 8,
        top: _compact ? 0 : 4,
        bottom: _compact ? 0 : 4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Let the name/status lay out at the actual width before stretching
          // the avatar hit area. IntrinsicHeight can underestimate wrapped text
          // at large text scales and impose a height that overflows the row.
          Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: _compact ? 24 : 40,
                child: MenuAvatarActions(
                  key: key == null ? null : ValueKey<String>(key),
                  identity: (view.scope, key),
                  name: row.name,
                  actions: [
                    for (final entry in avatarActions)
                      if (entry.id != 'friend-menu-profile-$key') entry,
                  ],
                  onProfile:
                      key == null ||
                          onProfile == null ||
                          view.kept.contains(key)
                      ? null
                      : () => onProfile!(key),
                  child: Center(
                    child: _compact
                        ? SizedBox.square(
                            dimension: 24,
                            child: FittedBox(
                              child: MenuInlineAvatar(
                                source: row.avatar,
                                name: row.name,
                              ),
                            ),
                          )
                        : MenuInlineAvatar(source: row.avatar, name: row.name),
                  ),
                ),
              ),
              Positioned(
                left: _compact ? 17 : 30,
                bottom: _compact ? 1 : 2,
                child: IgnorePointer(
                  child: Container(
                    key: ValueKey('friend-presence-${key ?? row.name}'),
                    width: _compact ? 8 : 10,
                    height: _compact ? 8 : 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                      border: Border.all(color: ink.window, width: 2),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(left: _compact ? 32 : 52),
                child: Row(
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: _compact ? 26 : 42,
                        ),
                        child: _contextual(
                          context,
                          (focus, toggle) => BridgeMenuAction(
                            key: ValueKey('friend-open-$key'),
                            focusNode: focus,
                            label: menuText(
                              context,
                              'menu.overlay.friends.moreActions',
                              {'name': row.name},
                            ),
                            onPressed: toggle,
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 4,
                            ),
                            child: Row(
                              children: [
                                if (_compact)
                                  Expanded(
                                    child: _oneLine(
                                      context,
                                      color,
                                      result,
                                      friend,
                                    ),
                                  )
                                else
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        SocialIdentityText(
                                          callsign: row.name,
                                          gameId: _gameId,
                                          callsignStyle: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                          ),
                                          gameIdColor: ink.muted,
                                        ),
                                        Wrap(
                                          key: ValueKey(
                                            'friend-shared-details-$key',
                                          ),
                                          spacing: 8,
                                          runSpacing: 2,
                                          children: [
                                            // A row kept in place shows only its result.
                                            if (!view.kept.contains(key))
                                              Text(
                                                _status(context),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: color,
                                                ),
                                              ),
                                            if (!request &&
                                                friend &&
                                                !_stale &&
                                                row.presence == 'inGame')
                                              for (final detail
                                                  in view.details[key]
                                                          ?.localized(
                                                            AppStrings.of(
                                                              context,
                                                            ),
                                                          ) ??
                                                      <String>[])
                                                Text(
                                                  detail,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: color,
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                          ],
                                        ),
                                        if (result != null)
                                          Padding(
                                            key: ValueKey('friend-result-$key'),
                                            padding: const EdgeInsets.only(
                                              top: 2,
                                            ),
                                            child: Text(
                                              result.error == null
                                                  ? menuText(
                                                      context,
                                                      'friends.done.${result.action}',
                                                    )
                                                  : menuText(
                                                      context,
                                                      'friends.${result.error}',
                                                    ),
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: result.error == null
                                                    ? ink.green
                                                    : ink.amber,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (pendingInline) inlineButtons(),
                  ],
                ),
              ),
            ],
          ),
          if (view.notAddable.contains(key))
            Padding(
              padding: const EdgeInsets.only(left: 48, top: 4),
              child: BridgeCaption(
                menuText(context, 'menu.overlay.friends.notAddableHere'),
              ),
            ),
          if (onAction != null &&
              (request || view.section != 'friends') &&
              !pendingInline)
            Padding(
              padding: const EdgeInsets.only(left: 48, top: 4),
              child: inlineButtons(),
            ),
        ],
      ),
    );
    return content;
  }

  /// The popup row (D573): name, then status and the first game detail on
  /// the same line; a command result replaces the status.
  Widget _oneLine(
    BuildContext context,
    Color color,
    ({String action, String? error})? result,
    bool friend,
  ) {
    final ink = MenuBridgeColors.of(context);
    final key = row.key;
    final details = !request && friend && !_stale && row.presence == 'inGame'
        ? view.details[key]?.localized(AppStrings.of(context)) ?? <String>[]
        : <String>[];
    final status = result != null
        ? (result.error == null
              ? menuText(context, 'friends.done.${result.action}')
              : menuText(context, 'friends.${result.error}'))
        : view.kept.contains(key)
        ? ''
        : [_status(context), ...details.take(1)].join(' · ');
    // The name takes every pixel the status does not need; the status keeps
    // its own width at the row end (capped, hover shows the rest). Two equal
    // Flexibles left half the row empty beside a short status.
    return Row(
      key: ValueKey('friend-shared-details-$key'),
      children: [
        Expanded(
          key: ValueKey('friend-identity-$key'),
          // A long callsign or game ID is cut on the row; hover shows both.
          child: MenuChromeHint(
            message: _gameId.isEmpty ? row.name : '${row.name} · $_gameId',
            excludeFromSemantics: true,
            child: SocialIdentityText(
              callsign: row.name,
              gameId: _gameId,
              callsignStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              gameIdColor: ink.muted,
            ),
          ),
        ),
        if (status.isNotEmpty) ...[
          const SizedBox(width: 8),
          ConstrainedBox(
            key: ValueKey('friend-status-$key'),
            constraints: const BoxConstraints(
              maxWidth: menuFriendStatusMaxWidth,
            ),
            // Review P2: every game detail stays reachable on hover.
            child: MenuChromeHint(
              message: result == null && details.length > 1
                  ? [_status(context), ...details].join(' · ')
                  : status,
              child: Text(
                status,
                key: result == null ? null : ValueKey('friend-result-$key'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: result == null
                      ? color
                      : result.error == null
                      ? ink.green
                      : ink.amber,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Name, ID and status share the same primary/secondary menu and return
  /// focus. The avatar and request buttons own their separate controls.
  Widget _contextual(
    BuildContext context,
    Widget Function(FocusNode? focus, VoidCallback? toggle) child,
  ) {
    final key = row.key;
    final entries = _menu(context);
    if (entries.isEmpty) return child(null, null);
    return MenuNativePopup(
      identity: (view.scope, key, 'context'),
      contextMenu: true,
      closeOnWindowDeactivate: inWindow,
      label: menuText(context, 'menu.overlay.friends.moreActions', {
        'name': row.name,
      }),
      style: const MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(280, 420)),
      ),
      entries: entries,
      builder: (context, controller, focus, toggle) => StarBridgeContextRegion(
        focusNode: focus,
        toggle: toggle,
        childOwnsFocus: true,
        child: child(focus, () => toggle(currentStarBridgeActivationSource)),
      ),
    );
  }
}
