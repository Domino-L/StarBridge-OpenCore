import 'package:flutter/widgets.dart';

import 'game_telemetry_panel.dart';
import 'game_telemetry_port.dart';
import 'telemetry_panel/telemetry_live_page.dart';

class GameTelemetrySettingsPage extends StatelessWidget {
  const GameTelemetrySettingsPage({required this.port, super.key});

  final GameTelemetryPort port;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<GameTelemetryState>(
    valueListenable: port.state,
    builder: (_, state, _) => GameTelemetryPanel(
      status: state.status,
      achievements: state.achievementsByTelemetry,
      inGameHint: state.inGameHint,
      onAchievementsChanged: port.setAchievementsByTelemetry,
      onInGameHintChanged: port.setInGameHint,
      onOpenPanel: () => TelemetryLivePage.open(context, port),
    ),
  );
}
