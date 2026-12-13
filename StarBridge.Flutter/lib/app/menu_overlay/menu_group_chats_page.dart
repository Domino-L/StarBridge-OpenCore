import 'package:flutter/material.dart';

import '../../design_system/theme/classic_font_scope.dart';
import '../../features/direct_messages/message_groups_view.dart';
import '../../features/social_spaces/message_groups.dart';
import '../../features/social_spaces/social_space_controls.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/remote_image_loader.dart';
import 'menu_core_rooms_page.dart' show menuCoreRoomsClientOnly;
import 'menu_relay_page_owner.dart';
import 'menu_relay_read_retry.dart';

/// C7 (D433): the menu's comms tool shows SCM Core groups too, reusing the
/// client's group list and group chat on the relayed session (as the rooms
/// page is reused). Management stays in the main window, greyed out.
final class MenuGroupChatsContent implements MenuRelayPageContent {
  MenuGroupChatsContent(BridgeClientSession session, this.owner) {
    retry = MenuRelayReadRetry(
      owner.relay,
      needed: () =>
          groups.bridge.menuListNeedsRetry &&
          groups.chat.listError != null &&
          !groups.chat.listing,
      retry: () => groups.chat.refreshList(preserveError: true),
    );
    groups = MessageGroups(
      session,
      captureMenuReadScope: retry.captureScope,
      menuActive: () =>
          _visible && owner.relay.active && owner.relay.allowsOnlineTraffic,
    )..setFilter(MessagesFilter.groups);
    groups.addListener(retry.sync);
    owner.relay.addListener(_syncVisibility);
  }
  final MenuGroupChatsOwner owner;
  late final MessageGroups groups;
  late final MenuRelayReadRetry retry;
  bool _visible = false;
  void setVisible(bool value) {
    _visible = value;
    retry.setVisible(value);
    _syncVisibility();
  }

  void _syncVisibility() => groups.reconcileMenuVisibility();

  @override
  void refresh() {}

  @override
  void contextChanged() {
    groups.bridge.menuListNeedsRetry = false;
    retry.reset();
  }

  @override
  void dispose() {
    retry.dispose();
    owner.relay.removeListener(_syncVisibility);
    groups.removeListener(retry.sync);
    groups.dispose();
  }
}

final class MenuGroupChatsOwner
    extends MenuRelayPageOwner<MenuGroupChatsContent> {
  MenuGroupChatsOwner(super.relay);
  MenuGroupChatsContent? _visibleContent;
  @override
  void pageVerified(MenuGroupChatsContent page) {
    _visibleContent?.setVisible(false);
    _visibleContent = page..setVisible(true);
  }

  @override
  void pageVerificationCancelled() {
    _visibleContent?.setVisible(false);
    _visibleContent = null;
  }

  @override
  MenuGroupChatsContent create(
    BridgeClientSession session,
    RemoteImageLoader images,
  ) => MenuGroupChatsContent(session, this);
}

class MenuGroupChatsPage extends StatelessWidget {
  const MenuGroupChatsPage({super.key, required this.owner});
  final MenuGroupChatsOwner owner;

  @override
  Widget build(BuildContext context) => SpaceClientOnlyScope(
    actions: menuCoreRoomsClientOnly,
    child: MenuRelayPage<MenuGroupChatsContent>(
      owner: owner,
      // A relay failure is temporary; 'moved to main' is only the no-relay notice.
      unavailableKey: 'menu.overlay.window.groupChatsUnavailable',
      build: (context, content) => MediaQuery(
        // The menu runs no animation.
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: ClassicFontScope(child: _GroupChats(groups: content.groups)),
      ),
    ),
  );
}

class _GroupChats extends StatefulWidget {
  const _GroupChats({required this.groups});
  final MessageGroups groups;

  @override
  State<_GroupChats> createState() => _GroupChatsState();
}

class _GroupChatsState extends State<_GroupChats> {
  @override
  void initState() {
    super.initState();
    // Shown panels read; a hidden menu unmounts them and stops reading.
    widget.groups.hold(this, true);
  }

  @override
  void dispose() {
    widget.groups.hold(this, false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.groups,
    builder: (context, _) {
      final groups = widget.groups;
      final rows = messageGroupRows(
        context,
        groups,
        leaveDraft: () async => true,
        leaveConversation: () {},
      );
      final list = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MessageGroupsFilterBar(
            groups: groups,
            module: null,
            leaveDraft: () async => true,
            groupsOnly: true,
          ),
          Expanded(
            child: ListView(
              children: [for (final row in rows) row.build(context)],
            ),
          ),
        ],
      );
      return LayoutBuilder(
        builder: (context, box) {
          final selected = groups.selected;
          if (box.maxWidth < 680) {
            return selected == null
                ? list
                : messageGroupConversation(groups, narrow: true);
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 260, child: list),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(
                child: selected == null
                    ? const SizedBox.shrink()
                    : messageGroupConversation(groups),
              ),
            ],
          );
        },
      );
    },
  );
}
