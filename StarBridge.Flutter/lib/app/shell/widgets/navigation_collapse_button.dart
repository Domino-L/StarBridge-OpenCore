import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../../design_system/interaction/starbridge_action_row.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';
import '../shell_layout_mode.dart';

/// The sidebar's single dock/collapse control.
class NavigationSidebarControls extends StatelessWidget {
  const NavigationSidebarControls({required this.iconsOnly, super.key});

  /// The sidebar is showing icons only right now.
  final bool iconsOnly;

  @override
  Widget build(BuildContext context) {
    final state = NavigationCollapseScope.maybeOf(context);
    if (state == null) return const SizedBox.shrink();
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    // D636 (12-06 用户定): collapsed, only the arrow, named 展开侧栏 by its
    // tooltip; open, the arrow and 收起侧栏 written beside it. The arrow
    // keeps the rail's icon slot in both states.
    final closed = state.collapsed && !state.hoverExpanded;
    final label = state.narrow
        ? strings.text('navigation.collapse.narrow')
        : strings.text(closed ? 'navigation.expand' : 'navigation.collapse');
    final muted = IconTheme.of(context).color ?? tokens.colors.textSecondary;
    final slot = ShellLayoutMode.iconOnly.navigationWidth(tokens.density);
    final row = SizedBox(
      height: tokens.density.navigationItemHeight,
      child: StarBridgeActionRow(
        controlKey: const Key('navigation-collapse'),
        semanticLabel: label,
        onActivate: (_, _) => state.onToggle(),
        child: ExcludeSemantics(
          child: Row(
            children: [
              SizedBox(
                width: slot,
                child: Center(
                  child: _SidebarGlyph(
                    closed ? _Glyph.expand : _Glyph.collapse,
                    color: muted,
                    size: tokens.icons.small,
                  ),
                ),
              ),
              if (!iconsOnly)
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    // One stable tree in both states, so a keyboard toggle keeps focus on
    // the row; open, the empty message shows no hint.
    return StarBridgeTooltip(
      placement: SuiteTooltipPlacement.end,
      message: iconsOnly ? label : '',
      excludeFromSemantics: true,
      child: row,
    );
  }
}

enum _Glyph { collapse, expand }

/// Double chevrons on the shared 24px stroked grid.
class _SidebarGlyph extends StatelessWidget {
  const _SidebarGlyph(this.glyph, {required this.color, required this.size});

  final _Glyph glyph;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    key: const Key('navigation-collapse-glyph'),
    dimension: size,
    child: CustomPaint(painter: _SidebarGlyphPainter(glyph, color)),
  );
}

class _SidebarGlyphPainter extends CustomPainter {
  const _SidebarGlyphPainter(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.square
      ..strokeJoin = StrokeJoin.miter;
    switch (glyph) {
      case _Glyph.collapse:
      case _Glyph.expand:
        if (glyph == _Glyph.expand) {
          canvas
            ..translate(24, 0)
            ..scale(-1, 1);
        }
        canvas.drawPath(
          Path()
            ..moveTo(12, 6)
            ..lineTo(6, 12)
            ..lineTo(12, 18)
            ..moveTo(18, 6)
            ..lineTo(12, 12)
            ..lineTo(18, 18),
          stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_SidebarGlyphPainter oldDelegate) =>
      oldDelegate.glyph != glyph || oldDelegate.color != color;
}
