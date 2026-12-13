import 'package:flutter/material.dart';

/// The card rows of the achievement hall, built on demand so that only the
/// cards in view exist (user 12-04: performance). Cards share the width the
/// row really gets, so a row can neither overflow nor stop short.
class AchievementHallRows extends StatelessWidget {
  const AchievementHallRows({
    required this.count,
    required this.columns,
    required this.gap,
    required this.tile,
    this.reach = -1,
    super.key,
  });

  final int count;
  final int columns;
  final double gap;
  final IndexedWidgetBuilder tile;

  /// A card that must exist even off screen; rows through it are built at once.
  final int reach;

  Widget _row(BuildContext context, int row) =>
      _FocusKeptRow(child: _rowContent(context, row));

  Widget _rowContent(BuildContext context, int row) => Padding(
    padding: EdgeInsets.only(bottom: gap),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: gap,
      children: [
        // Empty cells keep a short last row on the same columns.
        for (var i = row * columns; i < (row + 1) * columns; i++)
          Expanded(child: i < count ? tile(context, i) : const SizedBox()),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final total = (count + columns - 1) ~/ columns;
    final head = reach < 0 ? 0 : reach ~/ columns + 1;
    return SliverMainAxisGroup(
      slivers: [
        if (head > 0)
          SliverToBoxAdapter(
            child: Column(
              children: [for (var i = 0; i < head; i++) _row(context, i)],
            ),
          ),
        SliverList.builder(
          itemCount: total - head,
          itemBuilder: (context, i) => _row(context, head + i),
        ),
      ],
    );
  }
}

/// Only a row with keyboard focus survives scrolling out of the cache.
class _FocusKeptRow extends StatefulWidget {
  const _FocusKeptRow({required this.child});

  final Widget child;

  @override
  State<_FocusKeptRow> createState() => _FocusKeptRowState();
}

class _FocusKeptRowState extends State<_FocusKeptRow>
    with AutomaticKeepAliveClientMixin {
  bool _focused = false;

  @override
  bool get wantKeepAlive => _focused;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: (focused) {
        _focused = focused;
        updateKeepAlive();
      },
      child: widget.child,
    );
  }
}
