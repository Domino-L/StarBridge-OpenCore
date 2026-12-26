import 'package:flutter/material.dart';

import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/clock_field.dart';
import 'chat_avatar.dart';
import '../common/user_avatar_menu.dart';
import '../common/chat_bubble_layers.dart';
import '../common/chat_bubble_motion.dart';
import '../common/chat_bubble_sender_offset.dart';
import '../common/chat_bubble_sides.dart';
import '../common/chat_bubble_skin.dart';
import '../common/chat_bubble_skin_source.dart';
import '../common/chat_bubble_sky.dart';
import '../common/organization_holo.dart';

/// Shared private/room chat structure. Routing, ownership and permissions are
/// supplied by each account-scoped module, never guessed from display names.
class ChatMessageBubble extends StatelessWidget {
  const ChatMessageBubble({
    super.key,
    required this.incoming,
    required this.sender,
    required this.time,
    required this.child,
    this.avatar,
    this.allowProfileUrl = false,
    this.avatarWidget,
    this.userTarget,
    this.linkSelfName = false,
    this.compact = false,
    this.onViewProfile,
    this.profileDisabledReason,
    this.privateConversation = false,
    this.timeLabel,
    this.sideAlert,
    this.senderExtra,
    this.continued = false,
    this.skin,
    this.motionId,
    this.sentAt,
    this.unconfirmed = false,
    this.legacyLayout = false,
    this.bodyOnly = false,
  });

  /// A follow-up from the same sender within the group window. The bubble
  /// sits just below the previous one and leaves the avatar slot empty.
  final bool continued;
  final ChatBubbleSkin? skin;
  final Object? motionId;
  final DateTime? sentAt;
  final bool unconfirmed;

  /// Retains the game menu's existing presentation.
  final bool legacyLayout;

  /// Paint just the message for surfaces with their own metadata and layout.
  final bool bodyOnly;

  /// On organization (holo) surfaces only: shown after the sender's name,
  /// for example the role tag.
  final Widget? senderExtra;

  /// Replaces the time text (A2: a clock while sending, a failure and retry).
  final Widget? timeLabel;

  /// Shown beside an outgoing bubble (A2: the failed-send alert).
  final Widget? sideAlert;
  final bool incoming, allowProfileUrl;
  final String sender, time;
  final String? avatar;
  final Widget child;
  final Widget? avatarWidget;
  final UserTarget? userTarget;
  final bool linkSelfName;
  final bool compact;
  final VoidCallback? onViewProfile;
  final String? profileDisabledReason;
  final bool privateConversation;

  ChatBubbleSkin _pick(ChatBubbleSkin chosen, Duration? offset) {
    if (chosen.timed case final timed?) {
      final at = sentAt;
      return at == null
          ? chosen
          : timed(at, offset ?? at.toLocal().timeZoneOffset, incoming);
    }
    // D452: only seeded drawings need to hash the message id.
    final seeded = chosen.seeded;
    if (seeded == null) return chosen;
    final seed = _seed;
    return seed == null ? chosen : seeded(seed);
  }

  Widget _time(
    BuildContext context,
    Widget label,
    Duration? offset,
    Color color,
  ) {
    final at = sentAt;
    if (legacyLayout ||
        compact ||
        offset == null ||
        at == null ||
        offset == at.toLocal().timeZoneOffset) {
      return label;
    }
    final clock = skySenderClock(at, offset);
    return StarBridgeTooltip(
      message: AppStrings.of(context)
          .text('chat.senderLocalTime')
          .replaceAll('{time}', clockText(clock.hour * 60 + clock.minute)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: label),
          const SizedBox(width: 4),
          StarBridgeIcon(
            StarBridgeIconSemantic.localTime,
            size: 12,
            color: color,
          ),
        ],
      ),
    );
  }

  /// A stable per-message seed: from the message id, else its send time.
  int? get _seed {
    final id =
        motionId?.toString() ?? sentAt?.microsecondsSinceEpoch.toString();
    if (id == null) return null;
    var hash = 0x811c9dc5;
    for (final unit in id.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }

  bool _customOutline(ChatBubbleSkin item) =>
      item.cornerCut > 0 || item.shape != null || item.paintPlate != null;

  /// D394: the menu draws the resolved plate and accents without motion.
  Widget _legacySkinned(ChatBubbleSkin? item, Widget bubble) {
    if (item == null) return bubble;
    if (item.motion?.layers != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: layeredBubble(item, incoming, true, bubble, legacy: true),
      );
    }
    final decoration = item.decoration(mine: !incoming, first: true);
    final corners = decoration.borderRadius! as BorderRadius;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: CustomPaint(
        painter: _customOutline(item)
            ? _BubbleOutline(
                corners,
                item.cornerCut,
                decoration,
                item.shape,
                item.paintPlate,
              )
            : null,
        foregroundPainter: item.paintAccent == null
            ? null
            : _StaticBubbleAccent(
                corners,
                item.cornerCut,
                item.paintAccent!,
                item.shape,
              ),
        child: bubble,
      ),
    );
  }

  /// D554/D565: the sender's name opens the same profile as the avatar.
  /// A caller-supplied avatar keeps the name plain unless a disabled profile
  /// reason is supplied for it.
  Widget _senderLink(Widget name) =>
      profileDisabledReason == null &&
          (avatarWidget != null ||
              (incoming
                  ? userTarget == null && onViewProfile == null
                  : !linkSelfName))
      ? name
      : UserAvatarMenu(
          hoverName: true,
          key: const ValueKey('chat-sender-name-link'),
          name: sender,
          isSelf: !incoming,
          target: userTarget,
          onViewProfile: onViewProfile,
          profileDisabledReason: profileDisabledReason,
          child: name,
        );

  @override
  Widget build(BuildContext context) {
    final portrait = Padding(
      padding: EdgeInsets.only(
        top: 6,
        right: incoming ? 8 : 0,
        left: incoming ? 0 : 8,
      ),
      child:
          avatarWidget ??
          ChatAvatar(
            onViewProfile: onViewProfile,
            label: sender,
            isSelf: !incoming,
            target: userTarget,
            source: avatar,
            allowProfileUrl: allowProfileUrl,
          ),
    );
    final holo = OrganizationHolo.of(context);
    final chosen = legacyLayout && holo
        ? ChatBubbleSkin.standard(context)
        : legacyLayout
        ? skin
        : skin ?? ChatBubbleSkin.of(context);
    final offsets = incoming && sentAt != null
        ? ChatBubbleSenderOffset.of(context)
        : null;
    final picked = chosen == null ? null : _pick(chosen, offsets?.sky);
    // D392: mirror and weaken the fully resolved incoming skin once.
    final resolved = incoming ? picked?.forOther() : picked;
    if (holo || !legacyLayout) {
      final tokens = context.tokens;
      final text = Theme.of(context).textTheme;
      final avatarSlot = Padding(
        padding: EdgeInsets.only(
          top: 2,
          right: incoming ? 14 : 0,
          left: incoming ? 0 : 14,
        ),
        child: portrait.child,
      );
      final skin = resolved!;
      final mine = !incoming;
      // D543: lift organization surfaces' default grey to secondary grey.
      final timeColor = holo && skin.timeColor == tokens.colors.textDisabled
          ? tokens.colors.textSecondary
          : skin.timeColor;
      final timestamp = Text(
        time,
        style: text.bodySmall?.copyWith(
          fontSize: 11,
          fontFamily: tokens.typography.monoFamily,
          color: timeColor,
        ),
      );
      // D543: reserve exactly the server timestamp's line box even with
      // scaled text or a different mono font. Failure actions may wrap.
      final timeText =
          holo && unconfirmed && sideAlert == null && timeLabel != null
          ? Stack(
              children: [
                ExcludeSemantics(child: Opacity(opacity: 0, child: timestamp)),
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: timeLabel,
                  ),
                ),
              ],
            )
          : timeLabel ?? timestamp;
      final decoration = skin.decoration(mine: mine, first: !continued);
      final corners = decoration.borderRadius! as BorderRadius;
      final customOutline = _customOutline(skin);
      final body = skin.motion?.layers != null
          ? LayeredBody(skin.motion!.layers!, child, incoming)
          : child;
      Widget bubble = Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: skin.padding,
        decoration: customOutline ? null : decoration,
        // The bubble hugs its text (time tucked in the bottom corner).
        child: bodyOnly
            ? body
            : IntrinsicWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    body,
                    const SizedBox(height: 2),
                    // D392: on another person's item skin the time sits bottom left.
                    Align(
                      alignment: incoming && skin.hasSides
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: _time(context, timeText, offsets?.zone, timeColor),
                    ),
                  ],
                ),
              ),
      );
      if (skin.motion?.layers != null) {
        bubble = layeredBubble(skin, incoming, !continued, bubble);
      } else if (customOutline) {
        bubble = CustomPaint(
          painter: _BubbleOutline(
            corners,
            skin.cornerCut,
            decoration,
            skin.shape,
            skin.paintPlate,
          ),
          child: bubble,
        );
      }
      final motion = skin.motion;
      if (motion != null) {
        final source = ChatBubbleSkinSourceScope.maybeOf(context);
        final id = motionId;
        bubble = ChatBubbleMotion(
          description: motion,
          sentAt: sentAt,
          unconfirmed: unconfirmed,
          claimEntrance: source == null || id == null
              ? null
              : () => source.claimEntrance(id),
          claimSlot: source?.claimEntranceSlot,
          borderRadius: corners,
          paintAccent: skin.paintAccent,
          cornerCut: skin.cornerCut,
          shape: skin.shape,
          child: bubble,
        );
      } else if (skin.paintAccent case final accent?) {
        bubble = CustomPaint(
          foregroundPainter: _StaticBubbleAccent(
            corners,
            skin.cornerCut,
            accent,
            skin.shape,
          ),
          child: bubble,
        );
      }
      if (bodyOnly) return bubble;
      return Padding(
        padding: EdgeInsets.only(top: continued ? 2 : 10, bottom: 0),
        child: Row(
          mainAxisAlignment: incoming
              ? MainAxisAlignment.start
              : MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (incoming && (holo || !compact))
              continued ? const SizedBox(width: 50) : avatarSlot
            else if (!incoming && holo)
              const SizedBox(width: 96),
            Flexible(
              child: Column(
                crossAxisAlignment: incoming
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.end,
                children: [
                  if (!continued && (incoming || !holo && !privateConversation))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4, left: 2),
                      child: Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _senderLink(
                            Text(
                              sender,
                              style: text.labelLarge?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          ?senderExtra,
                        ],
                      ),
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      if (!incoming) ?sideAlert,
                      Flexible(child: bubble),
                      if (incoming) ?sideAlert,
                    ],
                  ),
                ],
              ),
            ),
            // Your own avatar on the right (D203); no name line for yourself.
            if (!incoming && (holo || !compact))
              continued ? const SizedBox(width: 50) : avatarSlot,
          ],
        ),
      );
    }
    // Keep the painter's reserved strip above the text even at rest.
    final legacyPadding =
        resolved?.legacyPadding ??
        (chosen?.timed != null ? resolved?.padding : null);
    return Align(
      alignment: incoming ? Alignment.centerLeft : Alignment.centerRight,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (incoming && !compact) portrait,
          if (!incoming && sideAlert != null)
            Padding(
              padding: const EdgeInsets.only(top: 14, right: 6),
              child: sideAlert,
            ),
          Flexible(
            child: _legacySkinned(
              resolved,
              Container(
                constraints: const BoxConstraints(maxWidth: 580),
                margin: resolved != null
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(vertical: 6),
                padding: legacyPadding ?? EdgeInsets.all(compact ? 8 : 12),
                decoration: resolved != null
                    ? _customOutline(resolved)
                          ? null
                          : resolved.decoration(mine: !incoming, first: true)
                    : BoxDecoration(
                        color: incoming
                            ? context.tokens.surfaces.panel.fill
                            : privateConversation
                            ? Color.alphaBlend(
                                context.tokens.colors.accent.withValues(
                                  alpha: .14,
                                ),
                                context.tokens.surfaces.raised.fill,
                              )
                            : context.tokens.surfaces.raised.fill,
                        border: Border.all(
                          color: context.tokens.surfaces.panel.border,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                child: _legacyContent(context),
              ),
            ),
          ),
          if (!incoming && !compact) portrait,
        ],
      ),
    );
  }

  Widget _legacyContent(BuildContext context) {
    final header = Text(
      timeLabel != null
          ? sender
          : privateConversation
          ? time
          : '$sender · $time',
      style: Theme.of(context).textTheme.bodySmall,
    );
    if (timeLabel == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [header, const SizedBox(height: 4), child],
      );
    }
    return IntrinsicWidth(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerRight, child: header),
          const SizedBox(height: 4),
          child,
          const SizedBox(height: 2),
          Align(alignment: Alignment.centerRight, child: timeLabel),
        ],
      ),
    );
  }
}

class _BubbleOutline extends CustomPainter {
  const _BubbleOutline(
    this.corners,
    this.cut,
    this.decoration,
    this.shape, [
    this.plate,
  ]);

  final BorderRadius corners;
  final double cut;
  final BoxDecoration decoration;
  final ChatBubbleShape? shape;
  final ChatBubbleAccent? plate;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide <= 1) return;
    final outline = corners.toRRect((Offset.zero & size).deflate(.5));
    final path = shape?.call(outline) ?? chatBubbleOutline(outline, cut);
    for (final shadow in decoration.boxShadow ?? const <BoxShadow>[]) {
      final halo = outline.inflate(shadow.spreadRadius).shift(shadow.offset);
      canvas.drawPath(
        shape?.call(halo) ?? chatBubbleOutline(halo, cut),
        Paint()
          ..color = shadow.color
          ..maskFilter = MaskFilter.blur(shadow.blurStyle, shadow.blurSigma),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = decoration.color!
        ..shader = decoration.gradient?.createShader(outline.outerRect),
    );
    if (plate case final texture?) {
      canvas
        ..save()
        ..clipPath(path);
      texture(canvas, outline, 1);
      canvas.restore();
    }
    canvas.drawPath(path, (decoration.border! as Border).top.toPaint());
  }

  @override
  bool shouldRepaint(_BubbleOutline old) =>
      old.corners != corners ||
      old.cut != cut ||
      old.decoration != decoration ||
      old.shape != shape ||
      old.plate != plate;
}

class _StaticBubbleAccent extends CustomPainter {
  const _StaticBubbleAccent(this.corners, this.cut, this.accent, this.shape);

  final BorderRadius corners;
  final double cut;
  final ChatBubbleAccent accent;
  final ChatBubbleShape? shape;

  @override
  void paint(Canvas canvas, Size size) => paintChatBubbleAccent(
    canvas,
    size,
    corners,
    cut,
    accent,
    1,
    shape: shape,
  );

  @override
  bool shouldRepaint(_StaticBubbleAccent old) =>
      old.corners != corners ||
      old.cut != cut ||
      old.accent != accent ||
      old.shape != shape;
}
