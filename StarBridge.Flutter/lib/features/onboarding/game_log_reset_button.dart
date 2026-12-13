import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_danger_confirm.dart';
import 'onboarding_copy.dart';

class GameLogResetButton extends StatelessWidget {
  const GameLogResetButton({
    required this.copy,
    required this.enabled,
    required this.onConfirmed,
    super.key,
  });

  final OnboardingCopy copy;
  final bool enabled;
  final Future<bool> Function() onConfirmed;

  Future<void> _confirm(BuildContext context, InteractionSource source) async {
    final accepted = await showStarBridgeDangerConfirm(
      context,
      source: source,
      title: copy.text('resetLogSources'),
      message: copy.text('resetLogSources.confirmation'),
      actionLabel: copy.text('resetLogSources.action'),
    );
    if (!accepted || !context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final choiceCleared = await onConfirmed();
    if (choiceCleared && messenger?.mounted == true) {
      messenger!.showSnackBar(
        SnackBar(content: Text(copy.text('resetLogSources.statisticsCleared'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) => StarBridgeActionButton(
    controlKey: const Key('reset-log-sources'),
    onActivate: enabled ? (source) => _confirm(context, source) : null,
    child: Text(copy.text('resetLogSources')),
  );
}
