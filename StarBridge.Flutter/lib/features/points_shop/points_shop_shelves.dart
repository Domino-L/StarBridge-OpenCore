import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_search_field.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../personal_profile/profile_wallpaper_credit.dart';
import 'points_shop_band_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_filter_bar.dart';
import 'points_shop_grid.dart';
import 'points_shop_mine.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';
import 'points_shop_tabs.dart';

/// Page-owned state and actions shared by the shelf builders.
abstract interface class PointsShopShelfHost {
  PointsShopController get controller;
  PointsItemKind? get tab;
  PointsShopFilters get filters;
  ScrollController get scroll;
  bool get discountSelected;
  bool get mine;
  PointsVisorSwitch? get visors;
  PointsItemAction get onUse;

  void select({
    bool mine = false,
    bool discount = false,
    PointsItemKind? tab,
    BackgroundSection section = BackgroundSection.all,
  });
  void filtersChanged();
  Widget focusTarget(PointsCatalogItem item, Widget child);
  bool isOffer(PointsCatalogItem item);
  Future<void> openDetail(PointsCatalogItem item, InteractionSource source);
}

extension PointsShopShelves on PointsShopShelfHost {
  Widget navigation(BuildContext context, bool horizontal) {
    final shelves = controller.shelves;
    final all = shelves.values.expand((items) => items);
    return PointsShopTabs(
      selected: tab,
      horizontal: horizontal,
      discountSelected: discountSelected,
      discountCount: all.where(isOffer).length,
      onSelectDiscount: () => select(discount: true),
      mineCount: PointsMineItems(controller, context).count,
      mineSelected: mine,
      onSelectMine: () => select(mine: true),
      counts: {
        for (final kind in pointsShelfOrder) kind: shelves[kind]!.length,
      },
      onSelect: (kind) => select(tab: kind),
      ownedCount: all.where(controller.owns).length,
      ownership: filters.ownership,
      onOwnership: (next) {
        if (mine || discountSelected) select();
        filters.ownership = next;
        filtersChanged();
      },
    );
  }

  Widget buildPointsShopShelves(
    BuildContext context, {
    required bool narrow,
    required double width,
  }) {
    if (controller.catalog == null) {
      return PointsShopNotice(
        shopText(
          context,
          controller.phase == PointsShopPhase.unreachable
              ? 'unreachable'
              : 'emptyShelf',
        ),
      );
    }
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final shelves = controller.shelves;
    final slivers = <Widget>[];
    void box(Widget child) => slivers.add(SliverToBoxAdapter(child: child));
    void space() => box(SizedBox(height: tokens.space.xl));
    if (mine) {
      box(
        PointsMineView(
          controller: controller,
          visors: visors,
          onUse: onUse,
          onBrowse: (kind) => select(tab: shelves[kind]!.isEmpty ? null : kind),
        ),
      );
    } else {
      final kind = tab;
      final overview = kind == null && !discountSelected;
      final showSort =
          (shelves[kind]?.length ?? 0) > PointsShopFilters.filterThreshold;
      final strings = AppStrings.of(context);
      final groups = <PointsItemKind, List<PointsCatalogItem>>{
        for (final k in kind == null ? pointsShelfOrder : [kind])
          k: filters.apply(
            discountSelected
                ? shelves[k]!.where(isOffer).toList()
                : shelves[k]!,
            controller,
            strings,
          ),
      };
      final total = groups.values.fold(0, (n, list) => n + list.length);
      box(
        Row(
          spacing: tokens.space.sm,
          children: [
            Expanded(
              child: Row(
                spacing: tokens.space.sm,
                children: [
                  Flexible(
                    child: Text(
                      shopText(
                        context,
                        discountSelected
                            ? 'discountLimited'
                            : kind?.name ?? 'all',
                      ),
                      style: text.titleLarge,
                    ),
                  ),
                  Text(
                    shopText(context, 'itemCount', {'n': total}),
                    style: TextStyle(color: tokens.colors.textSecondary),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: (narrow ? 220.0 : 260.0).clamp(0.0, width * .49),
              child: StarBridgeSearchField(
                fieldKey: const ValueKey('points-filter-search'),
                controller: filters.search,
                hint: shopText(context, 'searchName'),
                clearLabel: shopText(context, 'clearSearch'),
                onChanged: (_) => filtersChanged(),
              ),
            ),
          ],
        ),
      );
      if (showSort || kind == PointsItemKind.background) {
        box(
          Padding(
            padding: EdgeInsets.only(top: tokens.space.sm),
            child: PointsShopFilterBar(
              filters: filters,
              background: kind == PointsItemKind.background,
              showSort: showSort,
              onChanged: filtersChanged,
            ),
          ),
        );
      }
      if (total == 0) {
        space();
        box(
          kind != null && shelves[kind]!.isEmpty
              ? PointsShopNotice(shopText(context, 'coming'))
              : PointsShopNoMatches(
                  searching: filters.search.text.trim().isNotEmpty,
                  onClear: () {
                    filters.reset();
                    filtersChanged();
                  },
                ),
        );
      }
      for (final entry in groups.entries) {
        final items = entry.value;
        if (items.isEmpty) continue;
        space();
        slivers.add(
          PointsShopGrid(
            kind: entry.key,
            width: width,
            count: items.length,
            showTitle: kind == null,
            onViewAll: overview
                ? () {
                    final query = filters.search.text;
                    final ownership = filters.ownership;
                    select(tab: entry.key);
                    filters.search.text = query;
                    filters.ownership = ownership;
                  }
                : null,
            itemBuilder: (context, i) {
              final item = items[i];
              return focusTarget(
                item,
                PointsShopBandCard(
                  item: item,
                  state: controller.stateFor(item),
                  name: controller.lookFor(item, strings).name,
                  onOpen: (source) => openDetail(item, source),
                ),
              );
            },
          ),
        );
      }
      if (groups[PointsItemKind.background]?.isNotEmpty == true) {
        space();
        box(const ProfileWallpaperOwnershipLine());
      }
    }
    return CustomScrollView(
      controller: scroll,
      key: const ValueKey('points-shop-shelves'),
      slivers: slivers,
    );
  }
}

class PointsShopNotice extends StatelessWidget {
  const PointsShopNotice(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyLarge
          ?.copyWith(color: context.tokens.colors.textSecondary),
    ),
  );
}
