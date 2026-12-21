import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_controller.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

enum ShopOwnership { all, unowned, owned }

enum ShopSort { recommended, lowFirst, highFirst }

enum BackgroundSection {
  all,
  places,
  ships;

  static BackgroundSection of(PointsCatalogItem item) =>
      item.id.startsWith(shipPackPrefix) ? ships : places;
}

/// Owned by one page. Counts always refer to the full, visible category.
class PointsShopFilters {
  static const filterThreshold = 24;
  ShopOwnership ownership = ShopOwnership.all;
  ShopSort sort = ShopSort.recommended;
  BackgroundSection section = BackgroundSection.all;
  final search = TextEditingController();

  void reset([BackgroundSection initial = BackgroundSection.all]) {
    ownership = ShopOwnership.all;
    sort = ShopSort.recommended;
    section = initial;
    search.clear();
  }

  List<PointsCatalogItem> apply(
    List<PointsCatalogItem> items,
    PointsShopController shop,
    AppStrings strings,
  ) {
    final query = search.text.trim().toLowerCase();
    // The regular bubble shelf groups bundles. Restore catalog order here,
    // including for equal prices, without admitting hidden catalog entries.
    final order = {
      for (final (i, item) in shop.catalog!.items.indexed) item.id: i,
    };
    final result = items.where((item) {
      if (section != BackgroundSection.all &&
          BackgroundSection.of(item) != section) {
        return false;
      }
      if (ownership != ShopOwnership.all &&
          shop.owns(item) != (ownership == ShopOwnership.owned)) {
        return false;
      }
      return query.isEmpty ||
          shop.lookFor(item, strings).name.toLowerCase().contains(query);
    }).toList();
    int? price(PointsCatalogItem item) =>
        item.isSlot ? shop.stateFor(item).price : item.price;
    result.sort((a, b) {
      if (sort != ShopSort.recommended) {
        final left = price(a), right = price(b);
        if (left == null && right != null) return 1;
        if (right == null && left != null) return -1;
        if (left != null && right != null && left != right) {
          return sort == ShopSort.lowFirst
              ? left.compareTo(right)
              : right.compareTo(left);
        }
      }
      return order[a.id]!.compareTo(order[b.id]!);
    });
    return result;
  }
}

class PointsShopFilterBar extends StatelessWidget {
  const PointsShopFilterBar({
    required this.filters,
    required this.background,
    required this.showSort,
    required this.onChanged,
    super.key,
  });

  final PointsShopFilters filters;
  final bool background;
  final bool showSort;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    Widget segments<T extends Enum>(
      String label,
      List<T> choices,
      T value,
      ValueChanged<T> select,
    ) => StarBridgeSegmentedControl<T>(
      controlKey: ValueKey('points-filter-$label'),
      value: value,
      segments: [
        for (final choice in choices)
          StarBridgeSegment(
            value: choice,
            label: shopText(context, choice.name),
          ),
      ],
      onChanged: (next) {
        select(next);
        onChanged();
      },
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        spacing: tokens.space.sm,
        children: [
          if (background)
            segments(
              'section',
              BackgroundSection.values,
              filters.section,
              (value) => filters.section = value,
            ),
          if (showSort)
            segments(
              'sort',
              ShopSort.values,
              filters.sort,
              (value) => filters.sort = value,
            ),
        ],
      ),
    );
  }
}

class PointsShopNoMatches extends StatelessWidget {
  const PointsShopNoMatches({
    required this.searching,
    required this.onClear,
    super.key,
  });
  final bool searching;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: context.tokens.space.md,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(shopText(context, searching ? 'noNames' : 'noMatches')),
      StarBridgeActionButton(
        controlKey: const ValueKey('points-filter-clear'),
        onActivate: (_) => onClear(),
        child: Text(shopText(context, 'clearFilters')),
      ),
    ],
  );
}
