import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../points_shop/points_shop_models.dart';
import 'profile_wallpaper_packs.dart';
import 'profile_wallpaper_shop.dart';
import 'profile_wallpaper_tiles.dart';

List<ProfileWallpaperPack> orderedProfileWallpaperPacks(
  List<ProfileWallpaperPack> packs,
  ProfileWallpaperUnlocks? unlocks,
) {
  bool selectable(ProfileWallpaperPack pack) =>
      pack.imageIds.any((id) => canSelectProfileWallpaper(id, unlocks));
  return [
    ...packs.where(selectable),
    ...packs.where((pack) => !selectable(pack)),
  ];
}

enum WallpaperFilter { all, owned, redeemable }

final class WallpaperGroups {
  const WallpaperGroups({
    required this.tiles,
    required this.filter,
    required this.onFilter,
    required this.expandedKeys,
    required this.onToggle,
    required this.unlockNotice,
  });

  final WallpaperTiles tiles;
  final WallpaperFilter filter;
  final ValueChanged<WallpaperFilter> onFilter;
  final Set<String> expandedKeys;
  final ValueChanged<String> onToggle;
  final Widget? unlockNotice;

  Widget build(
    BuildContext context,
    List<ProfileWallpaperPack> packs,
    WallpaperOffers? offers,
  ) {
    final strings = AppStrings.of(context);

    final unlocks = tiles.transfers.unlocks();
    final ownedSets = <PointsCatalogItem, List<String>>{};
    final redeemable = <PointsCatalogItem, List<String>>{};
    final free = <String>[], other = <String>[], unavailable = <String>[];
    final showDefault =
        tiles.defaultChoice() != null && filter != WallpaperFilter.redeemable;
    // Deduplicate across download packs without changing the order within a set.
    final ids = {for (final pack in packs) ...pack.imageIds}..remove('none');
    for (final id in ids) {
      final offer = offers?[id];
      if (canSelectProfileWallpaper(id, unlocks)) {
        if (filter == WallpaperFilter.redeemable) continue;
        if (offer != null) {
          (ownedSets[offer] ??= []).add(id);
        } else {
          (freeProfileWallpapers.contains(id) ? free : other).add(id);
        }
      } else if (filter != WallpaperFilter.owned) {
        if (offer != null) {
          (redeemable[offer] ??= []).add(id);
        } else if (filter == WallpaperFilter.all) {
          unavailable.add(id);
        }
      }
    }
    final ownedGroups = <(PointsCatalogItem?, String?, List<String>)>[
      for (final entry in ownedSets.entries) (entry.key, null, entry.value),
      if (free.isNotEmpty) (null, 'profile.wallpaper.freePack', free),
      if (other.isNotEmpty) (null, 'profile.wallpaper.other', other),
    ];
    final active = ownedGroups.indexWhere(
      (group) => group.$3.contains(tiles.currentId()),
    );
    if (active > 0) ownedGroups.insert(0, ownedGroups.removeAt(active));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: StarBridgeSegmentedControl<WallpaperFilter>(
            segments: [
              for (final filter in WallpaperFilter.values)
                StarBridgeSegment(
                  value: filter,
                  label: strings.text(switch (filter) {
                    WallpaperFilter.all => 'profile.wallpaper.all',
                    WallpaperFilter.owned => 'points.shop.owned',
                    WallpaperFilter.redeemable =>
                      'profile.wallpaper.redeemable',
                  }),
                ),
            ],
            value: filter,
            onChanged: onFilter,
          ),
        ),
        Expanded(
          child: ListView(
            key: const Key('profile-wallpaper-pack-list'),
            children: [
              ?unlockNotice,
              if (showDefault)
                _group(
                  context,
                  null,
                  true,
                  const ['none'],
                  offers != null,
                  titleKey: 'profile.background.none',
                ),
              for (final (item, title, ids) in ownedGroups)
                _group(
                  context,
                  item,
                  true,
                  ids,
                  offers != null,
                  titleKey: title,
                ),
              for (final entry in redeemable.entries)
                _group(context, entry.key, false, entry.value, offers != null),
              if (unavailable.isNotEmpty)
                _group(context, null, false, unavailable, offers != null),
              if (!showDefault &&
                  ownedGroups.isEmpty &&
                  redeemable.isEmpty &&
                  unavailable.isEmpty)
                Text(strings.text('profile.wallpaper.empty')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _group(
    BuildContext context,
    PointsCatalogItem? item,
    bool owned,
    List<String> ids,
    bool catalogAvailable, {
    String? titleKey,
  }) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final key = '${item?.id ?? titleKey ?? "other"}-$owned';
    final expanded = expandedKeys.contains(key);
    return Padding(
      key: ValueKey(key),
      padding: EdgeInsets.only(top: tokens.space.lg),
      child: LayoutBuilder(
        builder: (context, box) {
          final gap = tokens.space.md;
          final columns = ((box.maxWidth + gap) / (154 + gap)).floor().clamp(
            1,
            8,
          );
          final width = (box.maxWidth + gap) / columns - gap;
          final limit = columns * 2;
          // Include collapsed members when deciding if the header covers all tiles.
          final packs = owned && ids.first != 'none'
              ? ids.map(tiles.transfers.packForImage).toSet()
              : const <ProfileWallpaperPack>{};
          return WallpaperShopGroup(
            item: item,
            titleKey: titleKey,
            owned: owned,
            showOwned:
                owned &&
                filter == WallpaperFilter.all &&
                titleKey != 'profile.background.none',
            catalogAvailable: catalogAvailable,
            expand: ids.length <= limit
                ? null
                : StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    controlKey: Key('expand-$key'),
                    onActivate: (_) => onToggle(key),
                    child: Text(
                      '${strings.text(expanded ? "profile.wallpaper.collapse" : "profile.wallpaper.expand")} (${ids.length})',
                    ),
                  ),
            status: packs.isNotEmpty
                ? tiles.transfers.groupStatus(context, ids, key, packs)
                : null,
            child: Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final id in ids.take(expanded ? ids.length : limit))
                  tiles.choice(
                    context,
                    id,
                    width: width,
                    locked: !owned,
                    offer: item,
                    unavailable: !owned && item == null && catalogAvailable,
                    pack: id == 'none'
                        ? null
                        : tiles.transfers.packForImage(id),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
