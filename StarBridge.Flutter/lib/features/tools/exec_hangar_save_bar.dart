import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'exec_hangar_controller.dart';

/// Keeps a dirty draft's explicit actions available while scrolling the form.
final class ExecHangarSaveBar extends StatelessWidget {
  const ExecHangarSaveBar({
    super.key,
    required this.busy,
    required this.conflict,
    required this.onSave,
    required this.onReset,
    this.saveFailure,
  });
  final bool busy, conflict;
  final ExecHangarSaveFailure? saveFailure;
  final VoidCallback onSave, onReset;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    String t(String key) => AppStrings.of(context).text('execHangar.$key');
    final message = switch (saveFailure) {
      ExecHangarSaveFailure.checking => 'saveChecking',
      ExecHangarSaveFailure.unconfirmed => 'saveUnconfirmed',
      _ when conflict => 'changedElsewhere',
      ExecHangarSaveFailure.hostBusy => 'saveHostBusy',
      ExecHangarSaveFailure.notSaved => 'saveNotSaved',
      _ => busy ? 'waitingResult' : 'draftChanged',
    };
    return Material(
      color: tokens.surfaces.chrome.fill,
      child: SafeArea(
        top: false,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: tokens.space.lg,
            vertical: tokens.space.sm,
          ),
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(color: tokens.surfaces.chrome.border),
            ),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: tokens.space.md,
            runSpacing: tokens.space.xs,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  t(message),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: saveFailure != null || conflict
                        ? tokens.colors.danger
                        : tokens.colors.warning,
                  ),
                ),
              ),
              Wrap(
                spacing: tokens.space.sm,
                children: [
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.quiet,
                    onActivate: busy ? null : (_) => onReset(),
                    child: Text(t('reset')),
                  ),
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.primary,
                    controlKey: const Key('exec-save'),
                    onActivate: busy || conflict ? null : (_) => onSave(),
                    child: Text(t('save')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
