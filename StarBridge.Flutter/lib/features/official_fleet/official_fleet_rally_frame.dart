import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/rally_notice_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'official_fleet_rally_notice_surface.dart';

enum RallyTone { live, ended, alert }

Widget rallyAction(
  BuildContext context, {
  required Key controlKey,
  required StarBridgeActionKind kind,
  required ValueChanged<InteractionSource>? onActivate,
  required String label,
}) {
  final palette = RallyNoticePalette.of(context);
  final text = Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 18);
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
  );
  return StarBridgeActionButton(
    controlKey: controlKey,
    kind: kind,
    onActivate: onActivate,
    nativeStyle: switch (kind) {
      StarBridgeActionKind.primary => FilledButton.styleFrom(
        backgroundColor: palette.primary,
        foregroundColor: palette.onPrimary,
        textStyle: text,
        shape: shape,
      ),
      StarBridgeActionKind.secondary => OutlinedButton.styleFrom(
        foregroundColor: palette.ink,
        backgroundColor: palette.secondary,
        side: BorderSide(color: palette.outline),
        textStyle: text,
        shape: shape,
      ),
      _ => TextButton.styleFrom(foregroundColor: palette.ink, textStyle: text),
    },
    // Interaction suites draw their own faces and ignore nativeStyle.
    child: Text(label, style: const TextStyle(fontSize: 18)),
  );
}

class RallyFrame extends StatelessWidget {
  const RallyFrame({
    required this.tone,
    required this.title,
    required this.event,
    required this.details,
    required this.actions,
    this.urgent = false,
    super.key,
  });
  final RallyTone tone;
  final String title, event;
  final List<String> details;
  final List<Widget> actions;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final colors = tokens.colors;
    final palette = RallyNoticePalette.of(context);
    final alert = tone == RallyTone.alert;
    final ended = tone == RallyTone.ended;
    final text = Theme.of(context).textTheme;
    final heading = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: text.titleLarge?.copyWith(
        fontSize: 18,
        fontWeight: FontWeight.bold,
        color: alert
            ? palette.title
            : ended
            ? colors.textSecondary
            : colors.warning,
      ),
    );
    final name = Text(
      event,
      key: alert ? null : const Key('official-fleet-rally-text-shown'),
      maxLines: alert ? 1 : null,
      overflow: alert ? TextOverflow.ellipsis : null,
      style: text.bodyLarge?.copyWith(
        fontSize: 18,
        color: alert ? palette.ink : colors.textPrimary,
      ),
    );
    final secondary = text.bodyMedium?.copyWith(
      fontSize: 15,
      color: alert ? palette.ink : colors.textSecondary,
    );
    final content = ConstrainedBox(
      constraints: BoxConstraints(minHeight: alert ? 64 : 52),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 16, vertical: alert ? 4 : 8),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final tail = <Widget>[
              for (final detail in details) Text(detail, style: secondary),
              ...actions,
            ];
            if (alert &&
                bounds.maxWidth >= 960 &&
                MediaQuery.textScalerOf(context).scale(18) <= 20) {
              return Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 12,
                children: [
                  Flexible(flex: 2, child: heading),
                  Flexible(flex: 3, child: name),
                  ...tail,
                ],
              );
            }
            return Wrap(
              alignment: WrapAlignment.center,
              runAlignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [heading, name, ...tail],
            );
          },
        ),
      ),
    );
    if (alert) {
      return OfficialFleetRallyNoticeSurface(
        palette: palette,
        urgent: urgent,
        child: content,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: SizedBox(
        width: double.infinity,
        child: rallyBand(
          surface: ended
              ? colors.textDisabled.withValues(alpha: .04)
              : colors.warningSoft.withValues(alpha: .78),
          line: ended ? colors.textDisabled : colors.warning,
          lineWidth: ended ? 1 : 1.5,
          child: content,
        ),
      ),
    );
  }
}
