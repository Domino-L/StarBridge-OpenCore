import '../../features/common/chat_receipt_scope.dart';
import 'package:flutter/widgets.dart';

import 'menu_communities_page.dart';
import 'menu_core_rooms_page.dart';
import 'menu_group_chats_page.dart';
import 'menu_fleet_page.dart';
import 'menu_marketplace_page.dart';
import 'menu_page_relay.dart';

/// The client pages the menu shows through its page relay, kept across
/// openings for the surface's lifetime.
final class MenuRelayPages {
  MenuRelayPages(this.relay);
  final MenuPageRelay relay;
  late final _hall = MenuMarketplaceOwner(relay);
  late final _fleet = MenuFleetOwner(relay);
  late final _communities = MenuCommunitiesOwner(relay);
  late final _rooms = MenuCoreRoomsOwner(relay);
  late final _groups = MenuGroupChatsOwner(relay);

  Widget _chat(Widget page) => ChatReceiptScope(
    allowed: () => relay.allowsOnlineTraffic && relay.countedOnline,
    child: page,
  );

  /// Panel id → page; empty while the relay is not offered.
  Map<String, Widget Function()> get pages => !relay.enabled
      ? const {}
      : {
          'marketplace': () => MenuMarketplacePage(owner: _hall),
          'officialFleet': () => MenuFleetPage(owner: _fleet),
          'organizations': () => _chat(MenuCommunitiesPage(owner: _communities)),
          // C6: shown only while SCM Core owns groups and rooms (rooms tool).
          'rooms': () => _chat(MenuCoreRoomsPage(owner: _rooms)),
          // C7: the comms tool's groups side (D433).
          'groups': () => _chat(MenuGroupChatsPage(owner: _groups)),
        };

  void explicitOpen(String panel, bool Function() current) {
    if (panel == 'officialFleet') _fleet.explicitOpen(current);
  }

  void dispose() {
    _rooms.dispose();
    _groups.dispose();
    _communities.dispose();
    _fleet.dispose();
    _hall.dispose(); // Last: it also disposes the relay.
  }
}
