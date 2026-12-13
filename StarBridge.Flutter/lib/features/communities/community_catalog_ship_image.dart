import '../../design_system/icons/standard_icon.dart';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_ships_copy.dart';
import '../../shared/ships/scm_ship_thumbnail.dart';

/// Catalog-only artwork; legacy custom images never participate in fallback.
class CommunityCatalogShipImage extends StatelessWidget {
  const CommunityCatalogShipImage({
    required this.asset,
    this.model,
    this.compact = false,
    this.fit,
    this.alignment = Alignment.center,
    this.placeholder,
    super.key,
  });
  final String? asset;
  final String? model;
  final bool compact;
  final BoxFit? fit;
  final AlignmentGeometry alignment;
  final Widget? placeholder;

  @override
  Widget build(BuildContext context) {
    final imageFit = fit ?? (compact ? BoxFit.cover : BoxFit.contain);
    Widget fallback() => placeholder ?? Center(
      child: compact
          ? StandardIcon(
              StandardIconSemantic.rocketLaunch,
              color: context.tokens.colors.textSecondary,
            )
          : Text(
              communityShipsText(context, 'noImage'),
              textAlign: TextAlign.center,
            ),
    );
    Widget missing() => model == null
        ? fallback()
        : ScmShipThumbnail(
            model: model!,
            placeholder: fallback(),
            compact: compact,
            fit: imageFit,
            alignment: alignment,
          );
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: asset == null
          ? missing()
          : Image.asset(
              asset!,
              fit: imageFit,
              alignment: alignment,
              excludeFromSemantics: compact,
              errorBuilder: (_, _, _) => missing(),
            ),
    );
  }
}
