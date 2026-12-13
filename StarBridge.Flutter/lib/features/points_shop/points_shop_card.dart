import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/slanted_border.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_art.dart';
import 'points_shop_buy.dart';
import 'points_shop_controller.dart';
import '../../app/localization/app_strings.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// A single item in the RSI product-card shape (D216): the art fills the
/// card; a dark info panel along the bottom rises into a tab on the left
/// (an S-step, like the client's curve shape) carrying the category; tags
/// sit on the panel's top-right edge; a square action sits bottom-right.
class PointsShopCard extends StatelessWidget {
  const PointsShopCard({
    required this.item,
    required this.state,
    required this.width,
    required this.onRedeem,
    required this.onUse,
    this.bundleDiscount,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final double width;
  final ValueChanged<InteractionSource> onRedeem;
  final ValueChanged<InteractionSource> onUse;
  final int? bundleDiscount;

  static const _height = 244.0, _panel = 76.0, _tab = 24.0;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final presentation = pointsItemPresentations[item.id]!;
    final look = presentation.localize(AppStrings.of(context));
    final owned = pointsOwnedLike(state.status);
    final tier = pointsTierColor(
      presentation.tier,
      accent: tokens.colors.accent,
      muted: tokens.colors.textSecondary,
    );
    final panelColor = tokens.surfaces.resolve(SurfaceRole.raised).fill;
    return PointsHoverFrame(
      key: ValueKey('points-card-${item.id}'),
      width: width,
      height: _height,
      edge: owned ? null : tier,
      builder: (hover) => Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            bottom: _panel - 8,
            child: PointsItemArt(
              item: item,
              total: state.total,
              zoom: hover ? 1.06 : 1,
              muted: owned,
            ),
          ),
          // D388: tier light from the top and a fade so the art sinks into
          // the panel instead of ending on a hard line.
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -1.3),
                    radius: 1.2,
                    colors: [
                      tier.withValues(alpha: owned ? 0.05 : 0.22),
                      tier.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: _panel,
            height: 72,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      panelColor.withValues(alpha: 0),
                      panelColor.withValues(alpha: 0.85),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: _panel + _tab,
            child: CustomPaint(
              painter: _StepPanelPainter(
                fill: panelColor.withValues(alpha: 0.96),
                line: hover
                    ? tokens.colors.accent.withValues(alpha: 0.6)
                    : tokens.colors.textPrimary.withValues(alpha: 0.12),
                tabWidth: _tabFor(
                  context,
                  pointsShelfTitle(context, item.kind),
                ),
                tabHeight: _tab,
              ),
            ),
          ),
          if (state.showsDiscount(item))
            Positioned(
              top: tokens.space.sm,
              right: tokens.space.md,
              child: PointsDiscountBadge(
                item: item,
                bundleDiscount: bundleDiscount,
              ),
            ),
          Positioned(
            left: tokens.space.md,
            bottom: _panel + 5,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                StarBridgeIcon(_categoryIcon(item.kind), size: 14, color: tier),
                const SizedBox(width: 6),
                Text(
                  pointsShelfTitle(context, item.kind),
                  style: text.labelMedium?.copyWith(
                    color: tier,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: tokens.space.md,
            bottom: _panel + 8,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                if (owned)
                  PointsTag(
                    state.status == PointsCardStatus.owned
                        ? shopText(context, 'owned')
                        : shopText(context, 'default'),
                    color: tokens.colors.success,
                    solid: true,
                  ),
                if (item.isSlot && state.total != null)
                  PointsTag(
                    '${state.total} / ${item.max}',
                    color: tokens.colors.accent,
                    solid: true,
                  ),
              ],
            ),
          ),
          Positioned(
            left: tokens.space.md,
            right: tokens.space.md,
            bottom: tokens.space.sm,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: tokens.space.sm,
              children: [
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          look.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleLarge?.copyWith(
                            color: tokens.colors.textPrimary,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                            decoration: hover ? TextDecoration.underline : null,
                            decorationColor: tokens.colors.textSecondary,
                          ),
                        ),
                        PointsPurchaseStatus(
                          item: item,
                          state: state,
                          onArt: false,
                        ),
                      ],
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: width * 0.7),
                  child: PointsPurchaseActions(
                    inline: true,
                    item: item,
                    state: state,
                    button: PointsBuyButton(
                      item: item,
                      state: state,
                      useLabel: look.useLabel,
                      size: 48,
                      onRedeem: onRedeem,
                      onUse: onUse,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The tab hugs the category label (D388): inset + icon + gap + text +
  /// end pad; the S-step curve follows after it.
  double _tabFor(BuildContext context, String label) {
    final tokens = context.tokens;
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(fontWeight: FontWeight.w600),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final tab = tokens.space.md + 14 + 6 + painter.width + tokens.space.sm;
    painter.dispose();
    return tab.clamp(0, width * 0.6);
  }

  static StarBridgeIconSemantic _categoryIcon(PointsItemKind kind) =>
      switch (kind) {
        PointsItemKind.visor => StarBridgeIconSemantic.overlay,
        PointsItemKind.slot => StarBridgeIconSemantic.columns,
        PointsItemKind.celebration => StarBridgeIconSemantic.celebration,
        _ => StarBridgeIconSemantic.category,
      };
}

/// Bottom info panel whose left part rises into a tab through an S-step.
class _StepPanelPainter extends CustomPainter {
  _StepPanelPainter({
    required this.fill,
    required this.line,
    required this.tabWidth,
    required this.tabHeight,
  });

  final Color fill, line;
  final double tabWidth, tabHeight;

  Path _edge(Size size) {
    final curve = tabHeight * 1.7;
    return Path()
      ..moveTo(0, 0)
      ..lineTo(tabWidth, 0)
      ..cubicTo(
        tabWidth + curve * 0.5,
        0,
        tabWidth + curve * 0.5,
        tabHeight,
        tabWidth + curve,
        tabHeight,
      )
      ..lineTo(size.width, tabHeight);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final shape = _edge(size)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(shape, Paint()..color = fill);
    canvas.drawPath(
      _edge(size),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = line,
    );
  }

  @override
  bool shouldRepaint(_StepPanelPainter old) =>
      old.fill != fill || old.line != line || old.tabWidth != tabWidth;
}

bool pointsOwnedLike(PointsCardStatus status) =>
    status == PointsCardStatus.owned ||
    status == PointsCardStatus.ownedByDefault;

/// D489: one slim "即将上架" strip for all empty shelves.
class PointsComingSoonStrip extends StatelessWidget {
  const PointsComingSoonStrip({required this.kinds, super.key});

  final List<PointsItemKind> kinds;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final names = [for (final kind in kinds) pointsShelfTitle(context, kind)];
    return Container(
      key: const ValueKey('points-coming-soon'),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.lg,
        vertical: tokens.space.md,
      ),
      decoration: BoxDecoration(
        borderRadius: tokens.shape.medium,
        border: Border.all(
          color: tokens.colors.textPrimary.withValues(alpha: 0.08),
        ),
        color: tokens.colors.textPrimary.withValues(alpha: 0.02),
      ),
      child: Row(
        children: [
          Text(
            names.join(' · '),
            style: text.titleSmall?.copyWith(
              color: tokens.colors.textSecondary,
              fontWeight: FontWeight.w700,
            ),
          ),
          SizedBox(width: tokens.space.md),
          PointsTag(
            shopText(context, 'coming'),
            color: tokens.colors.textSecondary,
          ),
          SizedBox(width: tokens.space.md),
          Expanded(
            child: Text(
              shopText(context, 'comingShelf', {'kind': names.join(' / ')}),
              style: text.bodySmall?.copyWith(
                color: tokens.colors.textDisabled,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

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
        decoration: BoxDecoration(
          color: _hover
              ? Color.alphaBlend(
                  tokens.colors.textPrimary.withValues(alpha: 0.03),
                  surface.fill,
                )
              : surface.fill,
          border: Border.all(
            color: _hover
                ? tokens.colors.accent.withValues(alpha: 0.75)
                : surface.border,
            width: _hover ? 1.6 : tokens.stroke.regular,
          ),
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
