import 'package:flutter/widgets.dart';

import '../../design_system/theme/classic_font_scope.dart';
import '../../features/social_spaces/social_space_controls.dart';
import '../../features/social_spaces/social_spaces_page.dart';
import '../../features/social_spaces/social_spaces_controller.dart';
import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/remote_image_loader.dart';
import 'menu_relay_page_owner.dart';
import 'menu_relay_read_retry.dart';

/// C6 (D379 甲, D429 "能复用还是复用吧"): the client's own groups and rooms
/// page, on the relayed session, as the menu shows the main fleet and the
/// organizations. Management is greyed out with "do this in the main window";
/// the relay refuses it too. Nothing animates here.
final class MenuCoreRoomsContent implements MenuRelayPageContent {
  MenuCoreRoomsContent(this.session, this.owner) {
    retry = MenuRelayReadRetry(
      owner.relay,
      needed: () =>
          model.bridge.menuListNeedsRetry &&
          model.listError != null &&
          !model.listing,
      retry: () => model.refreshList(preserveError: true),
    );
    model = SocialSpacesController(
      BridgeSocialSpaces(session, captureMenuReadScope: retry.captureScope),
    );
    model.addListener(retry.sync);
    owner.relay.addListener(_syncVisibility);
  }
  final BridgeClientSession session;
  final MenuCoreRoomsOwner owner;
  late final SocialSpacesController model;
  late final MenuRelayReadRetry retry;
  final visible = ValueNotifier(false);
  bool _visible = false;
  void setVisible(bool value) {
    _visible = value;
    retry.setVisible(value);
    _syncVisibility();
  }

  void _syncVisibility() {
    visible.value =
        _visible && owner.relay.active && owner.relay.allowsOnlineTraffic;
    if (!visible.value) model.setActive(false);
  }

  /// The page rereads on show, on its own tick and on the Core chat hint.
  @override
  void refresh() {}

  /// The page's controller follows `account.changed` itself.
  @override
  void contextChanged() {
    model.bridge.menuListNeedsRetry = false;
    retry.reset();
  }

  @override
  void dispose() {
    retry.dispose();
    owner.relay.removeListener(_syncVisibility);
    model.removeListener(retry.sync);
    model.dispose();
    visible.dispose();
  }
}

final class MenuCoreRoomsOwner
    extends MenuRelayPageOwner<MenuCoreRoomsContent> {
  MenuCoreRoomsOwner(super.relay);
  MenuCoreRoomsContent? _visibleContent;
  @override
  void pageVerified(MenuCoreRoomsContent page) {
    _visibleContent?.setVisible(false);
    _visibleContent = page..setVisible(true);
  }

  @override
  void pageVerificationCancelled() {
    _visibleContent?.setVisible(false);
    _visibleContent = null;
  }

  @override
  MenuCoreRoomsContent create(
    BridgeClientSession session,
    RemoteImageLoader images,
  ) => MenuCoreRoomsContent(session, this);
}

/// Management that stays in the main window (greyed, never hidden).
const menuCoreRoomsClientOnly = {
  'create',
  'invite',
  'settings',
  'closeSpace',
  'remove',
  'transfer',
};

class MenuCoreRoomsPage extends StatelessWidget {
  const MenuCoreRoomsPage({super.key, required this.owner});
  final MenuCoreRoomsOwner owner;

  @override
  Widget build(BuildContext context) => SpaceClientOnlyScope(
    actions: menuCoreRoomsClientOnly,
    child: MenuRelayPage<MenuCoreRoomsContent>(
      owner: owner,
      // A relay failure is temporary; 'moved to main' is only the no-relay notice.
      unavailableKey: 'menu.overlay.window.roomsUnavailable',
      build: (context, content) => MediaQuery(
        // The menu runs no animation (bubble flow and entrance included).
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: ClassicFontScope(
          child: SocialSpacesPage(
            session: content.session,
            controller: content.model,
            menuVisible: content.visible,
          ),
        ),
      ),
    ),
  );
}
