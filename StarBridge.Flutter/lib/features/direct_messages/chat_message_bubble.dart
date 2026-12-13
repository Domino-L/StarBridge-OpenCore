import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'chat_avatar.dart';
import '../common/user_avatar_menu.dart';
import '../common/chat_bubble_motion.dart';
import '../common/chat_bubble_sides.dart';
import '../common/chat_bubble_skin.dart';
import '../common/chat_bubble_skin_source.dart';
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

  /// D394: the compact (menu) layout draws an item skin static: plate,
  /// outline and accents at rest, never motion or flow.
  ChatBubbleSkin? get _legacyItem => switch (skin) {
    final ChatBubbleSkin item => switch ((item.seeded, _seed)) {
      (final seeded?, final seed?) =>
        incoming ? seeded(seed).forOther() : seeded(seed),
      _ => incoming ? item.forOther() : item,
    },
    null => null,
  };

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

  bool get _legacyOutline =>
      (_legacyItem?.cornerCut ?? 0) > 0 ||
      _legacyItem?.shape != null ||
      _legacyItem?.paintPlate != null;

  BoxDecoration? get _legacyDecoration => _legacyOutline
      ? null
      : _legacyItem?.decoration(mine: !incoming, first: true);

  Widget _legacySkinned(Widget bubble) {
    final item = _legacyItem;
    if (item == null) return bubble;
    final decoration = item.decoration(mine: !incoming, first: true);
    final corners = decoration.borderRadius! as BorderRadius;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: CustomPaint(
        painter: _legacyOutline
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
      final chosen = legacyLayout
          ? ChatBubbleSkin.standard(context)
          : this.skin ?? ChatBubbleSkin.of(context);
      // D452: a per-message drawing (等高线) gets this message's seed.
      final picked = switch ((chosen.seeded, _seed)) {
        (final seeded?, final seed?) => seeded(seed),
        _ => chosen,
      };
      // D392: an item skin on another person's bubble is mirrored and weaker.
      final skin = incoming ? picked.forOther() : picked;
      final mine = !incoming;
      final timeText =
          timeLabel ??
          Text(
            time,
            style: text.bodySmall?.copyWith(
              fontSize: 11,
              fontFamily: tokens.typography.monoFamily,
              // D543: on organization surfaces the default grey time is
              // lifted to the readable secondary grey.
              color: holo && skin.timeColor == tokens.colors.textDisabled
                  ? tokens.colors.textSecondary
                  : skin.timeColor,
            ),
          );
      final decoration = skin.decoration(mine: mine, first: !continued);
      final corners = decoration.borderRadius! as BorderRadius;
      final customOutline =
          skin.cornerCut > 0 || skin.shape != null || skin.paintPlate != null;
      Widget bubble = Container(
        constraints: const BoxConstraints(maxWidth: 560),
        padding: skin.padding,
        decoration: customOutline ? null : decoration,
        // The bubble hugs its text (time tucked in the bottom corner).
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              child,
              const SizedBox(height: 2),
              // D392: on another person's item skin the time sits bottom left.
              Align(
                alignment: incoming && picked.hasSides
                    ? Alignment.centerLeft
                    : Alignment.centerRight,
                child: timeText,
              ),
            ],
          ),
        ),
      );
      if (customOutline) {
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
              Container(
                constraints: const BoxConstraints(maxWidth: 580),
                margin: skin != null
                    ? EdgeInsets.zero
                    : const EdgeInsets.symmetric(vertical: 6),
                padding:
                    skin?.legacyPadding ?? EdgeInsets.all(compact ? 8 : 12),
                decoration: skin != null
                    ? _legacyDecoration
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    timeLabel ??
                        Text(
                          privateConversation ? time : '$sender · $time',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    const SizedBox(height: 4),
                    child,
                  ],
                ),
              ),
            ),
          ),
          if (!incoming && !compact) portrait,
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
