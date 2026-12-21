import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// Keep the final row aligned with the first. Build only visible rows.
class PointsShopGrid extends StatelessWidget {
  const PointsShopGrid({
    required this.kind,
    required this.width,
    required this.count,
    required this.itemBuilder,
    this.onViewAll,
    this.showTitle = false,
    super.key,
  });
  final PointsItemKind kind;
  final double width;
  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback? onViewAll;
  final bool showTitle;
  static int columnsFor(PointsItemKind kind, double width, double gap) {
    final (minimum, limit) = switch (kind) {
      PointsItemKind.visor => (300, 2),
      PointsItemKind.chatBubble => (170, 4),
      _ => (230, 3),
    };
    return ((width + gap) / (minimum + gap)).floor().clamp(1, limit);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final gap = tokens.space.md;
    final columns = columnsFor(kind, width, gap);
    final rows = onViewAll != null ? 1 : (count + columns - 1) ~/ columns;
    return SliverMainAxisGroup(
      slivers: [
        if (showTitle)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(bottom: gap),
              child: Row(
                spacing: tokens.space.sm,
                children: [
                  Flexible(
                    fit: FlexFit.tight,
                    child: Row(
                      spacing: tokens.space.sm,
                      children: [
                        Flexible(
                          child: Text(
                            pointsShelfTitle(context, kind),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Text(
                          shopText(context, 'itemCount', {'n': count}),
                          style: TextStyle(color: tokens.colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (onViewAll != null)
                    StarBridgeActionButton(
                      controlKey: ValueKey('points-view-all-${kind.name}'),
                      onActivate: (_) => onViewAll!(),
                      child: Text(shopText(context, 'viewAllShort')),
                    ),
                ],
              ),
            ),
          ),
        SliverList.builder(
          itemCount: rows,
          itemBuilder: (context, row) => Padding(
            padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: gap,
              children: [
                for (var i = row * columns; i < (row + 1) * columns; i++)
                  Expanded(
                    child: i < count
                        ? itemBuilder(context, i)
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
