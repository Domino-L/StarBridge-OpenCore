import '../../features/tools/blueprint_records_port.dart';

import 'dart:async';

import '../../features/tools/tools_feature.dart';
import '../../features/tools/catalog_port.dart';
import '../../features/tools/catalog_recent.dart';
import '../../features/tools/mission_records_port.dart';
import '../../features/tools/key_bindings_port.dart';
import '../../features/tools/key_bindings_labels.dart';
import '../../features/settings/notification_settings_module.dart';
import '../../features/settings/notification_settings_models.dart';
import '../../features/overlay_settings/bridge_overlay_workspace_adapter.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../../platform/window/menu_window_preferences.dart';
import '../../platform/catalog_recent_file_store.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../feature_registry.dart';
import '../../features/home/home_live_data.dart';
import 'catalog_recent_session.dart';

Iterable<FeatureDescriptor> composeToolsFeatures({
  required BridgeClientSession? session,
  required HomeLiveData homeData,
  required ConnectionModeControl? connectionMode,
  required NotificationSettingsModule notificationSettings,
}) {
  final recentCatalog = CatalogRecent(
    CatalogRecentFileStore.forDevice() ?? MemoryCatalogRecentStore(),
  );
  final recentSession = session == null
      ? null
      : CatalogRecentSession(session, recentCatalog);
  return createToolsFeatures(
    recent: recentCatalog,
    onShown: () {
      unawaited(recentSession?.resolve());
    },
    disposeRecent: () {
      if (recentSession == null) {
        recentCatalog.dispose();
      } else {
        recentSession.dispose();
      }
    },
    createBlueprintRecords: session == null
        ? null
        : () => openBlueprintRecords(session, connectionMode),
    createMissionRecords: session == null
        ? null
        : () => openMissionRecords(session, connectionMode),
    createCatalog: session == null
        ? null
        : () => BridgeCatalogPort(session, connectionMode),
    sharedHangar: homeData.hangar,
    sharedSnapshots: homeData.tools,
    createMenuPreferences:
        session == null ||
            !session.hostCapabilities.contains(
              'applicationPreferences.menu.update',
            )
        ? null
        : () => BridgeMenuWindowPreferences(session),
    createKeyBindings:
        session == null ||
            !session.hostCapabilities.contains('keyBindings.read')
        ? null
        : () => BridgeKeyBindings(session),
    shortcutsChanged: notificationSettings.projection,
    readShortcuts: session == null
        ? null
        : () async {
            final rally =
                notificationSettings.projection.value.settings?.rallyHotkeys ??
                defaultRallyHotkeys;
            return {
              ...fixedStarBridgeShortcuts,
              rally.accept,
              rally.decline,
              if ((await BridgeOverlayWorkspaceAdapter(session).read()).hotkey
                  case final hotkey? when hotkey.enabled)
                hotkey.binding,
            };
          },
  );
}
