import '../../features/personal_profile/profile_card_wallpaper.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';

import '../../features/personal_profile/personal_profile_models.dart';

import 'app_composition.dart';
import 'account_menu_motion.dart';

import '../feature_registry.dart';
import '../runtime/game_recognition_notice.dart';
import '../shell/chrome/shell_chrome_projection.dart';
import '../shell/shell_layout_mode.dart';
import '../shell/shell_navigation_controller.dart';
import '../../features/points_shop/points_balance.dart';
import '../../features/points_shop/points_intro_store.dart';
import '../../features/points_shop/points_scope.dart';
import '../../features/points_shop/points_balance_capsule.dart';
import '../../features/settings/application_update_dialog.dart';
import '../../features/settings/application_update_status.dart';
import '../shell/widgets/application_update_indicator.dart';
import '../shell/widgets/game_recognition_indicator.dart';
import '../shell/widgets/sharing_status_indicator.dart';
import '../shell/widgets/shell_top_bar.dart';
import '../shell/widgets/global_quiet_top_bar.dart';

/// Presentation wiring only. Navigation and account command owners are borrowed.
ShellTopBar composeShellTopBar({
  required AppComposition composition,
  required FeatureDescriptor selected,
  String? titleKey,
  required ShellChromeProjection projection,
  required ShellLayoutMode mode,
  required ValueChanged<FeatureDescriptor> onSelect,
  Future<void> Function(FeatureDescriptor)? onPrepareWindow,
  required VoidCallback onPrivacy,
  NavigationInteraction interaction = NavigationInteraction.keyboard,
  BuildContext? context,
  PointsBalanceSource? pointsBalance,
  PointsIntroStore? pointsIntro,
  VoidCallback? onOpenPointsShop,
  Widget? brand,
}) {
  // Balance presentation survives loss of shop capabilities (signed-out host).
  final scope = context?.dependOnInheritedWidgetOfExactType<PointsScope>();
  pointsBalance ??= scope?.balance;
  pointsIntro ??= scope?.intro;
  if (scope?.enabled == true) {
    onOpenPointsShop ??= () {
      if (pointsShopAvailable(context!)) {
        onSelect(composition.features.byRoute(pointsShopRoute));
      }
    };
  }
  final session = composition.firstUseSession;
  final sharing = composition.shellIndicators.sharingStatus;
  return ShellTopBar(
    brand: brand,
    accountWallpaperId: _AccountWallpaperId(
      composition.personalProfile.projection,
    ),
    accountWallpaperBuilder: (id) =>
        ProfileCardWallpaper(id: id, visitor: false),
    selected: selected,
    titleKey: titleKey,
    interaction: interaction,
    topBarDestinations: composition.features.inRegion(NavigationRegion.topBar),
    accountMenuDestinations: composition.features.inRegion(
      NavigationRegion.accountMenu,
    ),
    projection: projection,
    shellChrome: composition.shellChrome,
    mode: mode,
    onSelect: onSelect,
    onPrepareWindow: onPrepareWindow,
    onAccountLogin: () =>
        onSelect(composition.features.byRoute('/settings/account')),
    onAccountLogout: composition.logoutFromMenu,
    onAccountIssueAction: composition.resolveIssueFromMenu,
    onAuthorizationUpgrade: composition.updateAuthorizationFromMenu,
    windowChrome: composition.windowChrome,
    quietIndicator: GlobalQuietTopBar(source: composition.globalQuiet),
    pointsIndicator: pointsBalance == null
        ? null
        : PointsBalanceCapsule(
            source: pointsBalance,
            iconOnly: mode == ShellLayoutMode.iconOnly,
            intro: pointsIntro,
            onOpen: onOpenPointsShop,
            onSignIn: () =>
                onSelect(composition.features.byRoute('/settings/account')),
          ),
    sharingIndicator: composeAccountIndicators(
      mode: mode,
      recognition: composition.shellIndicators.gameRecognition,
      update: session == null
          ? null
          : ApplicationUpdateAvailability.forSession(session),
      onOpenAccount: () =>
          onSelect(composition.features.byRoute('/settings/account')),
      onOpenUpdate: (context) => showApplicationUpdateDialog(context, session),
      sharing: sharing == null
          ? null
          : SharingStatusIndicator(
              monitor: sharing,
              compact: mode != ShellLayoutMode.wide,
              onOpenSettings: onPrivacy,
            ),
    ),
  );
}

Widget? composeAccountIndicators({
  required ShellLayoutMode mode,
  required ValueListenable<GameRecognitionNotice?>? recognition,
  required ValueListenable<String?>? update,
  required VoidCallback onOpenAccount,
  required ValueChanged<BuildContext> onOpenUpdate,
  Widget? sharing,
}) {
  if (recognition == null && update == null) return sharing;
  final compact = mode != ShellLayoutMode.wide;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (recognition != null)
        GameRecognitionIndicator(
          notice: recognition,
          compact: compact,
          onOpen: onOpenAccount,
        ),
      if (update != null)
        Builder(
          builder: (context) => ApplicationUpdateIndicator(
            version: update,
            compact: compact,
            onOpen: () => onOpenUpdate(context),
          ),
        ),
      ?sharing,
    ],
  );
}

/// Borrow the profile listenable without owning another subscription or state.
final class _AccountWallpaperId implements ValueListenable<String> {
  const _AccountWallpaperId(this.source);
  final ValueListenable<PersonalProfileProjection> source;

  @override
  String get value => source.value.wallpaperId;
  @override
  void addListener(VoidCallback listener) => source.addListener(listener);
  @override
  void removeListener(VoidCallback listener) => source.removeListener(listener);
}
