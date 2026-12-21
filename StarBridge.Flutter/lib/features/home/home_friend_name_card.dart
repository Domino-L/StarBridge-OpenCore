import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/chat_window_entry.dart';
import '../../app/shell/chrome/presence_color.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_open_requests.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/styles/daily_sign_palette.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_live_data.dart';

/// A friend beside today's sign in 社交 (D936): the avatar with the name,
/// the game handle and presence to its right; what they play below; the
/// button bottom left and their sign, when shared, bottom right (D935).
///
/// D945: the card is one Tab stop with a focus ring and opens the chat; the
/// avatar and name open the app's avatar menu, as a right-click anywhere on
/// the card (or the menu key) does.
class HomeFriendNameCard extends StatefulWidget {
  const HomeFriendNameCard({
    required this.friend,
    this.compact = false,
    this.invite,
    super.key,
  });

  final HomeFriend friend;
  final bool compact;

  /// Set while you host a room and may invite: the button invites instead
  /// of opening the conversation.
  final VoidCallback? invite;

  @override
  State<HomeFriendNameCard> createState() => _HomeFriendNameCardState();
}

class _HomeFriendNameCardState extends State<HomeFriendNameCard> {
  final _menu = StarBridgeMenuOpenRequests();
  // Watches the whole card: the card itself, or (without a chat) the avatar
  // menu, is its one Tab stop, and either shows the ring.
  final _focus = FocusNode(canRequestFocus: false, skipTraversal: true);
  bool _ring = false;

  // Keyboard focus only, as the buttons: focus handed back after a click
  // paints no frame.
  void _syncRing() {
    final ring = _focus.hasFocus && KeyboardModality.showsFocus;
    if (ring != _ring && mounted) setState(() => _ring = ring);
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_syncRing);
    KeyboardModality.listenable.addListener(_syncRing);
  }

  @override
  void dispose() {
    KeyboardModality.listenable.removeListener(_syncRing);
    _focus.dispose();
    _menu.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final friend = widget.friend, compact = widget.compact;
    final invite = widget.invite;
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final (label, presenceKey) = switch (friend.presence) {
      HomeFriendPresence.inGame => ('home.social.inGame', 'presence.inGame'),
      HomeFriendPresence.online => ('home.social.online', 'presence.online'),
      HomeFriendPresence.away => ('home.social.away', 'presence.away'),
    };
    final details = friend.presence == HomeFriendPresence.inGame
        ? friend.details?.call(context)
        : null;
    final message = friend.message;
    // Every friend keeps the button (D931): when no message can be sent it
    // stays grey and names the reason, as the avatar menu does.
    final chatOff = ChatWindowScope.disabledReason(context);
    final notMigrated = invite == null && chatOff == null && message == null;
    final reason = invite != null
        ? null
        : chatOff ??
              (notMigrated ? strings.text('direct.menu.not_migrated') : null);
    final openChat = message != null && chatOff == null
        ? () => message(context)
        : null;
    final identity = friend.identity;
    final handle = friend.gameId;
    final sign = friend.sign;
    final secondary = TextStyle(
      fontSize: 12,
      height: 1.3,
      color: colors.textSecondary,
    );
    Widget button = StarBridgeActionButton(
      controlKey: Key('home-friend-action-${friend.id}'),
      minHeight: compact ? context.tokens.density.compactControlHeight : null,
      onActivate: reason != null
          ? null
          : (_) => invite != null ? invite() : message!(context),
      child: Text(
        reason ??
            strings.text(
              invite != null ? 'home.social.invite' : 'home.social.message',
            ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    if (notMigrated) {
      button = StarBridgeTooltip(
        message: strings.text('direct.identity.whyBody'),
        child: button,
      );
    }
    // The card already opens the chat; only 邀请 is a second Tab stop.
    if (invite == null) button = ExcludeFocusTraversal(child: button);
    Widget header = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        friend.avatar(context, compact ? 40 : 48),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                friend.name,
                key: Key('home-friend-name-${friend.id}'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 14 : 15,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              if (handle != null && handle != friend.name)
                Text(
                  handle,
                  key: Key('home-friend-game-id-${friend.id}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: secondary,
                ),
              const SizedBox(height: 3),
              Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: presenceColor(colors, presenceKey),
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(dimension: 7),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      strings.text(label),
                      key: Key('home-friend-presence-${friend.id}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: secondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    if (identity != null) {
      header = identity(context, header, _menu);
      // The card is the Tab stop when it opens a chat; otherwise the menu is.
      if (openChat != null) header = ExcludeFocusTraversal(child: header);
    }
    final content = Padding(
      padding: EdgeInsets.all(compact ? 12 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (details != null) ...[
            SizedBox(height: compact ? 6 : 10),
            if (details.server case final server?)
              Text(
                server,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: secondary.copyWith(
                  color: details.sameServer ? colors.info : null,
                  fontWeight: details.sameServer
                      ? FontWeight.w700
                      : FontWeight.w400,
                ),
              ),
            if (details.ship case final ship?)
              _detail(
                strings.text('home.friend.ship'),
                ship,
                secondary,
                colors,
              ),
            if (details.location case final location?)
              _detail(
                strings.text('home.friend.location'),
                location,
                secondary,
                colors,
              ),
          ],
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Align(alignment: Alignment.bottomLeft, child: button),
              ),
              if (sign != null) ...[
                const SizedBox(width: 8),
                HomeFriendSignSlip(
                  sign,
                  key: Key('home-friend-sign-${friend.id}'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
    Widget card = SizedBox.expand(child: content);
    if (openChat != null) {
      card = CallbackShortcuts(
        bindings: {
          if (identity != null) ...{
            const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
                _menu.open(InteractionSource.keyboard),
            const SingleActivator(LogicalKeyboardKey.f10, shift: true): () =>
                _menu.open(InteractionSource.keyboard),
          },
        },
        child: StarBridgeActionRow(
          controlKey: Key('home-friend-card-${friend.id}'),
          baseRadius: 5,
          inheritContentStyle: true,
          semanticLabel: friend.name,
          onActivate: (_, _) => openChat(),
          child: card,
        ),
      );
    }
    // The same blue frame as a focused button, on the card's own edge.
    card = DecoratedBox(
      key: Key('home-friend-focus-${friend.id}'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(5),
        border: _ring
            ? Border.all(
                color: colors.focusRing,
                width: context.tokens.stroke.focusWidth,
              )
            : null,
      ),
      child: card,
    );
    card = Focus(focusNode: _focus, child: card);
    if (identity == null) return card;
    // Opaque, so a right-click on the card's empty space is caught too.
    return StarBridgeContextClaim(
      onSecondary: () => _menu.open(InteractionSource.pointer),
      child: ColoredBox(color: Colors.transparent, child: card),
    );
  }

  Text _detail(
    String label,
    String value,
    TextStyle style,
    ColorTokens colors,
  ) => Text.rich(
    TextSpan(
      text: '$label  ',
      children: [
        TextSpan(
          text: value,
          style: TextStyle(color: colors.textPrimary),
        ),
      ],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: style,
  );
}

/// A friend's sign as a small upright slip: the rarity's colour on its top
/// edge, the fortune written down its face (D935).
class HomeFriendSignSlip extends StatelessWidget {
  const HomeFriendSignSlip(this.sign, {super.key});

  final HomeFriendSign sign;

  @override
  Widget build(BuildContext context) {
    final color = DailySignPalette.rarity(sign.rarity);
    final text = AppStrings.of(context)
        .text('home.friend.sign')
        .replaceFirst('{fortune}', sign.fortune)
        .replaceFirst('{rarity}', sign.rarityName);
    return StarBridgeTooltip(
      message: text,
      child: Semantics(
        label: text,
        excludeSemantics: true,
        child: Container(
          width: 26,
          height: 44,
          alignment: Alignment.center,
          padding: const EdgeInsets.only(top: 2),
          decoration: BoxDecoration(
            color: DailySignPalette.rail,
            borderRadius: BorderRadius.circular(3),
            border: Border(top: BorderSide(color: color, width: 4)),
            boxShadow: [
              BoxShadow(color: color.withValues(alpha: .25), blurRadius: 6),
            ],
          ),
          child: Text(
            sign.fortune.characters.take(2).join('\n'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12,
              height: 1.05,
              fontWeight: FontWeight.w800,
              color: DailySignPalette.text,
            ),
          ),
        ),
      ),
    );
  }
}
