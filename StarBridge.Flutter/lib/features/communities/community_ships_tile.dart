import 'package:flutter/widgets.dart';

import '../common/organization_ship_owner.dart';
import 'community_ship_banner.dart';
import 'community_ship_card.dart';
import 'community_ship_context_menu.dart';
import 'community_ships_controller.dart';
import 'community_ships_port.dart';

/// One ship in the library grid or list, with its right-click menu (context
/// menu step 5: 查看档案 / 复制船名). Moved out of the panel to keep it under
/// the size gate.
Widget communityShipTile({
  required CommunitySharedShip ship,
  required bool card,
  required CommunityShipsController model,
  required String targetRef,
  required VoidCallback onDetails,
  required bool selected,
  required OrganizationShipOwnerTargetFactory? ownerTargetFactory,
  required bool includeSocialActions,
}) => CommunityShipMenuRegion(
  ship: ship,
  details: onDetails,
  child: card
      ? CommunityShipCard(
          ship: ship,
          targetRef: targetRef,
          avatarBytes: model.avatar(ship.ownerMemberRef),
          avatarLoading: model.avatarLoading(ship.ownerMemberRef),
          imageDecoder: model.avatars.images.decode,
          onDetails: onDetails,
          ownerTargetFactory: ownerTargetFactory,
          includeSocialActions: includeSocialActions,
          selected: selected,
        )
      : CommunitySharedShipRow(
          card: card,
          ship: ship,
          targetRef: targetRef,
          avatarBytes: model.avatar(ship.ownerMemberRef),
          avatarLoading: model.avatarLoading(ship.ownerMemberRef),
          imageDecoder: model.avatars.images.decode,
          onDetails: onDetails,
          ownerTargetFactory: ownerTargetFactory,
          includeSocialActions: includeSocialActions,
          selected: selected,
        ),
);
