import 'package:flutter/material.dart';

import '../../design_system/scrolling/starbridge_edge_scroll.dart';

/// The hall's body under its head: 24 px side margins, notices on top and the
/// current page below.
///
/// The end margin is handed to the page through [StarBridgeEdgeScroll] so a
/// page that opts in with [edgeScroll] puts its scrollbar on the window's
/// right edge instead of 24 px inside it (user 11-27: "交易记录太靠左").
/// Other pages keep the old margin unchanged.
class MarketHallBody extends StatelessWidget {
  const MarketHallBody({
    required this.page,
    this.notices = const [],
    this.edgeScroll = false,
    super.key,
  });

  static const margin = 24.0;

  /// A page (or part of one) that keeps the hall's end margin. Inside it the
  /// margin is spent, so nested edge scroll views add nothing more.
  static Widget keepMargin(Widget child) => StarBridgeEdgeScroll.inset(
    child: StarBridgeEdgeScroll(end: 0, child: child),
  );

  final List<Widget> notices;
  final Widget page;
  final bool edgeScroll;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: margin),
    child: StarBridgeEdgeScroll(
      end: margin,
      child: Column(
        children: StarBridgeEdgeScroll.insetChildren([
          ...notices,
          const SizedBox(height: 4),
          Expanded(child: edgeScroll ? page : keepMargin(page)),
        ]),
      ),
    ),
  );
}
