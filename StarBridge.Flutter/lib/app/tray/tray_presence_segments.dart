import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_cascading_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../presence/manual_presence.dart';
import '../presence/manual_presence_menu.dart';

/// 0.7.4 TODO 24 (tray B): the three presence choices as one segmented row.
/// The entries come from [manualPresenceEntries], the same list the avatar
/// menu and the 0.7.3 tray dropdown use, so selection, availability, restore
/// online and offline mode keep exactly the same rules and wording.
class TrayPresenceSegments extends StatelessWidget {
  const TrayPresenceSegments({required this.controller, super.key});
  final ManualPresenceController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final tokens = context.tokens;
      final entries = manualPresenceEntries(context, controller);
      final feedback = manualPresenceMenuFeedback(context, controller);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DecoratedBox(
            key: const Key('tray-presence-segments'),
            decoration: BoxDecoration(
              borderRadius: tokens.shape.small,
              border: Border.all(
                color: tokens.surfaces.raised.border,
                width: tokens.stroke.hairline,
              ),
            ),
            child: Row(
              children: [
                for (final (index, entry) in entries.indexed) ...[
                  if (index > 0)
                    SizedBox(
                      width: tokens.stroke.hairline,
                      height: 28,
                      child: ColoredBox(color: tokens.surfaces.raised.border),
                    ),
                  Expanded(child: _Segment(entry: entry)),
                ],
              ],
            ),
          ),
          ?feedback,
        ],
      );
    },
  );
}

class _Segment extends StatelessWidget {
  const _Segment({required this.entry});
  final StarBridgeCascadeEntry entry;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final selected = entry.selected ?? false;
    final activate = entry.onActivate;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: DecoratedBox(
        key: ValueKey('tray-presence-segment-${entry.id}'),
        decoration: BoxDecoration(
          color: selected ? tokens.colors.accent.withValues(alpha: .14) : null,
          borderRadius: tokens.shape.small,
          border: selected
              ? Border.all(color: tokens.colors.accent, width: 1)
              : null,
        ),
        child: StarBridgeActionButton(
          controlKey: Key('tray-${entry.id}'),
          kind: StarBridgeActionKind.quiet,
          semanticLabel: entry.label,
          padding: EdgeInsets.symmetric(horizontal: tokens.space.xs),
          minHeight: 32,
          onActivate: activate == null
              ? null
              : (InteractionSource source) => activate(source),
          child: ExcludeSemantics(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (selected || entry.id != 'manual-presence-offline') ...[
                    DecoratedBox(
                      key: ValueKey('tray-presence-dot-${entry.id}'),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _color(tokens, entry.id),
                      ),
                      child: const SizedBox.square(dimension: 7),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    entry.label,
                    style: TextStyle(
                      color: activate == null
                          ? tokens.colors.textSecondary.withValues(alpha: .6)
                          : selected
                          ? tokens.colors.textPrimary
                          : tokens.colors.textSecondary,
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

  // Same colours as the avatar menu entries (manual_presence_menu.dart).
  static Color _color(StarBridgeTokens tokens, Object id) => switch (id) {
    'manual-presence-online' => tokens.colors.info,
    'manual-presence-offline' => tokens.colors.danger,
    _ => tokens.colors.offline,
  };
}
