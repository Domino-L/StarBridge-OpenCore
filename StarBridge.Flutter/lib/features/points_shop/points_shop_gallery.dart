import 'package:flutter/material.dart';

import '../../design_system/styles/points_shop_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../personal_profile/profile_wallpaper_credit.dart';
import '../personal_profile/personal_profile_wallpaper_catalog.dart';
import '../personal_profile/profile_wallpaper_decoration.dart';
import 'points_chat_bubbles.dart';
import 'points_shop_art.dart';
import 'points_shop_band_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';
import 'points_visor_view.dart';

/// A missing private frame falls through to the next render. The public
/// stand-in is still available when the entire private set is absent.
class PointsShopGallery extends StatefulWidget {
  const PointsShopGallery({required this.item, required this.state, super.key});
  final PointsCatalogItem item;
  final PointsCardState state;
  @override
  State<PointsShopGallery> createState() => _PointsShopGalleryState();
}

class _PointsShopGalleryState extends State<PointsShopGallery> {
  int selected = 0;
  final missing = <ImageProvider>{};

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final tokens = context.tokens;
    final set = item.kind == PointsItemKind.background;
    // D1167: the in-game overview plus its close-ups; without them (source
    // builds) the key visual and card render.
    final views = item.kind == PointsItemKind.visor
        ? pointsVisorViews(item, missing)
        : null;
    final frames = <ImageProvider>[
      if (views != null)
        for (final view in views) view.image
      else if (item.kind == PointsItemKind.visor)
        for (final key in ['${item.id}.hero', item.id])
          if (PointsShopArt.resolve(key) case final image?
              when !missing.contains(image))
            image,
    ];
    final count = set ? item.wallpapers.length : frames.length;
    final index = count == 0 ? 0 : selected.clamp(0, count - 1);
    Widget imageAt(int i, {bool large = false}) {
      if (set) {
        final id = item.wallpapers[i];
        if (!large) {
          return Image.asset(
            'assets/profile-wallpapers/thumbs/$id.jpg',
            cacheWidth: 640,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => WallpaperPickerThumbnail(id: id),
          );
        }
        final path = PersonalProfileWallpaperCatalog.resolve(id).assetPath;
        return ColoredBox(
          key: ValueKey('points-wallpaper-$id'),
          color: PointsShopPalette.letterbox,
          child: Image.asset(
            path ?? 'assets/profile-wallpapers/thumbs/$id.jpg',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Center(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: WallpaperPickerThumbnail(id: id),
              ),
            ),
          ),
        );
      }
      final provider = frames[i];
      // Close-ups keep their whole module in the thumbnail too and are
      // enlarged from native pixels, so they get the smoother filter.
      final closeUp = views != null && i > 0;
      return Image(
        image: provider,
        fit: large || closeUp ? BoxFit.contain : BoxFit.cover,
        filterQuality: closeUp ? FilterQuality.high : FilterQuality.medium,
        errorBuilder: (_, _, _) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !missing.add(provider)) return;
            setState(() {
              if (i < selected) selected--;
            });
          });
          return PointsItemArt(item: item);
        },
      );
    }

    Widget thumb(int i, String label) => Semantics(
      button: true,
      selected: i == index,
      label: label,
      child: InkWell(
        key: ValueKey('points-thumb-$i'),
        onTap: () => setState(() => selected = i),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: tokens.shape.small,
            border: Border.all(
              width: 2,
              color: i == index ? tokens.colors.accent : Colors.transparent,
            ),
          ),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ColoredBox(
              color: PointsShopPalette.letterbox,
              child: IgnorePointer(child: imageAt(i)),
            ),
          ),
        ),
      ),
    );

    final big = switch (item.kind) {
      PointsItemKind.background when count > 0 => imageAt(index, large: true),
      PointsItemKind.visor when count > 0 => ColoredBox(
        color: PointsShopPalette.letterbox,
        child: imageAt(index, large: true),
      ),
      PointsItemKind.chatBubble => ColoredBox(
        color: tokens.surfaces.ground.fill,
        child: Padding(
          padding: const EdgeInsets.all(56),
          child: FittedBox(
            child: SizedBox(
              width: 300,
              child: PointsChatBubblePreview(itemId: item.id),
            ),
          ),
        ),
      ),
      _ => PointsItemArt(item: item, total: widget.state.total),
    };
    return Padding(
      padding: const EdgeInsets.all(20),
      child: LayoutBuilder(
        builder: (context, bounds) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: tokens.shape.small,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    big,
                    if (set &&
                        count > 0 &&
                        showsWallpaperCredit(item.wallpapers[index]))
                      const Positioned(
                        top: 12,
                        left: 12,
                        child: ProfileWallpaperCredit(),
                      ),
                    if (views != null) ...[
                      Positioned(
                        top: 12,
                        left: 12,
                        child: PointsVisorViewChip(
                          index == 0
                              ? shopText(context, 'view.inGame')
                              : shopText(context, 'view.closeUp', {
                                  'part': pointsVisorPartLabel(
                                    context,
                                    item,
                                    views[index].part,
                                  ),
                                }),
                        ),
                      ),
                      Positioned(
                        right: 12,
                        bottom: 12,
                        child: PointsVisorFullScreenButton(
                          image: views.first.image,
                        ),
                      ),
                    ],
                    if (widget.state.showsDiscount(item))
                      Positioned(
                        top: 12,
                        right: 12,
                        child: PointsDiscountTag(item),
                      ),
                  ],
                ),
              ),
            ),
            if (views != null)
              Row(
                spacing: 8,
                children: [
                  for (var i = 0; i < count; i++)
                    Expanded(
                      child: Column(
                        spacing: 4,
                        children: [
                          thumb(i, '${i + 1} / $count'),
                          Text(
                            pointsVisorPartLabel(context, item, views[i].part),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: i == index
                                      ? tokens.colors.textPrimary
                                      : tokens.colors.textSecondary,
                                ),
                          ),
                        ],
                      ),
                    ),
                ],
              )
            else if (set && count > 0)
              SizedBox(
                height: (bounds.maxWidth / 6 * 9 / 16).clamp(
                  0.0,
                  bounds.maxHeight * .35,
                ),
                child: ListView.separated(
                  primary: false,
                  scrollDirection: Axis.horizontal,
                  itemCount: count,
                  separatorBuilder: (_, _) => SizedBox(width: tokens.space.sm),
                  itemBuilder: (_, i) => thumb(i, '${i + 1} / $count'),
                ),
              )
            else if (count > 0)
              LayoutBuilder(
                builder: (context, box) {
                  final columns = box.maxWidth > 600 ? 6 : 4;
                  final cell = (box.maxWidth - 8 * (columns - 1)) / columns;
                  final rows = (count / columns).ceil().clamp(1, 2);
                  return SizedBox(
                    height: (rows * cell * 9 / 16 + (rows - 1) * 8).clamp(
                      0.0,
                      bounds.maxHeight * .45,
                    ),
                    child: GridView.builder(
                      primary: false,
                      padding: EdgeInsets.zero,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: columns,
                        mainAxisSpacing: 8,
                        crossAxisSpacing: 8,
                        childAspectRatio: 16 / 9,
                      ),
                      itemCount: count,
                      itemBuilder: (context, i) =>
                          thumb(i, '${i + 1} / $count'),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
