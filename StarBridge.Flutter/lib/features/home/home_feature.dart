import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/feature_registry.dart';
import '../../app/presence/manual_presence.dart';
import '../../app/runtime/frame_governor.dart';
import '../../app/shell/chrome/shell_chrome_port.dart';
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
}) {
  late final shelfStore = WidgetsBinding.instance is StarBridgeBinding
      ? FileHomeShelfStore.forDevice()
      : null;
  return FeatureDescriptor(
    id: 'home',
    route: '/',
    labelKey: 'navigation.home',
    descriptionKey: 'navigation.home.description',
    icon: StarBridgeIconSemantic.home,
    navigationRegion: NavigationRegion.brand,
    order: 0,
    buildDestination: (_) => HomePage(
      chrome: chrome,
      rooms: rooms,
      presence: presence,
      shelfContributions: shelfContributions,
      shelfStore: shelfStore,
      liveData: liveData,
      dailySign: dailySign,
      coreSpaces: coreSpaces,
    ),
  );
}
