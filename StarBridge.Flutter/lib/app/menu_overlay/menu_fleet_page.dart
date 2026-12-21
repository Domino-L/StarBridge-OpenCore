import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../design_system/theme/classic_font_scope.dart';
import '../../features/official_fleet/bridge_official_fleet_adapter.dart';
import '../../features/official_fleet/bridge_official_fleet_communication_adapter.dart';
import '../../features/official_fleet/bridge_official_fleet_hangar_sharing.dart';
import '../../features/official_fleet/bridge_official_fleet_members_adapter.dart';
import '../../features/official_fleet/bridge_official_fleet_overview_adapter.dart';
import '../../features/official_fleet/bridge_official_fleet_shared_ships.dart';
import '../../features/official_fleet/unavailable_official_fleet_ships_adapter.dart';
import '../../features/official_fleet/official_fleet_module.dart';
import '../../features/official_fleet/official_fleet_activity_section.dart';
import '../../features/official_fleet/official_fleet_page.dart';
import '../../features/official_fleet/official_fleet_rally.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/remote_image_loader.dart';
import 'menu_relay_page_owner.dart';
import 'menu_relay_read_retry.dart';

/// The client's main fleet modules, built on the relayed session exactly as
/// the client builds them. Rally hotkeys stay with the client; the first
/// sharing choice is made there too (the menu passes no privacy controller).
/// The page is not "entered" here, so the automatic governance activation
/// runs only from the client.
final class MenuFleetContent implements MenuRelayPageContent {
  MenuFleetContent(BridgeClientSession session, this.owner) {
    final relay = owner.relay;
    _retry = MenuRelayReadRetry(
      relay,
      needed: () => _adapter.menuReadNeedsRetry,
      retry: () => refreshMenuFleet(module),
    );
    _adapter = BridgeOfficialFleetAdapter(
      session,
      captureMenuReadScope: _retry.captureScope,
    );
    final members = BridgeOfficialFleetMembersAdapter(session)
      ..bindConnectionMode(relay.hostMode);
    module = createOfficialFleetModule(
      _adapter,
      // Same r54 online and in-game counts as the client's main fleet page.
      BridgeOfficialFleetOverviewAdapter(session),
      members,
      UnavailableOfficialFleetShipsAdapter(),
      communicationFactory: (sourceRef) =>
          createOfficialFleetCommunicationAdapter(
            session,
            sourceRef,
            connectionMode: relay.hostMode,
            ownProfile: () => relay.ownProfile,
          ),
      // The client's rally view and its answers; rally hotkeys stay with the
      // client, which also raises the in-game alert.
      rally: OfficialFleetRallyController(
        BridgeOfficialFleetRallyPort(
          session,
          onlineTrafficAllowed: () => relay.hostMode.allowsOnlineTraffic,
        ),
        countedOnline: () => relay.countedOnline,
      ),
    );
    sharedShips = BridgeOfficialFleetSharedShips(
      session,
      sourceRef: () => module.projection.value.fleet?.sourceRef,
      sourceChanges: module.projection,
      connectionMode: relay.hostMode,
    );
    hangarSharing = BridgeOfficialFleetHangarSharing(
      session,
      connectionMode: relay.hostMode,
    );
    module.projection.addListener(_retry.sync);
    relay.addListener(_syncRetention);
    _syncRetention();
    // The owner verifies visibility synchronously after constructing content.
    initialized = Future<void>.microtask(module.initialize);
  }

  final MenuFleetOwner owner;
  final visibility = ValueNotifier(false);
  bool _visible = false;
  bool _hasShown = false;
  bool _disposed = false;
  void setVisible(bool value) {
    _visible = value;
    _retry.setVisible(value);
    _syncRetention();
  }

  void _syncRetention() {
    final active =
        _visible && owner.relay.active && owner.relay.allowsOnlineTraffic;
    final resumed = active && !visibility.value && _hasShown;
    module.communication.setSurfaceActive(active);
    if (!active) setMenuFleetRetentionActive(module, false);
    visibility.value = active;
    _hasShown |= active;
    if (resumed) {
      scheduleMicrotask(() {
        if (!_disposed && visibility.value) unawaited(refreshMenuFleet(module));
      });
    }
  }

  late final OfficialFleetModule module;
  late final BridgeOfficialFleetAdapter _adapter;
  late final MenuRelayReadRetry _retry;
  bool get retryPending => _retry.pending;
  late final Future<void> initialized;
  late final BridgeOfficialFleetSharedShips sharedShips;
  late final BridgeOfficialFleetHangarSharing hangarSharing;

  @override
  void refresh() => unawaited(Future<void>.microtask(module.refresh));

  /// The module follows `account.changed` itself; the owner's navigator change
  /// closes the old account's dialogs.
  @override
  void contextChanged() {
    _adapter.menuReadNeedsRetry = false;
    _retry.reset();
  }

  @override
  void dispose() {
    _disposed = true;
    _retry.dispose();
    owner.relay.removeListener(_syncRetention);
    module.projection.removeListener(_retry.sync);
    module.dispose();
    visibility.dispose();
    unawaited(sharedShips.close());
    unawaited(hangarSharing.close());
  }
}

final class MenuFleetOwner extends MenuRelayPageOwner<MenuFleetContent> {
  MenuFleetOwner(super.relay);

  bool Function()? _pendingOpen;
  int _explicitRevision = 0;
  MenuFleetContent? _visibleContent;

  void explicitOpen(bool Function() current) {
    final revision = ++_explicitRevision;
    final currentSession = relay.captureActivityOpen();
    _pendingOpen = currentSession == null
        ? null
        : () => _explicitRevision == revision && current() && currentSession();
    if (content case final page?) pageVerified(page);
  }

  @override
  void pageVerificationCancelled() {
    _visibleContent?.setVisible(false);
    _visibleContent = null;
    _pendingOpen = null;
    _explicitRevision++;
  }

  @override
  void pageVerified(MenuFleetContent page) {
    if (!identical(_visibleContent, page)) {
      _visibleContent?.setVisible(false);
      _visibleContent = page;
    }
    page.setVisible(true);
    final current = _pendingOpen;
    _pendingOpen = null;
    if (current == null || !current()) return;
    final probe = prepareFleetActivityReprobe(page.module);
    if (probe == null) return;
    unawaited(page.initialized.then((_) => probe(current)));
  }

  @override
  String get clientPage => 'openFleetPage';

  @override
  bool asksClientOnly(String name) =>
      name == 'account.refreshRsiData' ||
      name.startsWith('officialFleet.governance.');

  @override
  MenuFleetContent create(
    BridgeClientSession session,
    RemoteImageLoader images,
  ) => MenuFleetContent(session, this);
}

class MenuFleetPage extends StatelessWidget {
  const MenuFleetPage({super.key, required this.owner});
  final MenuFleetOwner owner;

  @override
  Widget build(BuildContext context) => MenuRelayPage<MenuFleetContent>(
    owner: owner,
    unavailableKey: 'menu.overlay.window.fleetUnavailable',
    build: (context, content) => ClassicFontScope(
      child: OfficialFleetPage(
        module: content.module,
        visibility: content.visibility,
        sharedShipsPort: content.sharedShips,
        hangarSharingPort: content.hangarSharing,
      ),
    ),
  );
}
