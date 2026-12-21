import 'package:flutter/material.dart';

import '../../design_system/surfaces/slanted_border.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_controller.dart';

bool pointsOwnedLike(PointsCardStatus status) =>
    status == PointsCardStatus.owned ||
    status == PointsCardStatus.ownedByDefault;

/// Card frame with the store hover: border brightens, tier edge on top.
class PointsHoverFrame extends StatefulWidget {
  const PointsHoverFrame({
    required this.builder,
    this.width,
    this.height,
    this.edge,
    super.key,
  });

  final Widget Function(bool hover) builder;
  final double? width, height;

  /// Tier color for the 2px top edge; null for owned / muted cards.
  final Color? edge;

  @override
  State<PointsHoverFrame> createState() => _PointsHoverFrameState();
}

class _PointsHoverFrameState extends State<PointsHoverFrame> {
  var _hover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final surface = tokens.surfaces.resolve(SurfaceRole.raised);
    final edge = widget.edge;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: widget.width,
        height: widget.height,
        foregroundDecoration: BoxDecoration(
          borderRadius: tokens.shape.medium,
          border: Border.all(
            color: _hover
                ? tokens.colors.accent.withValues(alpha: .75)
                : surface.border,
            width: _hover ? 1.6 : tokens.stroke.regular,
          ),
        ),
        decoration: BoxDecoration(
          color: _hover
              ? Color.alphaBlend(
                  tokens.colors.textPrimary.withValues(alpha: 0.03),
                  surface.fill,
                )
              : surface.fill,
          borderRadius: tokens.shape.medium,
        ),
        child: ClipRRect(
          borderRadius: tokens.shape.medium,
          child: Stack(
            children: [
              widget.builder(_hover),
              if (edge != null)
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: Container(height: 2, color: edge),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class PointsTag extends StatelessWidget {
  const PointsTag(
    this.label, {
    required this.color,
    this.solid = false,
    super.key,
  });

  final String label;
  final Color color;

  /// Filled tag with dark text (on art); otherwise tinted with colored text.
  final bool solid;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
    decoration: ShapeDecoration(
      color: solid ? color : color.withValues(alpha: 0.14),
      shape: SlantedBorder(
        side: BorderSide(color: color.withValues(alpha: 0.5)),
      ),
    ),
    child: Text(
      label,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: solid ? Colors.black : color,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}
