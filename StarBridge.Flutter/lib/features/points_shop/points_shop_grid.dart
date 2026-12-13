import 'package:flutter/widgets.dart';

/// Shop shelf grid that leaves no holes: the column count follows the item
/// count and the space, rows share one height, and a short last row widens
/// its cards when [fillLastRow] is set.
class PointsShopGrid extends StatelessWidget {
  const PointsShopGrid({
    required this.count,
    required this.itemBuilder,
    required this.minWidth,
    required this.maxColumns,
    required this.gap,
    this.fillLastRow = false,
    super.key,
  });

  final int count;
  final Widget Function(BuildContext context, int index, double width)
  itemBuilder;
  final double minWidth;
  final int maxColumns;
  final double gap;
  final bool fillLastRow;

  /// Widest count that fits; from four down to three when that leaves
  /// fewer holes (9 bubbles: 3 × 3, not 4 + 4 + 1). The last row stretches.
  static int columnsFor({
    required int count,
    required double width,
    required double minWidth,
    required int maxColumns,
    required double gap,
  }) {
    if (count <= 0) return 1;
    final fit = ((width + gap) / (minWidth + gap)).floor().clamp(1, maxColumns);
    var best = fit;
    int holes(int columns) => (columns - count % columns) % columns;
    if (fit > 3 && holes(fit - 1) < holes(fit)) best = fit - 1;
    return best.clamp(1, count);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final columns = columnsFor(
        count: count,
        width: width,
        minWidth: minWidth,
        maxColumns: maxColumns,
        gap: gap,
      );
      final cell = (width - gap * (columns - 1)) / columns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: gap,
        children: [
          for (var start = 0; start < count; start += columns)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: gap,
                children: [
                  for (
                    var index = start;
                    index < count && index < start + columns;
                    index++
                  )
                    itemBuilder(
                      context,
                      index,
                      fillLastRow && count - start < columns
                          ? (width - gap * (count - start - 1)) /
                                (count - start)
                          : cell,
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
