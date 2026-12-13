import 'package:flutter/material.dart';

import '../../app/shell/shell_layout_mode.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// The last line under the sidebar's few organizations: "全部组织 · N", which
/// opens the organizations page with the whole list.
class CommunityShortcutsAllRow extends StatelessWidget {
  const CommunityShortcutsAllRow({
    required this.count,
    required this.iconOnly,
    this.onActivate,
    super.key,
  });

  static const height = 40.0;
  final int count;
  final bool iconOnly;
  final void Function(BuildContext, InteractionSource)? onActivate;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final label = AppStrings.of(context)
        .text('communities.allOrganizations')
        .replaceAll('{count}', '$count');
    final muted = tokens.colors.textSecondary;
    final mark = SizedBox(
      width: 28,
      child: Center(
        child: StarBridgeIcon(
          StarBridgeIconSemantic.category,
          size: tokens.icons.small,
          color: muted,
        ),
      ),
    );
    final row = SizedBox(
      height: height,
      child: StarBridgeActionRow(
        controlKey: const Key('community-shortcuts-all'),
        semanticLabel: label,
        onActivate: onActivate,
        // The row's semantic label is the one thing a screen reader hears.
        child: ExcludeSemantics(
          child: Padding(
            // The mark sits in the rail's icon column (centre 30 px from the
            // sidebar edge), open, collapsed or peeking alike.
            padding: const EdgeInsetsDirectional.only(start: 8, end: 6),
            child: iconOnly
                ? Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: mark,
                  )
                : Row(
                    children: [
                      mark,
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: muted),
                        ),
                      ),
                      StarBridgeIcon(
                        StarBridgeIconSemantic.forward,
                        size: tokens.icons.small,
                        color: muted,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
    return iconOnly
        ? StarBridgeTooltip(
            placement: SuiteTooltipPlacement.end,
            message:
                (NavigationCollapseScope.maybeOf(context)?.hoverPeek ?? false)
                ? ''
                : label,
            excludeFromSemantics: true,
            child: row,
          )
        : row;
  }
}
