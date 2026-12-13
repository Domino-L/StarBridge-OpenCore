import 'package:flutter/material.dart';

import '../../features/overlay_settings/overlay_settings_feature.dart';
import '../../features/settings/local_privacy_page.dart';
import '../../features/settings/notification_editor_frame.dart';
import '../../platform/lifecycle/application_lifecycle_port.dart';
import '../../platform/window/method_channel_menu_window_lifetime.dart';
import '../composition/app_composition.dart';
import '../preferences/app_preferences_port.dart';
import 'application_close_behavior.dart';
import 'application_draft_exit.dart';

Future<void> handleApplicationCloseRequest({
  required bool Function() tryStart,
  required bool Function() isRouteBlocked,
  required AppComposition Function() readComposition,
  required BuildContext? Function() navigatorContext,
  required AppPreferencesPort preferences,
  required ApplicationLifecyclePort lifecycle,
  required MenuWindowLifetime menuLifetime,
  required bool Function() isMounted,
  required bool Function() canExit,
  required bool completelyExit,
  required void Function() onFinished,
  Future<bool> Function()? beforeExit,
}) async {
  if (!tryStart()) return;
  try {
    if (isRouteBlocked()) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    final privacy = readComposition().localPrivacy;
    if (!await confirmNotificationLeave(
      readComposition().notificationSettings,
    )) {
      await lifecycle.cancelCloseRequest();
      return;
    }
    if (privacy != null &&
        (privacy.dirty ||
            privacy.saving ||
            privacyPageLeaveGuards[privacy] != null)) {
      final context = navigatorContext();
      if (context == null ||
          !context.mounted ||
          !await confirmLocalPrivacyLeave(context, privacy)) {
        await lifecycle.cancelCloseRequest();
        return;
      }
    }
    if (completelyExit) {
      final context = navigatorContext();
      if (context == null ||
          !context.mounted ||
          !await confirmOverlayWorkspaceLeave(
            context,
            readComposition().overlaySettings,
          )) {
        await lifecycle.cancelCloseRequest();
        return;
      }
      if (beforeExit != null) {
        var prepared = false;
        try {
          prepared = await beforeExit();
        } on Object {
          prepared = false;
        }
        if (!prepared || !canExit()) {
          await lifecycle.cancelCloseRequest();
          return;
        }
      }
      if (!await confirmApplicationDraftExit(lifecycle, navigatorContext())) {
        await cancelCloseAfterDraftExit(lifecycle);
        return;
      }
      await menuLifetime.completeExit();
      await lifecycle.exitApplication();
      return;
    }
    await applyApplicationCloseBehavior(
      preferences: preferences,
      lifecycle: lifecycle,
      menuLifetime: menuLifetime,
      navigatorContext: navigatorContext(),
      mounted: isMounted,
      isQuiet: () => readComposition().globalQuiet.value.active,
    );
  } finally {
    onFinished();
  }
}
