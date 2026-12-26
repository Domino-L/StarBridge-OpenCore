import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

typedef ChatBubbleShape = Path Function(RRect);

typedef ChatBubbleAccent = void Function(Canvas, RRect, double);

typedef TimedChatBubbleSkin = ChatBubbleSkin Function(
  DateTime sentAt,
  Duration offset,
  bool incoming,
);

/// Everything a chat bubble's look depends on, in one place (organization
/// chat redesign, D203). The default comes from the theme tokens; a future
/// "bubble look" item (exchange shop) only has to provide another skin
/// via the message or through [ChatBubbleSkinScope].
@immutable
class ChatBubbleSkin {
  const ChatBubbleSkin({
    required this.ownFill,
    required this.ownBorder,
    required this.otherFill,
    required this.otherBorder,
    required this.timeColor,
    this.radius = 10,
    this.tailRadius = 3,
    this.continuedRadius,
    this.motion,
    this.cornerCut = 0,
    this.paintAccent,
    this.paintPlate,
    this.shape,
    this.gradientEnd,
    this.plateGradient,
    this.outlineGlow,
    this.padding = const EdgeInsets.fromLTRB(12, 8, 12, 6),
    this.legacyPadding,
    this.seeded,
    this.timed,
  });

  /// Padding in the older (in-game menu) layout; null keeps its default.
  final EdgeInsets? legacyPadding;

  /// D452: a skin whose drawing differs per message (等高线 terrain). Given
  /// the message's stable seed, the same skin with that message's drawing.
  final ChatBubbleSkin Function(int seed)? seeded;

  /// D957: resolve the sender's wall clock before mirroring the message.
  final TimedChatBubbleSkin? timed;

  /// This skin with another accent painter (used by [seeded]).
  ChatBubbleSkin withAccent(ChatBubbleAccent accent) => _copy(accent: accent);

  ChatBubbleSkin withTiming(TimedChatBubbleSkin timed) => _copy(timed: timed);

  ChatBubbleSkin _copy({
    ChatBubbleAccent? accent,
    TimedChatBubbleSkin? timed,
  }) => ChatBubbleSkin(
    ownFill: ownFill,
    ownBorder: ownBorder,
    otherFill: otherFill,
    otherBorder: otherBorder,
    timeColor: timeColor,
    radius: radius,
    tailRadius: tailRadius,
    continuedRadius: continuedRadius,
    motion: motion,
    cornerCut: cornerCut,
    paintAccent: accent ?? paintAccent,
    timed: timed,
    paintPlate: paintPlate,
    shape: shape,
    gradientEnd: gradientEnd,
    plateGradient: plateGradient,
    outlineGlow: outlineGlow,
    padding: padding,
    legacyPadding: legacyPadding,
  );

  final Color ownFill, ownBorder, otherFill, otherBorder, timeColor;

  /// Corner radius; the corner nearest the sender uses [tailRadius].
  final double radius, tailRadius;
  final double? continuedRadius;
  final ChatBubbleMotionDescription? motion;
  final double cornerCut;
  final ChatBubbleAccent? paintAccent;

  /// Texture painted on the plate, under the text (D419 carbon weave).
  final ChatBubbleAccent? paintPlate;
  final ChatBubbleShape? shape;
  final Color? gradientEnd;
  final Gradient Function(Color fill)? plateGradient;
  final BoxShadow? outlineGlow;
  final EdgeInsets padding;

  factory ChatBubbleSkin.standard(BuildContext context) {
    final tokens = context.tokens;
    return ChatBubbleSkin(
      ownFill: Color.alphaBlend(
        tokens.colors.accent.withValues(alpha: .16),
        tokens.surfaces.panel.fill,
      ),
      ownBorder: tokens.colors.accent.withValues(alpha: .5),
      otherFill: tokens.surfaces.panel.fill,
      otherBorder: tokens.surfaces.panel.border,
      timeColor: tokens.colors.textDisabled,
      // D395: the default bubble has depth too, lit from above.
      plateGradient: (fill) => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Color.alphaBlend(tokens.colors.accent.withValues(alpha: .10), fill),
          fill,
        ],
        stops: const [0, .6],
      ),
    );
  }

  static ChatBubbleSkin of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatBubbleSkinScope>()?.skin ??
      ChatBubbleSkin.standard(context);

  BoxDecoration decoration({required bool mine, required bool first}) =>
      BoxDecoration(
        color: mine ? ownFill : otherFill,
        gradient:
            plateGradient?.call(mine ? ownFill : otherFill) ??
            (gradientEnd != null
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [mine ? ownFill : otherFill, gradientEnd!],
                  )
                : null),
        boxShadow: outlineGlow == null ? null : [outlineGlow!],
        border: Border.all(color: mine ? ownBorder : otherBorder),
        borderRadius: BorderRadiusDirectional.only(
          topStart: Radius.circular(!mine ? _senderCorner(first) : radius),
          topEnd: Radius.circular(mine ? _senderCorner(first) : radius),
          bottomStart: Radius.circular(radius),
          bottomEnd: Radius.circular(cornerCut > 0 ? 0 : radius),
        ).resolve(TextDirection.ltr),
      );

  double _senderCorner(bool first) =>
      first ? tailRadius : continuedRadius ?? radius;
}

Path chatBubbleOutline(RRect outline, double cut) {
  final path = Path()..addRRect(outline);
  if (cut <= 0) return path;
  final rect = outline.outerRect;
  final run = math.min(cut, rect.shortestSide / 2);
  return Path.combine(
    PathOperation.difference,
    path,
    Path()
      ..moveTo(rect.right - run, rect.bottom)
      ..lineTo(rect.right, rect.bottom - run)
      ..lineTo(rect.right + run, rect.bottom + run)
      ..close(),
  );
}

/// Optional visual parameters for the shared entrance sweep and hover lift.
@immutable
class ChatBubbleMotionDescription {
  const ChatBubbleMotionDescription({
    required this.sweepColor,
    this.entranceDuration = const Duration(milliseconds: 420),
    this.hoverLift = 1,
    this.flowColor,
    this.flowShape,
    this.flowPaint,
    this.quietOnJoin = false,
    this.layers,
  }) : assert(hoverLift >= 0);

  final Color sweepColor;
  final Duration entranceDuration;
  final double hoverLift;
  final Color? flowColor;
  final ChatBubbleShape? flowShape;

  /// D399: a skin's own slow movement in place of the contour light; the
  /// phase runs 0 to 1 on the shared flow clock under the D392 rules.
  final void Function(Canvas canvas, RRect outline, double phase)? flowPaint;

  final ChatBubbleLayers? layers;

  /// The flow layer stays blank while a bubble that just started flowing
  /// settles, so a burst never lands on its first frames.
  final bool quietOnJoin;
}

/// Provides a non-default bubble look below it.
class ChatBubbleSkinScope extends InheritedWidget {
  const ChatBubbleSkinScope({
    required this.skin,
    required super.child,
    super.key,
  });

  final ChatBubbleSkin skin;

  @override
  bool updateShouldNotify(ChatBubbleSkinScope oldWidget) =>
      skin != oldWidget.skin;
}

/// Optional skin rendering behind the content and around the message body.
/// The menu uses a static plate with both listenables absent.
abstract interface class ChatBubbleLayers {
  ({CustomPainter back, CustomPainter surface, CustomPainter front}) plate(
    ChatBubbleSkin skin,
    bool incoming,
    bool first,
    bool dark,
    Animation<double>? entry,
    ValueListenable<double?>? phase,
  );
  Widget body(Widget child, bool incoming, double progress);
}
