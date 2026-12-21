import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../tokens/starbridge_tokens.dart';
import 'starbridge_action_button.dart';

/// One action of a [StarBridgeBatchBar].
@immutable
class StarBridgeBatchAction {
  const StarBridgeBatchAction({
    required this.label,
    required this.onActivate,
    this.kind = StarBridgeActionKind.secondary,
    this.controlKey,
    this.disabledReason,
  });

  final String label;

  /// Null greys the action out; say why in [disabledReason].
  final ValueChanged<InteractionSource>? onActivate;
  final StarBridgeActionKind kind;
  final Key? controlKey;
  final String? disabledReason;
}

/// The one batch-action bar (D791), shown above a list while rows are
/// selected: "已选 3 项" on the left, bordered actions on the right, and
/// "取消选择" last. Hidden (zero size) when [count] is 0.
///
/// Actions are bordered buttons (secondary / primary / danger), never quiet
/// text buttons (user 12-10).
class StarBridgeBatchBar extends StatelessWidget {
  const StarBridgeBatchBar({
    required this.count,
    required this.countLabel,
    required this.actions,
    required this.clearLabel,
    required this.onClear,
    this.clearKey,
    super.key,
  });

  final int count;

  /// e.g. (n) => '已选 $n 项'.
  final String Function(int count) countLabel;
  final List<StarBridgeBatchAction> actions;
  final String clearLabel;
  final ValueChanged<InteractionSource> onClear;
  final Key? clearKey;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final tokens = context.tokens;
    final theme = Theme.of(context);
    final selected = tokens.surfaces.selected;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        padding: EdgeInsetsDirectional.symmetric(
          horizontal: tokens.space.md,
          vertical: tokens.space.sm,
        ),
        decoration: BoxDecoration(
          color: selected.fill,
          borderRadius: tokens.shape.small,
          border: Border.all(color: selected.border),
        ),
        child: Wrap(
          spacing: tokens.space.sm,
          runSpacing: tokens.space.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.only(end: tokens.space.md),
              child: Text(countLabel(count), style: theme.textTheme.titleSmall),
            ),
            Wrap(
              spacing: tokens.space.sm,
              runSpacing: tokens.space.sm,
              children: [
                for (final action in actions)
                  Tooltip(
                    message: action.onActivate == null
                        ? action.disabledReason ?? ''
                        : '',
                    child: StarBridgeActionButton(
                      controlKey: action.controlKey,
                      kind: action.kind,
                      onActivate: action.onActivate,
                      child: Text(action.label),
                    ),
                  ),
                StarBridgeActionButton(
                  controlKey: clearKey,
                  onActivate: onClear,
                  child: Text(clearLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
