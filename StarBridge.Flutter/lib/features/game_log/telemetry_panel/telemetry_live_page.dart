import 'package:flutter/widgets.dart';

import '../game_telemetry_port.dart';

class TelemetryLivePage extends StatelessWidget {
  const TelemetryLivePage({required this.port, super.key});

  final GameTelemetryPort port;

  static Future<void> open(BuildContext context, GameTelemetryPort port) =>
      Future<void>.value();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
