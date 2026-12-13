import 'dart:async';

import 'package:flutter/widgets.dart';

import '../diagnostics/menu_communities_diagnostics.dart';
import '../../features/communities/bridge_communities.dart';
import '../../features/communities/communities_module.dart';
import '../../features/communities/communities_page.dart';
import '../../features/communities/community_shortcuts.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/remote_image_loader.dart';
import '../../design_system/surfaces/light_visual_shadow_scope.dart';
import 'menu_page_relay.dart';
import 'menu_relay_page_owner.dart';
import 'menu_relay_read_retry.dart';

/// The client's organizations (communities and the main fleet as one of them),
/// on the relayed session. Renames and overlay focus stay with the client's own
/// module; admission privacy and logo picking are done in the client.
final class MenuCommunitiesContent implements MenuRelayPageContent {
  MenuCommunitiesContent(
    BridgeClientSession session,
    MenuCommunitiesOwner owner,
    RemoteImageLoader images,
  ) {
    _relay = owner.relay;
    _retry = MenuRelayReadRetry(
      _relay,
      needed: () => _retryDirectory || _retryJoined,
      retry: () async {
        await Future.wait([
          if (_retryDirectory)
            module.refresh(silent: true, preserveSelection: true),
          if (_retryJoined) module.refreshJoined(),
        ]);
      },
    );
    module = CommunitiesModule(
      BridgeCommunities(
        session,
        connectionMode: owner.relay.hostMode,
        ownAvatar: () => owner.relay.ownProfile?.avatarImageData,
        scmOnly: () => owner.relay.scmOnly,
        onRelayedDirectoryFailure: MenuCommunitiesDiagnostics.record,
        captureRelayedDirectoryRetry: _retry.captureScope,
      ),
      activityImageCache: images.diskCache,
    );
    _scmOnly = owner.relay.scmOnly;
    _relay.addListener(_relayChanged);
    module.addListener(_retry.sync);
    // The directory transport waits for account.getCurrent before sending
    // communities.read, including when the page and shortcuts mount together.
    // The owner verifies visibility synchronously after constructing content.
    // Capture the first read's scope only after that verification.
    unawaited(Future<void>.microtask(module.prefetch));
  }

  late final CommunitiesModule module;
  late final MenuPageRelay _relay;
  late bool _scmOnly;
  late final MenuRelayReadRetry _retry;
  bool get retryPending => _retry.pending;

  static const _retried = {'readTransient', 'refreshRequired'};
  bool get _retryDirectory => _retried.contains(module.error) && !module.busy;
  bool get _retryJoined =>
      _retried.contains(module.joinedError) && !module.joinedBusy;

  /// Disband and invitation delivery follow SCM-only, which can be confirmed
  /// after the page is shown.
  void _relayChanged() {
    if (_relay.scmOnly != _scmOnly) {
      _scmOnly = _relay.scmOnly;
      module.entriesChanged();
    }
    _retry.sync();
  }

  void _setVisible(bool visible) => _retry.setVisible(visible);

  @override
  void refresh() => unawaited(module.refresh(silent: true));

  /// The module follows `account.changed` itself; the owner's navigator change
  /// closes the old account's dialogs.
  @override
  void contextChanged() => _retry.reset();

  @override
  void dispose() {
    _setVisible(false);
    _relay.removeListener(_relayChanged);
    module.removeListener(_retry.sync);
    _retry.dispose();
    module.dispose();
  }
}

final class MenuCommunitiesOwner
    extends MenuRelayPageOwner<MenuCommunitiesContent> {
  MenuCommunitiesOwner(super.relay);

  MenuCommunitiesContent? _visibleContent;

  @override
  void pageVerified(MenuCommunitiesContent page) {
    _visibleContent?._setVisible(false);
    _visibleContent = page.._setVisible(true);
  }

  @override
  void pageVerificationCancelled() {
    _visibleContent?._setVisible(false);
    _visibleContent = null;
  }

  @override
  String get clientPage => 'openCommunitiesPage';

  @override
  bool asksClientOnly(String name) =>
      name.startsWith('communities.') ||
      name.startsWith('overlay.') ||
      name == 'account.refreshRsiData' ||
      name.startsWith('officialFleet.governance.');

  @override
  MenuCommunitiesContent create(
    BridgeClientSession session,
    RemoteImageLoader images,
  ) => MenuCommunitiesContent(session, this, images);
}

/// The client's left organization list beside its page. Names show from 1400
/// wide (10-30 layout), icons only below that.
class MenuCommunitiesPage extends StatelessWidget {
  const MenuCommunitiesPage({super.key, required this.owner});
  final MenuCommunitiesOwner owner;

  @override
  Widget build(BuildContext context) => MenuRelayPage<MenuCommunitiesContent>(
    owner: owner,
    unavailableKey: 'menu.overlay.window.communitiesUnavailable',
    // Same wrappers as the client's organization page: its own shadow scope,
    // no menu-wide font, so both read alike.
    build: (context, content) => LayoutBuilder(
      builder: (context, box) {
        final iconOnly = box.maxWidth < 1400;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: iconOnly ? 72 : 260,
              child: CommunityShortcuts(
                module: content.module,
                iconOnly: iconOnly,
                selected: true,
                activate: () async => true,
              ),
            ),
            Expanded(
              child: LightVisualShadowScope(
                child: CommunitiesPage(
                  createPort: () => content.module.port,
                  module: content.module,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
