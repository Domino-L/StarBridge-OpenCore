import 'package:flutter/widgets.dart';

import 'community_ship_statistics.dart';
import 'community_ships_copy.dart';
import 'community_ships_filters.dart';
import 'community_ships_port.dart';

/// The words a card shows for a role or size key, for search.
String Function(String?) communityShipLabel(BuildContext context) =>
    (value) => value == null || value.isEmpty
    ? ''
    : communityShipDisplayText(context, value);

/// build113 feedback: the "旗舰级 3" chip showed an empty grid and a search
/// for 地面战斗 found nothing. The chips classify ships with the client's
/// catalog; the server filtered with its older one. Once the complete
/// inventory is held, the grid shows the chips' own result instead: the
/// same filter, search and sort as the chips and the owner view, cut into
/// server-shaped pages of 20 so paging, selection and details work as for
/// server pages. Every page is present at once (the last has no `next`).
final class CommunityShipsClientPages {
  Object? _key;
  List<CommunityShipsPage>? _pages;

  /// Null until the inventory and a first server page are both held.
  List<CommunityShipsPage>? pages(
    BuildContext context, {
    required CommunityShipStatistics? statistics,
    required CommunityShipsPage? first,
    required CommunityShipQuery query,
  }) {
    // Only an inventory of the same revision as the pages may replace them;
    // an older one (the library changed) waits for its reread.
    if (statistics == null ||
        first == null ||
        statistics.revision != first.revision) {
      return null;
    }
    final culture = communityShipsCulture(context);
    final label = communityShipLabel(context);
    final key = (statistics, first.revision, first.targetRef, query, culture);
    if (key == _key) return _pages;
    final ships = communityShipsSorted(
      communityShipsFiltered(
        statistics,
        query.filter,
        query.text,
        label: label,
      ),
      query.sort,
      query.descending,
    );
    _key = key;
    return _pages = [
      for (var offset = 0; offset == 0 || offset < ships.length; offset += 20)
        CommunityShipsPage.client(
          source: first,
          query: query,
          offset: offset,
          matchedCount: ships.length,
          ships: ships.sublist(offset, (offset + 20).clamp(0, ships.length)),
        ),
    ];
  }
}

/// The owner view over the complete inventory, with the same search labels.
List<CommunitySharedShip>? communityShipOwners(
  BuildContext context,
  CommunityShipStatistics? statistics,
  String filter,
  String search,
) => statistics == null
    ? null
    : communityShipsFiltered(
        statistics,
        filter,
        search,
        label: communityShipLabel(context),
      );
