import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../game_log/game_telemetry_port.dart';
import 'onboarding_controller.dart';
import 'onboarding_copy.dart';
import 'onboarding_models.dart';
import 'onboarding_page.dart';
import 'onboarding_port.dart';

typedef RegisterOnboardingClose = VoidCallback Function(
  Route<dynamic> route,
  Future<bool> Function() close,
);

/// Manual or StartupPromptQueue entry. The caller must supply a real Adapter.
/// There is deliberately no demo Adapter or installation guess in this route.
Future<void> openFirstUseSetup(
  BuildContext context,
  OnboardingPort port, {
  GameTelemetryPort? telemetry,
  Future<String?> Function()? setupSignIn,
  VoidCallback? onOpening,
  bool Function()? isCurrent,
  Widget Function(Widget header)? windowBar,
  RegisterOnboardingClose? registerWindowClose,
}) async {
  OnboardingReply? reply;
  try {
    reply = await port.read();
  } on Exception {
    // Keep the previous settings intact when the Host cannot be read.
  } on StateError {
    // A stale bridge observation can be retried from the original entry.
  }
  if (!context.mounted || isCurrent?.call() == false) return;
  if (reply?.canOpenFirstUseSetup != true) {
    final copy = OnboardingCopy(Localizations.localeOf(context));
    if (ScaffoldMessenger.maybeOf(context) != null) {
      showStarBridgeSnackBar(
        context,
        starBridgeTimedSnackBar(
          content: Text(
            copy.text(
              reply?.setupCompletedOrReturning == true
                  ? 'entryAlreadyConfigured'
                  : 'unavailable',
            ),
          ),
        ),
      );
    }
    return;
  }
  onOpening?.call();
  final controller = OnboardingController(
    port,
    skipWelcomeIntro: true,
    twoStepSetup: true,
    openingReply: reply,
  );
  late final MaterialPageRoute<void> route;
  route = MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/first-use'),
    builder: (routeContext) => OnboardingPage(
      controller: controller,
      setupSignIn: setupSignIn,
      telemetry: telemetry,
      isCurrent: () => route.isCurrent,
      registerWindowClose: registerWindowClose == null
          ? null
          : (close) => registerWindowClose(route, close),
      windowBar: windowBar,
      onClose: () => Navigator.of(routeContext).pop(),
    ),
  );
  try {
    await Navigator.of(context).push<void>(route);
  } finally {
    controller.dispose();
  }
}
