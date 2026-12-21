import 'package:flutter/material.dart';

import '../../design_system/styles/points_shop_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../personal_profile/profile_wallpaper_credit.dart';
import '../personal_profile/profile_wallpaper_decoration.dart';
import 'points_chat_bubbles.dart';
import 'points_shop_art.dart';
import 'points_shop_band_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_models.dart';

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
    final frames = <ImageProvider>[
      if (item.kind == PointsItemKind.visor)
        for (final key in ['${item.id}.ingame', '${item.id}.hero', item.id])
          if (PointsShopArt.resolve(key) case final image?
              when !missing.contains(image))
            image,
    ];
    final count = set ? item.wallpapers.length : frames.length;
    final index = count == 0 ? 0 : selected.clamp(0, count - 1);
    Widget imageAt(int i, {bool large = false}) {
      if (set) return WallpaperPickerThumbnail(id: item.wallpapers[i]);
      final provider = frames[i];
      return Image(
        image: provider,
        fit: large ? BoxFit.contain : BoxFit.cover,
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
            if (count > 0)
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
                      itemBuilder: (context, i) => Semantics(
                        button: true,
                        selected: i == index,
                        label: '${i + 1} / $count',
                        child: InkWell(
                          key: ValueKey('points-thumb-$i'),
                          onTap: () => setState(() => selected = i),
                          child: Container(
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              borderRadius: tokens.shape.small,
                              border: Border.all(
                                width: 2,
                                color: i == index
                                    ? tokens.colors.accent
                                    : Colors.transparent,
                              ),
                            ),
                            child: IgnorePointer(child: imageAt(i)),
                          ),
                        ),
                      ),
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
