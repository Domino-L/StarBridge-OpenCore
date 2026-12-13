import 'package:flutter/material.dart';

import '../../design_system/scrolling/starbridge_edge_scroll.dart';

/// Settings scroll area. The global scroll behavior puts the scrollbar in its
/// own lane on the panel edge and shows it on hover (D319); the end padding
/// keeps the controls where they were.
class MenuSettingsScroll extends StatefulWidget {
  const MenuSettingsScroll({super.key, required this.child});
  final Widget child;

  @override
  State<MenuSettingsScroll> createState() => _MenuSettingsScrollState();
}

class _MenuSettingsScrollState extends State<MenuSettingsScroll> {
  final controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StarBridgeEdgeScroll(
    end: 24,
    child: Builder(
      builder: (context) => SingleChildScrollView(
        controller: controller,
        primary: false,
        padding: StarBridgeEdgeScroll.padding(
          context,
          bottom: 16,
        ).add(const EdgeInsetsDirectional.only(start: 16)),
        child: widget.child,
      ),
    ),
  );
}
