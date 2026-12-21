import 'package:flutter/material.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../platform/lifecycle/application_lifecycle_port.dart';
import '../../platform/window/method_channel_menu_window_lifetime.dart';
import '../localization/app_strings.dart';
import '../preferences/app_preferences_port.dart';
import 'application_lifecycle_prompts.dart';
import 'application_draft_exit.dart';

/// After every leave guard has passed: hide to the tray or exit, following the
/// saved behavior, and ask once on the very first close.
Future<void> applyApplicationCloseBehavior({
  required AppPreferencesPort preferences,
  required ApplicationLifecyclePort lifecycle,
  required MenuWindowLifetime menuLifetime,
  required BuildContext? navigatorContext,
  required bool Function() mounted,
  bool Function()? isQuiet,
  Future<void> Function()? silentUpdate,
  Future<bool> Function()? confirmExit,
}) async {
  final confirmed = preferences.projection.value.confirmed;
  if (confirmed == null) {
    if (confirmExit != null && !await confirmExit()) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    if (navigatorContext != null && !navigatorContext.mounted) return;
    if (!await confirmApplicationDraftExit(lifecycle, navigatorContext)) {
      await cancelCloseAfterDraftExit(lifecycle);
      return;
    }
    await menuLifetime.completeExit();
    await silentUpdate?.call();
    await lifecycle.exitApplication();
    return;
  }

  var behavior = confirmed.applicationBehavior.normalize();
  if (behavior.shouldPromptForCloseBehavior) {
    if (navigatorContext == null || !navigatorContext.mounted) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    final keepRunning = await showFirstCloseBehaviorPrompt(navigatorContext);
    if (keepRunning == null) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    behavior = behavior.copyWith(
      keepRunningInBackground: keepRunning,
      closeBehaviorChoiceMade: true,
    );
    if (!await preferences.setApplicationBehavior(behavior)) {
      await lifecycle.cancelCloseRequest();
      if (mounted() && navigatorContext.mounted) {
        ScaffoldMessenger.of(navigatorContext).showSnackBar(
          starBridgeTimedSnackBar(
            // The choice was not saved: an error (D41 tones).
            tone: ActionTone.danger,
            content: Text(
              AppStrings.of(navigatorContext)
                  .text('settings.lifecycle.close.saveFailed'),
            ),
          ),
        );
      }
      return;
    }
  }

  if (behavior.keepRunningInBackground) {
    final showHint = !behavior.backgroundHintShown;
    final quiet = isQuiet?.call() == true;
    await lifecycle.hideToTray(showHint: showHint && !quiet, quiet: quiet);
    if (showHint && !quiet) {
      await preferences.setApplicationBehavior(
        behavior.copyWith(backgroundHintShown: true),
      );
    }
  } else {
    if (confirmExit != null && !await confirmExit()) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    if (!await confirmApplicationDraftExit(
      lifecycle,
      navigatorContext != null && navigatorContext.mounted
          ? navigatorContext
          : null,
    )) {
      await cancelCloseAfterDraftExit(lifecycle);
      return;
    }
    await menuLifetime.completeExit();
    await silentUpdate?.call();
    await lifecycle.exitApplication();
  }
}
