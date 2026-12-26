import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_filter_bar.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// The narrow strip uses the same selection and counts as the left rail.
class PointsShopTabs extends StatelessWidget {
  const PointsShopTabs({
    required this.selected,
    required this.counts,
    required this.onSelect,
    required this.discountSelected,
    required this.discountCount,
    required this.onSelectDiscount,
    required this.mineCount,
    required this.mineSelected,
    required this.onSelectMine,
    required this.ownership,
    required this.ownedCount,
    required this.onOwnership,
    required this.horizontal,
    super.key,
  });
  final PointsItemKind? selected;
  final Map<PointsItemKind, int> counts;
  final ValueChanged<PointsItemKind?> onSelect;
  final bool discountSelected, mineSelected, horizontal;
  final int discountCount, mineCount, ownedCount;
  final VoidCallback onSelectDiscount, onSelectMine;
  final ShopOwnership ownership;
  final ValueChanged<ShopOwnership> onOwnership;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final total = counts.values.fold(0, (a, b) => a + b);
    final browsing = !mineSelected && !discountSelected;
    Widget entry(
      String id,
      int count,
      bool active,
      VoidCallback onTap, {
      String? label,
    }) {
      final name = Text(
        shopText(context, label ?? id),
        style: TextStyle(
          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
        ),
      );
      return Semantics(
        selected: active,
        button: true,
        child: Material(
          color: active
              ? tokens.colors.accent.withValues(alpha: 0.16)
              : Colors.transparent,
          child: InkWell(
            key: ValueKey('points-tab-$id'),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: EdgeInsets.symmetric(horizontal: tokens.space.md),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    width: 3,
                    color: active ? tokens.colors.accent : Colors.transparent,
                  ),
                ),
              ),
              child: Row(
                mainAxisSize: horizontal ? MainAxisSize.min : MainAxisSize.max,
                spacing: tokens.space.xs,
                children: [
                  if (horizontal) name else Expanded(child: name),
                  Text(
                    '$count',
                    style: TextStyle(color: tokens.colors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final entries = [
      entry('mine', mineCount, mineSelected, onSelectMine),
      entry('all', total, browsing && selected == null, () => onSelect(null)),
      for (final kind in pointsShelfOrder)
        if (counts[kind]! > 0 ||
            ![
              PointsItemKind.small,
              PointsItemKind.background,
              PointsItemKind.chatBubble,
              // D1178: the free default celebration is never for sale.
              PointsItemKind.celebration,
            ].contains(kind))
          entry(
            kind.name,
            counts[kind]!,
            browsing && selected == kind,
            () => onSelect(kind),
          ),
      if (!horizontal) ...[
        SizedBox(height: tokens.space.lg),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tokens.space.md),
          child: Text(
            shopText(context, 'ownership'),
            style: Theme.of(context).textTheme.labelMedium,
          ),
        ),
      ],
      for (final option in [ShopOwnership.unowned, ShopOwnership.owned])
        entry(
          option.name,
          option == ShopOwnership.owned ? ownedCount : total - ownedCount,
          ownership == option,
          () => onOwnership(ownership == option ? ShopOwnership.all : option),
        ),
      if (discountCount > 0)
        entry(
          'discount',
          discountCount,
          discountSelected,
          onSelectDiscount,
          label: 'discountLimited',
        ),
    ];
    return horizontal
        ? Row(mainAxisSize: MainAxisSize.min, children: entries)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 2,
            children: entries,
          );
  }
}
