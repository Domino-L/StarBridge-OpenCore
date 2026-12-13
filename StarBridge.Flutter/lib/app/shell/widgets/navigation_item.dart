import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../design_system/interaction/starbridge_navigation_target.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../feature_registry.dart';
import '../../localization/app_strings.dart';
import '../shell_layout_mode.dart';
import 'attention_badge.dart';
import 'attention_detail_hover.dart';
import 'navigation_prefetch.dart';
import 'navigation_width_motion.dart';
import '../../../design_system/components/coming_soon.dart';

class ShellNavigationItem extends StatelessWidget {
  const ShellNavigationItem({
    required this.descriptor,
    required this.mode,
    required this.selected,
    required this.onPressed,
    required this.onKeyboardPressed,
    required this.onPrevious,
    required this.onNext,
    this.focusNode,
    this.sharedSelection = false,
    this.instantSelection = false,
    super.key,
  });

  final FeatureDescriptor descriptor;
  final ShellLayoutMode mode;
  final bool selected;
  final VoidCallback onPressed;
  final VoidCallback onKeyboardPressed;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final FocusNode? focusNode;
  final bool sharedSelection;

  /// The selection came from the keyboard: colours change at once, as the
  /// indicator does.
  final bool instantSelection;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final label = strings.text(descriptor.labelKey);
    final comingSoon =
        descriptor.availability == FeatureAvailability.comingSoon;
    final accessibleLabel = comingSoon
        ? '$label，${strings.text('deferredFeature.title')}'
        : label;
    final count = descriptor.attentionCount;
    final detail = descriptor.attentionDetail;
    Widget content(int value) => NavigationSelectionTween(
      selected: selected,
      instant: instantSelection,
      builder: (context, t) => _content(context, value, t, label, comingSoon),
    );
    Widget item(int value) => StarBridgeNavigationTarget(
      focusNode: focusNode,
      sharedSelection: sharedSelection,
      selected: selected,
      label: value > 0
          ? '$accessibleLabel, ${detail?.describe(context) ?? value}'
          : accessibleLabel,
      onPressed: onPressed,
      onKeyboardPressed: onKeyboardPressed,
      onPrevious: onPrevious,
      onNext: onNext,
      selectionStripe: PositionedDirectional(
        start: 0,
        top: tokens.space.sm,
        bottom: tokens.space.sm,
        child: Container(
          width: tokens.stroke.strong + tokens.stroke.regular,
          decoration: BoxDecoration(
            color: tokens.colors.accent,
            borderRadius: tokens.shape.pill,
          ),
        ),
      ),
      child: content(value),
    );
    // Option C: the count's breakdown beside the item. Collapsed, the card
    // also carries the label, so it replaces the tooltip there.
    Widget hover(int value) => detail == null
        ? item(value)
        : AttentionDetailHover(
            enabled:
                (mode != ShellLayoutMode.iconOnly ||
                    !(NavigationCollapseScope.maybeOf(context)?.hoverPeek ??
                        false)) &&
                (value > 0 || mode == ShellLayoutMode.iconOnly),
            detail: (context) => ListenableBuilder(
              listenable: detail.listenable,
              builder: (context, _) => detail.build(context, onPressed),
            ),
            child: item(value),
          );
    final keyboardReady = count == null
        ? hover(0)
        : ValueListenableBuilder<int>(
            valueListenable: count,
            key: ValueKey('activity-${descriptor.id}'),
            builder: (context, value, _) => hover(value),
          );
    if (mode != ShellLayoutMode.iconOnly ||
        (NavigationCollapseScope.maybeOf(context)?.hoverPeek ?? false)) {
      return NavigationPrefetch(
        prepare: descriptor.prefetch,
        child: keyboardReady,
      );
    }
    if (detail != null) {
      return NavigationPrefetch(
        prepare: descriptor.prefetch,
        child: keyboardReady,
      );
    }
    return NavigationPrefetch(
      prepare: descriptor.prefetch,
      child: StarBridgeTooltip(
        // D636: the name sits beside the rail, never over the next icon.
        placement: SuiteTooltipPlacement.end,
        message: accessibleLabel,
        excludeFromSemantics: true,
        child: keyboardReady,
      ),
    );
  }

  Widget _content(
    BuildContext context,
    int value,
    double t,
    String label,
    bool comingSoon,
  ) {
    final tokens = context.tokens;
    final color = Color.lerp(
      tokens.colors.textSecondary,
      tokens.colors.accent,
      t,
    )!;
    final icon = StarBridgeIcon(
      descriptor.icon,
      size: tokens.icons.medium,
      color: color,
    );
    return SizedBox(
      width: double.infinity,
      height: tokens.density.navigationItemHeight,
      child: Padding(
        // The icon keeps the open row's start inset when collapsed, so it
        // sits at the same x in both states however wide the rail lays the
        // row out (12-07: centring drifted left in the real client).
        padding: EdgeInsetsDirectional.symmetric(horizontal: tokens.space.sm),
        child: mode == ShellLayoutMode.iconOnly
            ? Stack(
                alignment: AlignmentDirectional.centerStart,
                children: [
                  icon,
                  if (value > 0)
                    PositionedDirectional(
                      top: 0,
                      end: 0,
                      child: IgnorePointer(child: AttentionCount(count: value)),
                    ),
                ],
              )
            : Row(
                children: [
                  icon,
                  SizedBox(width: tokens.space.sm),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      softWrap: false,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: color,
                        fontWeight: t >= 0.5
                            ? tokens.typography.emphasisWeight
                            : tokens.typography.bodyWeight,
                      ),
                    ),
                  ),
                  if (value > 0) ...[
                    SizedBox(width: tokens.space.xs),
                    AttentionCount(count: value),
                  ],
                  if (comingSoon) const ComingSoonBadge(),
                ],
              ),
      ),
    );
  }
}
