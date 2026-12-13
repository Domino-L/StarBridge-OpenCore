import 'package:flutter/material.dart';

import '../interaction/starbridge_tooltip.dart';

/// Text kept to [maxLines] in a fixed-size place (a banner, a fixed card).
/// When it is cut, the whole text shows on hover and while keyboard focus
/// rests on it (the suite tooltip shows for keyboard focus); the cut text
/// becomes one focus stop for that. Text that fits is plain text with no
/// hint and no focus stop.
///
/// [hintedByAncestor]: an enclosing tooltip already says the whole text
/// (a disabled card explaining why); the cut text then only becomes the
/// focus stop that lets keyboard users reach that hint, so two hints never
/// stack.
class StarBridgeTruncatedText extends StatelessWidget {
  const StarBridgeTruncatedText(
    this.text, {
    super.key,
    required this.maxLines,
    this.style,
    this.textAlign,
    this.hintedByAncestor = false,
  });

  final String text;
  final int maxLines;
  final TextStyle? style;
  final TextAlign? textAlign;
  final bool hintedByAncestor;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final body = Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        textAlign: textAlign,
        style: style,
      );
      if (!box.hasBoundedWidth) return body;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: maxLines,
      )..layout(maxWidth: box.maxWidth);
      final cut = painter.didExceedMaxLines;
      painter.dispose();
      if (!cut) return body;
      final stop = Focus(child: body);
      return hintedByAncestor
          ? stop
          : StarBridgeTooltip(message: text, child: stop);
    },
  );
}
