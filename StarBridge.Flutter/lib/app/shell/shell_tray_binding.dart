import 'package:flutter/foundation.dart';

import '../composition/app_composition.dart';
import '../feature_registry.dart';
import '../routing/notification_settings_route.dart';
import '../tray/tray_application_binding.dart';
import 'shell_navigation_controller.dart';

/// Selects a destination through the shell's normal navigation path.
typedef ShellTraySelect = Future<void> Function(
  FeatureDescriptor destination,
  NavigationInteraction interaction, {
  VoidCallback? onSelected,
  bool Function()? destinationCurrent,
});

/// The shell's tray binding (moved out of starbridge_shell.dart to keep it
/// under the 800-line architecture gate; behaviour unchanged).
TrayApplicationBinding createShellTrayBinding({
  required AppComposition Function() composition,
  required bool Function() mounted,
  required ShellTraySelect select,
  required FeatureDescriptor Function() selected,
}) {
  final current = composition();
  Future<void> openRoute(String route, bool Function() isCurrent) async {
    if (!mounted()) return;
    final destination = composition().features.byRoute(route);
    var wasSelected = false;
    await select(
      destination,
      NavigationInteraction.pointer,
      destinationCurrent: isCurrent,
      onSelected: () => wasSelected = true,
    );
    if (!mounted() || !wasSelected || !identical(selected(), destination)) {
      throw StateError('Navigation cancelled');
    }
  }

  return TrayApplicationBinding(
    preferences: current.preferences.projection,
    chrome: current.shellChrome.projection,
    overlay: current.overlaySettings,
    presence: current.manualPresence,
    // 0.7.4 TODO 24 (tray B): read-only sources for the person and "now"
    // rows; opening "now" reuses the same destination path as home cards.
    gameLog: current.gameLog,
    localPrivacy: current.localPrivacy,
    rally: current.officialFleet.rally,
    rooms: current.partyRooms,
    openRoute: openRoute,
    globalQuiet: current.globalQuiet,
    openQuietSettings: () async {
      final destination = current.features.byRoute(notificationSettingsRoute);
      bool isCurrent() =>
          mounted() &&
          identical(composition(), current) &&
          current.globalQuiet.available;
      await openRoute(notificationSettingsRoute, isCurrent);
      await destination.prepareExplicitOpen?.call()?.call(
        () => isCurrent() && identical(selected(), destination),
      );
    },
    openOverlaySettings: () async {
      if (!mounted()) return;
      final destination = composition().features.byRoute('/overlay');
      await select(destination, NavigationInteraction.pointer);
      if (!mounted() || !identical(selected(), destination)) {
        throw StateError('Navigation cancelled');
      }
    },
  );
}
