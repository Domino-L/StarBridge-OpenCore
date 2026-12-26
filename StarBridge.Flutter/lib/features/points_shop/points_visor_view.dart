import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/points_shop_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_art.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// One picture in a visor's detail gallery (D1167): the in-game overview or
/// a close-up cut at native size from the same real render.
typedef PointsVisorView = ({String part, ImageProvider image});

/// Close-ups follow the overview; all share the D215 fixed sample content.
const pointsVisorParts = ['overview', 'rally', 'events', 'members', 'chat'];

/// The in-game set when its overview ships, else null (source builds).
List<PointsVisorView>? pointsVisorViews(
  PointsCatalogItem item,
  Set<ImageProvider> missing,
) {
  final views = <PointsVisorView>[
    for (final name in pointsVisorParts)
      if (PointsShopArt.resolve(
            name == 'overview'
                ? '${item.id}.ingame'
                : '${item.id}.ingame.$name',
          )
          case final image? when !missing.contains(image))
        (part: name, image: image),
  ];
  return views.isEmpty || views.first.part != 'overview' ? null : views;
}

String pointsVisorPartLabel(
  BuildContext context,
  PointsCatalogItem item,
  String name,
) => shopText(
  context,
  name == 'members' && PointsShopArt.playsMusic(item.id)
      ? 'view.membersMusic'
      : 'view.$name',
);

/// Small label on the large picture: overview or which close-up.
class PointsVisorViewChip extends StatelessWidget {
  const PointsVisorViewChip(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaces.ground.fill.withValues(alpha: .86),
        borderRadius: tokens.shape.small,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.sm,
          vertical: tokens.space.xs,
        ),
        child: Text(text, style: Theme.of(context).textTheme.labelMedium),
      ),
    );
  }
}

/// "Full screen" on the large picture.
class PointsVisorFullScreenButton extends StatelessWidget {
  const PointsVisorFullScreenButton({required this.image, super.key});
  final ImageProvider image;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    // Opaque ground so the outline reads over the game scene in both themes.
    decoration: BoxDecoration(
      color: context.tokens.surfaces.ground.fill,
      borderRadius: context.tokens.shape.small,
    ),
    child: _button(context),
  );

  Widget _button(BuildContext context) => StarBridgeActionButton(
    controlKey: const ValueKey('points-visor-full-screen'),
    onActivate: (_) => showPointsVisorLightbox(context, image),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: context.tokens.space.xs,
      children: [
        const StarBridgeIcon(StarBridgeIconSemantic.resize, size: 16),
        Text(shopText(context, 'view.fullScreen')),
      ],
    ),
  );
}

/// Opens the in-game overview over the whole window. Static picture only:
/// nothing runs once it is closed.
Future<void> showPointsVisorLightbox(
  BuildContext context,
  ImageProvider image,
) => showGeneralDialog<void>(
  context: context,
  barrierDismissible: true,
  barrierLabel: shopText(context, 'close'),
  barrierColor: PointsShopPalette.letterbox,
  transitionDuration: Duration.zero,
  pageBuilder: (context, _, _) => PointsVisorLightbox(image: image),
);

class PointsVisorLightbox extends StatelessWidget {
  const PointsVisorLightbox({required this.image, super.key});
  final ImageProvider image;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    void close() => Navigator.of(context).pop();
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        child: Material(
          color: PointsShopPalette.letterbox,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InteractiveViewer(
                key: const ValueKey('points-visor-lightbox'),
                maxScale: 4,
                child: Image(
                  image: image,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              Positioned(
                left: tokens.space.lg,
                top: tokens.space.lg,
                child: PointsVisorViewChip(shopText(context, 'view.inGame')),
              ),
              Positioned(
                right: tokens.space.lg,
                top: tokens.space.lg,
                child: StarBridgeActionButton(
                  controlKey: const ValueKey('points-visor-lightbox-close'),
                  onActivate: (_) => close(),
                  child: Text(shopText(context, 'close')),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: tokens.space.lg,
                child: Center(
                  child: PointsVisorViewChip(shopText(context, 'view.hint')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
