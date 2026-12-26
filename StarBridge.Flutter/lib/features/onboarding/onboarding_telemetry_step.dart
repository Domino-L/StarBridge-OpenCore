import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../game_log/game_telemetry_copy.dart';
import '../game_log/game_telemetry_panel.dart';
import '../game_log/game_telemetry_port.dart';

class OnboardingTelemetryStep extends StatefulWidget {
  const OnboardingTelemetryStep({required this.port, super.key});
  final GameTelemetryPort port;
  @override
  State<OnboardingTelemetryStep> createState() =>
      _OnboardingTelemetryStepState();
}

class _OnboardingTelemetryStepState extends State<OnboardingTelemetryStep> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    final s = GameTelemetryCopy.of(Localizations.localeOf(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ValueListenableBuilder<GameTelemetryState>(
          valueListenable: widget.port.state,
          builder: (_, state, _) => GameTelemetryOnboardingPanel(
            status: state.status,
            onShowHow: () => setState(() => expanded = !expanded),
          ),
        ),
        if (expanded)
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.howTitle, style: theme.titleMedium),
                for (final (i, line) in s.steps.indexed) ...[
                  SizedBox(height: t.space.sm),
                  GameTelemetryStep(number: i + 1, text: line),
                ],
                SizedBox(height: t.space.md),
                Text(
                  s.keepOff,
                  style: theme.bodySmall?.copyWith(
                    color: t.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
