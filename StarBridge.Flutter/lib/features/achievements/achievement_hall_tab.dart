import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// A category in the narrow strip: marked by its fill and outline, never by a
/// check mark (user 12-04).
class AchievementHallTab extends StatelessWidget {
  const AchievementHallTab({
    required this.buttonKey,
    required this.focus,
    required this.selected,
    required this.label,
    required this.onSelected,
    super.key,
  });

  final Key buttonKey;
  final FocusNode focus;
  final bool selected;
  final String label;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: StarBridgeActionButton(
          controlKey: buttonKey,
          focusNode: focus,
          // One kind for both states: only colours change, so selecting never
          // resizes the tab.
          nativeStyle: ButtonStyle(
            backgroundColor: WidgetStatePropertyAll(
              selected
                  ? colors.accent.withValues(alpha: .18)
                  : Colors.transparent,
            ),
            side: WidgetStatePropertyAll(
              BorderSide(color: selected ? colors.accent : Colors.transparent),
            ),
          ),
          onActivate: (_) => onSelected(),
          child: Text(label),
        ),
      ),
    );
  }
}
