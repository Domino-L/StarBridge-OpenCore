import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import 'achievement_order_control.dart';

/// D562 hall order: recent awards, catalogue order, or rarest first.
enum AchievementHallOrder { recent, catalog, rarity }

const _filters = {
  'all': 'achievements.all',
  'progress': 'achievements.inProgress',
  'earned': 'achievements.earned',
  'locked': 'achievements.locked',
};

/// What the page adds at the end of the hall's one toolbar row (user 12-04):
/// the totals, refresh and the idea button, with the width they take.
class AchievementToolbarActions {
  const AchievementToolbarActions({required this.width, required this.items});

  final double width;
  final List<Widget> items;
}

/// Search, filter, order and the page actions in one row. Filter and order
/// fold into drop-downs when the row is short, and the row wraps after that.
class AchievementHallToolbar extends StatelessWidget {
  const AchievementHallToolbar({
    required this.search,
    required this.onSearch,
    required this.total,
    required this.filter,
    required this.onFilter,
    required this.order,
    required this.onOrder,
    this.actions,
    super.key,
  });

  final TextEditingController search;
  final VoidCallback onSearch;
  final int total;
  final String filter;
  final ValueChanged<String> onFilter;
  final AchievementHallOrder order;
  final ValueChanged<AchievementHallOrder> onOrder;
  final AchievementToolbarActions? actions;

  static const _gap = 12.0;
  static const _searchWidth = 200.0;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final filters = [
      for (final f in _filters.entries)
        StarBridgeSegment(value: f.key, label: strings.text(f.value)),
    ];
    final orders = [
      StarBridgeSegment(
        value: AchievementHallOrder.recent,
        label: strings.text('achievements.recentOrder'),
      ),
      StarBridgeSegment(
        value: AchievementHallOrder.catalog,
        label: strings.text('achievements.catalogOrder'),
      ),
      StarBridgeSegment(
        value: AchievementHallOrder.rarity,
        label: strings.text('achievements.rarityOrder'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        final compactWidth = scaler.scale(AchievementOrderControl.compactWidth);
        final filterWidth = AchievementOrderControl.segmentedWidth(
          context,
          filters.map((s) => s.label),
        );
        final orderWidth = AchievementOrderControl.segmentedWidth(
          context,
          orders.map((s) => s.label),
        );
        final trailing = actions;
        final rest =
            _searchWidth + 3 * _gap + (trailing == null ? 0 : trailing.width);
        // The order folds first, then the filter.
        final orderCompact = rest + filterWidth + orderWidth > box.maxWidth;
        final filterCompact = rest + filterWidth + compactWidth > box.maxWidth;
        // Narrow rows (the menu overlay) give the search a line of its own.
        final narrow = box.maxWidth < 560;
        final controls = <Widget>[
          SizedBox(
            width: narrow ? box.maxWidth : _searchWidth,
            child: StarBridgeFieldFrame(
              builder: (_, focus) => TextField(
                key: const Key('achievement-hall-search'),
                focusNode: focus,
                controller: search,
                decoration: InputDecoration(
                  labelText: strings
                      .text('achievements.search')
                      .replaceAll('{count}', '$total'),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => onSearch(),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
          ),
          AchievementOrderControl<String>(
            controlKey: const Key('achievement-hall-filter'),
            label: strings.text('achievements.filterLabel'),
            compact: filterCompact,
            value: filter,
            onChanged: onFilter,
            segments: filters,
          ),
          AchievementOrderControl<AchievementHallOrder>(
            controlKey: const Key('achievement-hall-sort'),
            label: strings.text('achievements.sortLabel'),
            compact: orderCompact,
            value: order,
            onChanged: onOrder,
            segments: orders,
          ),
        ];
        final row = Wrap(
          spacing: _gap,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: controls,
        );
        return SizedBox(
          key: const Key('achievement-hall-controls'),
          width: box.maxWidth,
          child: trailing == null
              ? row
              : Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: _gap,
                  runSpacing: 10,
                  children: [
                    row,
                    Wrap(
                      spacing: _gap,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: trailing.items,
                    ),
                  ],
                ),
        );
      },
    );
  }
}
