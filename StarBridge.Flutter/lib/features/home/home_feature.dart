import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/feature_registry.dart';
import '../../app/presence/manual_presence.dart';
import '../../app/routing/game_telemetry_route.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../app/runtime/frame_governor.dart';
import '../../app/shell/chrome/shell_chrome_port.dart';
import '../game_log/game_telemetry_home_notice.dart';
import '../game_log/game_telemetry_port.dart';
import '../party_rooms/party_rooms_module.dart';
import 'home_page.dart';
import 'home_live_data.dart';
import 'home_shelf_data.dart';
import 'home_shelf_preferences.dart';

FeatureDescriptor createHomeFeature(
  PartyRoomsModule rooms,
  ShellChromePort chrome, {
  ManualPresenceController? presence,
  ValueListenable<List<HomeShelfData>>? shelfContributions,
  HomeLiveData? liveData,
  ValueListenable<HomeDailySign?>? dailySign,
  bool coreSpaces = false,
  GameTelemetryPort? telemetry,
}) {
  late final shelfStore = WidgetsBinding.instance is StarBridgeBinding
      ? FileHomeShelfStore.forDevice()
      : null;

  HomePage page({Widget? notice}) => HomePage(
    chrome: chrome,
    rooms: rooms,
    presence: presence,
    shelfContributions: shelfContributions,
    shelfStore: shelfStore,
    liveData: liveData,
    dailySign: dailySign,
    coreSpaces: coreSpaces,
    notice: notice,
  );

  return FeatureDescriptor(
    id: 'home',
    route: '/',
    labelKey: 'navigation.home',
    descriptionKey: 'navigation.home.description',
    icon: StarBridgeIconSemantic.home,
    navigationRegion: NavigationRegion.brand,
    order: 0,
    buildDestination: (_) {
      final port = telemetry;
      if (port == null) return page();
      return ValueListenableBuilder<GameTelemetryState>(
        valueListenable: port.state,
        builder: (context, state, _) {
          if (!state.showHomeNotice ||
              Actions.maybeFind<OpenDestinationIntent>(context) == null) {
            return page();
          }
          return page(
            notice: GameTelemetryHomeNotice(
              onShowHow: () => Actions.invoke(context, gameTelemetrySettingsIntent),
              onClose: () async {
                try {
                  await port.dismissHomeNotice();
                } on Exception {
                  // Keep the notice available for retry until the Host confirms.
                }
              },
            ),
          );
        },
      );
    },
  );
}
