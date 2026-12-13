import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'guide_copy.dart';
import 'guide_listing_demo.dart';
import 'guide_scope.dart';
import 'guide_tours.dart';
import 'guide_windows_notice.dart';

/// The "本页说明" pill in a page's bottom-right corner (D510): an accent ring
/// glyph, a label (icon only when narrow) and a dot while unseen.
class GuideCornerMarker extends StatefulWidget {
  GuideCornerMarker({
    required this.tip,
    required this.onActivate,
    this.open = false,
    this.compact = false,
  }) : super(key: ValueKey('guide-marker-$tip'));

  final String tip;
  final VoidCallback onActivate;

  /// The card is showing: the pill reads as pressed and the dot goes.
  final bool open;

  /// Narrow page: glyph only, the label moves to the tooltip.
  final bool compact;

  @override
  State<GuideCornerMarker> createState() => _GuideCornerMarkerState();
}

class _GuideCornerMarkerState extends State<GuideCornerMarker> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final copy = GuideCopy.of(context);
    final theme = Theme.of(context).textTheme;
    final label = copy.text('marker.label');
    final lit = widget.open || _hover;
    final height = t.density.compactControlHeight + t.space.xxs;
    final glyph = Container(
      width: 18,
      height: 18,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: t.colors.accent, width: 1.5),
      ),
      child: Text(
        'i',
        style: theme.labelSmall?.copyWith(
          color: t.colors.accent,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
    final pill = AnimatedContainer(
      duration: t.motion.pointerMicro,
      height: height,
      padding: EdgeInsetsDirectional.only(
        start: t.space.xs,
        end: widget.compact ? t.space.xs : t.space.sm + t.space.xxs,
      ),
      decoration: BoxDecoration(
        color: widget.open ? t.colors.accentSoft : t.surfaces.raised.fill,
        borderRadius: BorderRadius.circular(height / 2),
        border: Border.all(
          color: lit ? t.colors.accent : t.surfaces.raised.border,
          width: t.stroke.hairline,
        ),
        boxShadow: t.surfaces.floating.shadows,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          glyph,
          if (!widget.compact) ...[
            SizedBox(width: t.space.xs),
            Text(
              label,
              style: theme.labelMedium?.copyWith(
                color: lit ? t.colors.textPrimary : t.colors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
    return StarBridgeTooltip(
      message: widget.compact ? label : copy.text('tip.${widget.tip}.title'),
      // A passive hint never takes Escape from the page (review P2).
      consumeEscape: false,
      child: Semantics(
        button: true,
        label: label,
        child: FocusableActionDetector(
          mouseCursor: SystemMouseCursors.click,
          onShowHoverHighlight: (v) => setState(() => _hover = v),
          onShowFocusHighlight: (v) => setState(() => _focus = v),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                widget.onActivate();
                return null;
              },
            ),
          },
          child: GestureDetector(
            onTap: widget.onActivate,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                DecoratedBox(
                  // Keyboard focus ring only; a mouse click leaves none.
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(height / 2 + 3),
                    border: Border.all(
                      color: t.colors.focusRing.withValues(
                        alpha: _focus ? 1 : 0,
                      ),
                      width: t.stroke.focusWidth,
                    ),
                  ),
                  child: Padding(padding: const EdgeInsets.all(2), child: pill),
                ),
                if (!widget.open)
                  PositionedDirectional(
                    end: 1,
                    top: 1,
                    child: Container(
                      key: Key('guide-marker-${widget.tip}-unseen'),
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: t.colors.accent,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: t.surfaces.ground.fill,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GuideCornerCard extends StatelessWidget {
  GuideCornerCard({
    required this.tip,
    required this.hub,
    required this.notice,
    required this.onDismiss,
  }) : super(key: ValueKey('guide-card-$tip'));

  final String tip;
  final GuideHub hub;
  final bool notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final copy = GuideCopy.of(context);
    final text = Theme.of(context).textTheme;
    final space = context.tokens.space;
    final points = copy.maybe('tip.$tip.points')?.split('|') ?? const [];
    final note = copy.maybe('tip.$tip.note');
    final action = copy.maybe('tip.$tip.action');
    final t = context.tokens;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        decoration: BoxDecoration(
          color: t.surfaces.floating.fill,
          borderRadius: t.shape.medium,
          border: Border.all(
            color: t.surfaces.floating.border,
            width: t.stroke.hairline,
          ),
          boxShadow: t.surfaces.floating.shadows,
        ),
        child: ClipRRect(
          borderRadius: t.shape.medium,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: t.colors.accent, width: 3),
              ),
            ),
            child: SingleChildScrollView(
              padding: EdgeInsetsDirectional.fromSTEB(
                space.md + space.xxs,
                space.md,
                space.md,
                space.sm + space.xxs,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          copy.text('marker.label'),
                          style: text.labelSmall?.copyWith(
                            color: t.colors.accent,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: space.xxs),
                  Text(
                    copy.text('tip.$tip.title'),
                    style: text.titleSmall?.copyWith(
                      color: t.colors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (points.isNotEmpty) ...[
                    SizedBox(height: space.xs),
                    for (final point in points)
                      Padding(
                        padding: EdgeInsets.only(bottom: space.xxs),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: EdgeInsets.only(top: 7, right: space.xs),
                              child: Container(
                                width: 4,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: t.colors.textDisabled,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                point,
                                style: text.bodySmall?.copyWith(
                                  color: t.colors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                  if (note != null) ...[
                    SizedBox(height: space.xxs),
                    Text(
                      note,
                      style: text.bodySmall?.copyWith(
                        color: t.colors.textDisabled,
                      ),
                    ),
                  ],
                  if (notice) ...[
                    SizedBox(height: space.sm),
                    GuideWindowsNoticeCard(hub: hub),
                  ],
                  SizedBox(height: space.sm),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                      spacing: space.xs,
                      runSpacing: space.xs,
                      alignment: WrapAlignment.end,
                      children: [
                        if (guideTours.containsKey(tip))
                          StarBridgeActionButton(
                            controlKey: Key('guide-tip-$tip-tour'),
                            kind: StarBridgeActionKind.quiet,
                            onActivate: (_) {
                              hub.controller.markSeen('tip.$tip');
                              hub.start(tip);
                            },
                            child: Text(copy.text('tip.tour')),
                          ),
                        if (action != null)
                          StarBridgeActionButton(
                            controlKey: Key('guide-tip-$tip-action'),
                            kind: StarBridgeActionKind.quiet,
                            onActivate: (_) {
                              if (tip == 'market') {
                                showGuideListingDemo(context);
                              } else if (tip == 'fleet' || tip == 'profile') {
                                hub.controller.markSeen('tip.$tip');
                                hub.navigate('/settings/privacy');
                              }
                            },
                            child: Text(action),
                          ),
                        StarBridgeActionButton(
                          controlKey: Key('guide-tip-$tip-dismiss'),
                          kind: StarBridgeActionKind.primary,
                          onActivate: (_) => onDismiss(),
                          child: Text(copy.text('tip.gotIt')),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
