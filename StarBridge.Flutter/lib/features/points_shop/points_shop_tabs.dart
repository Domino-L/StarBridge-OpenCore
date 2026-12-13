import 'package:flutter/material.dart';

import '../../design_system/surfaces/slanted_border.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// Section tabs above the shelves: 我的 / 全部 / 面罩外观 / 展柜格子 / 庆祝外观 /
/// 小件, each with its count. `null` means 全部. 我的 (D415) comes first.
class PointsShopTabs extends StatelessWidget {
  const PointsShopTabs({
    required this.selected,
    required this.counts,
    required this.onSelect,
    required this.discountSelected,
    required this.discountCount,
    required this.onSelectDiscount,
    this.mineCount,
    this.mineSelected = false,
    this.onSelectMine,
    super.key,
  });

  final PointsItemKind? selected;
  final Map<PointsItemKind, int> counts;
  final ValueChanged<PointsItemKind?> onSelect;
  final bool discountSelected;
  final int discountCount;
  final VoidCallback onSelectDiscount;

  /// Owned looks; null hides 我的 (shop not loaded).
  final int? mineCount;
  final bool mineSelected;
  final VoidCallback? onSelectMine;

  @override
  Widget build(BuildContext context) {
    final total = counts.values.fold(0, (a, b) => a + b);
    return Wrap(
      spacing: context.tokens.space.xs,
      runSpacing: context.tokens.space.xs,
      children: [
        if (mineCount case final mine? when onSelectMine != null)
          _Tab(
            label: shopText(context, 'mine'),
            count: mine,
            selected: mineSelected,
            onTap: onSelectMine!,
            tabKey: const ValueKey('points-tab-mine'),
          ),
        _Tab(
          label: shopText(context, 'all'),
          count: total,
          selected: selected == null && !discountSelected && !mineSelected,
          onTap: () => onSelect(null),
          tabKey: const ValueKey('points-tab-all'),
        ),
        if (discountCount > 0)
          _Tab(
            label: shopText(context, 'discountLimited'),
            count: discountCount,
            selected: discountSelected && !mineSelected,
            onTap: onSelectDiscount,
            tabKey: const ValueKey('points-tab-discount'),
          ),
        for (final kind in pointsShelfOrder)
          if (kind != PointsItemKind.chatBubble || (counts[kind] ?? 0) > 0)
            _Tab(
              label: pointsShelfTitle(context, kind),
              count: counts[kind] ?? 0,
              selected: selected == kind && !mineSelected,
              onTap: () => onSelect(kind),
              tabKey: ValueKey('points-tab-${kind.name}'),
              // D489: an empty shelf stays visible, greyed, saying why.
              empty: (counts[kind] ?? 0) == 0,
            ),
      ],
    );
  }
}

class _Tab extends StatefulWidget {
  const _Tab({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
    required this.tabKey,
    this.empty = false,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final Key tabKey;
  final bool empty;

  @override
  State<_Tab> createState() => _TabState();
}

class _TabState extends State<_Tab> {
  var _hover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final accent = tokens.colors.accent;
    final selected = widget.selected;
    final text = Theme.of(context).textTheme.labelLarge;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: widget.tabKey,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.md,
            vertical: tokens.space.xs + 2,
          ),
          decoration: ShapeDecoration(
            color: selected
                ? accent.withValues(alpha: 0.16)
                : _hover
                ? tokens.colors.textPrimary.withValues(alpha: 0.06)
                : Colors.transparent,
            shape: SlantedBorder(
              side: BorderSide(
                color: selected
                    ? accent.withValues(alpha: 0.7)
                    : tokens.colors.textPrimary.withValues(alpha: 0.12),
                width: tokens.stroke.hairline,
              ),
            ),
          ),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: widget.label),
                TextSpan(
                  text: widget.empty
                      ? '  ${shopText(context, 'coming')}'
                      : '  ${widget.count}',
                  style: TextStyle(
                    color: selected ? accent : tokens.colors.textDisabled,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            style: text?.copyWith(
              color: selected
                  ? tokens.colors.textPrimary
                  : widget.empty
                  ? tokens.colors.textDisabled
                  : tokens.colors.textSecondary,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}
