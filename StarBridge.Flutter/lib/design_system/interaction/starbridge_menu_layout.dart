import 'package:flutter/widgets.dart';

/// Places a flat menu next to its anchor, or at a pointer position when
/// [anchor] is an empty rectangle (a right-click). Internal to the menu
/// family; callers use StarBridgeMenuAnchor.
class StarBridgeMenuLayout extends SingleChildLayoutDelegate {
  const StarBridgeMenuLayout(
    this.anchor, {
    required this.above,
    required this.onPlacement,
    required this.rtl,
    required this.availableHeight,
    required this.matchAnchorWidth,
    this.maximumSize,
  });
  final Rect anchor;
  final bool above, rtl;
  final ValueChanged<bool> onPlacement;
  final double availableHeight;
  final bool matchAnchorWidth;
  final Size? maximumSize;

  bool get _atPoint => anchor.isEmpty;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: matchAnchorWidth
            ? anchor.width.clamp(
                0,
                (constraints.maxWidth - 16).clamp(0, double.infinity),
              )
            : 0,
        maxWidth: matchAnchorWidth
            ? anchor.width.clamp(
                0,
                (constraints.maxWidth - 16).clamp(0, double.infinity),
              )
            : (constraints.maxWidth - 16).clamp(0, maximumSize?.width ?? 340),
        maxHeight: availableHeight.clamp(
          0,
          (constraints.maxHeight - 16).clamp(
            0,
            maximumSize?.height ?? double.infinity,
          ),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var x = rtl ? anchor.right - childSize.width : anchor.left;
    if (_atPoint) {
      // At the pointer the menu opens away from the window edge, the way
      // desktop context menus do, instead of sliding under the cursor.
      final start = anchor.left;
      final fitsAfter = start + childSize.width <= size.width - 8;
      final fitsBefore = start - childSize.width >= 8;
      x = rtl
          ? (fitsBefore || !fitsAfter ? start - childSize.width : start)
          : (fitsAfter || !fitsBefore ? start : start - childSize.width);
    }
    final gap = _atPoint ? 2.0 : 6.0;
    final belowSpace = (size.height - anchor.bottom - 14).clamp(
      0.0,
      double.infinity,
    );
    final aboveSpace = (anchor.top - 14).clamp(0.0, double.infinity);
    final placeAbove = childSize.height > belowSpace && aboveSpace > belowSpace;
    onPlacement(placeAbove);
    final y = placeAbove
        ? anchor.top - gap - childSize.height
        : anchor.bottom + gap;
    return Offset(
      x.clamp(8, (size.width - childSize.width - 8).clamp(8, double.infinity)),
      y.clamp(
        8,
        (size.height - childSize.height - 8).clamp(8, double.infinity),
      ),
    );
  }

  @override
  bool shouldRelayout(StarBridgeMenuLayout old) =>
      old.anchor != anchor ||
      old.above != above ||
      old.rtl != rtl ||
      old.matchAnchorWidth != matchAnchorWidth ||
      old.maximumSize != maximumSize ||
      old.availableHeight != availableHeight;
}

/// A plain menu label centred in its suite row. SuitePressable leaves layout
/// to the caller, so a bare Text filled the 40 px row and painted at its top
/// (12-03 feedback 10 "上紧下松"; the rail bar looked misaligned with it).
Widget starBridgeMenuRowLabel(Widget label) => Align(
  alignment: AlignmentDirectional.centerStart,
  widthFactor: 1,
  heightFactor: 1,
  child: label,
);
