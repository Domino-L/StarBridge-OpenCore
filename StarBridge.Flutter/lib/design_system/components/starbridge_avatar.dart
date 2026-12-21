import 'package:flutter/material.dart';

import '../icons/icon_semantic.dart';
import '../icons/starbridge_icon.dart';
import '../tokens/starbridge_tokens.dart';

/// Corner radius of every user, member and organization avatar (D791: the
/// rounded square already used by chat, community and the menu bar).
const starBridgeAvatarRadius = 6.0;

/// The one avatar frame for the whole app: a small rounded square with a
/// hairline edge. Never a circle.
///
/// [image] is whatever picture the caller already has (EmbeddedAvatar,
/// RemoteImage, Image.memory …); it is clipped and covered. Without one the
/// frame shows [initial] (first character, upper-cased) or a person glyph.
class StarBridgeAvatar extends StatelessWidget {
  const StarBridgeAvatar({
    required this.size,
    this.image,
    this.initial,
    this.semanticLabel,
    super.key,
  });

  final double size;
  final Widget? image;
  final String? initial;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final radius = BorderRadius.circular(starBridgeAvatarRadius);
    final text = initial?.trim();
    final Widget content =
        image ??
        (text == null || text.isEmpty
            ? Center(
                child: StarBridgeIcon(
                  StarBridgeIconSemantic.account,
                  size: size * .6,
                  color: tokens.colors.textSecondary,
                ),
              )
            : Center(
                child: Text(
                  String.fromCharCode(text.runes.first).toUpperCase(),
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: size * .42,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    color: tokens.colors.textSecondary,
                  ),
                ),
              ));
    final framed = SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: tokens.surfaces.panel.border,
            width: tokens.stroke.hairline,
          ),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: ColoredBox(
            color: tokens.colors.accentSoft,
            child: SizedBox.expand(
              child: image == null
                  ? content
                  : FittedBox(fit: BoxFit.cover, child: content),
            ),
          ),
        ),
      ),
    );
    final label = semanticLabel;
    return label == null
        ? ExcludeSemantics(child: framed)
        : Semantics(image: true, label: label, child: framed);
  }
}
