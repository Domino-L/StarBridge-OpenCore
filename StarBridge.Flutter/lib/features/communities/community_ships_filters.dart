import 'community_ship_statistics.dart';
import 'community_ships_port.dart';

/// The owner view filters the full inventory on the client, with the same
/// keys the server accepts for pages (option D, 2026-10-29).
bool communityShipMatchesFilter(CommunitySharedShip ship, String filter) =>
    switch (filter) {
      'all' => true,
      'flyable' => CommunityShipStatistics.flyable(ship),
      'concept' => CommunityShipStatistics.concept(ship),
      'unknown' =>
        !CommunityShipStatistics.flyable(ship) &&
            !CommunityShipStatistics.concept(ship),
      final size =>
        CommunityShipStatistics.size(ship).replaceFirst('ground-', '') == size,
    };

/// [label] turns a role or size key into the words the card shows (地面战斗,
/// Ground combat), so a search for what is on screen finds the ship.
bool communityShipMatchesText(
  CommunitySharedShip ship,
  String text, {
  String Function(String? value)? label,
}) =>
    text.isEmpty ||
    [
      ship.displayName,
      ship.code,
      ship.ownerCallsign,
      ship.ownerGameName,
      ship.displayRole ?? '',
      ship.displaySpec ?? '',
      if (label != null) label(ship.displayRole),
      if (label != null) label(ship.displaySpec),
      ship.catalogRole ?? '',
      ship.manufacturer ?? '',
      ship.englishName ?? '',
    ].any((value) => value.toLowerCase().contains(text));

/// The library grid, the owner view and the filter chips all use this one
/// rule set over the complete inventory, so a chip's number is always the
/// number of ships it shows (build113: the server matched an older catalog).
List<CommunitySharedShip> communityShipsFiltered(
  CommunityShipStatistics statistics,
  String filter,
  String search, {
  String Function(String? value)? label,
}) {
  final text = search.trim().toLowerCase();
  return [
    for (final ship in statistics.ships)
      if (communityShipMatchesFilter(ship, filter) &&
          communityShipMatchesText(ship, text, label: label))
        ship,
  ];
}

/// Client order for the library grid: the same sort keys the server takes,
/// read from the same display fields as the chips. Ties: name, code, ref.
List<CommunitySharedShip> communityShipsSorted(
  List<CommunitySharedShip> ships,
  String sort,
  bool descending,
) {
  String owner(CommunitySharedShip s) =>
      s.ownerCallsign.isNotEmpty ? s.ownerCallsign : s.ownerGameName;
  int statusRank(CommunitySharedShip s) => CommunityShipStatistics.concept(s)
      ? (descending ? 0 : 1)
      : CommunityShipStatistics.flyable(s)
      ? (descending ? 1 : 0)
      : 2;
  int text(String? a, String? b) {
    final x = a?.trim() ?? '', y = b?.trim() ?? '';
    if (x.isEmpty != y.isEmpty) return x.isEmpty ? 1 : -1;
    final order = x.toLowerCase().compareTo(y.toLowerCase());
    return descending ? -order : order;
  }

  int primary(CommunitySharedShip a, CommunitySharedShip b) => switch (sort) {
    'price' => () {
      final x = CommunityShipStatistics.price(a);
      final y = CommunityShipStatistics.price(b);
      if ((x == null) != (y == null)) return x == null ? 1 : -1;
      if (x == null) return 0;
      return descending ? y!.compareTo(x) : x.compareTo(y!);
    }(),
    'spec' => () {
      final x = CommunityShipStatistics.sizeRank(a);
      final y = CommunityShipStatistics.sizeRank(b);
      // Unknown sizes last in both directions.
      if ((x == 0) != (y == 0)) return x == 0 ? 1 : -1;
      return descending ? y.compareTo(x) : x.compareTo(y);
    }(),
    'status' => statusRank(a).compareTo(statusRank(b)),
    'name' => text(a.displayName, b.displayName),
    'role' => text(a.displayRole, b.displayRole),
    _ => text(owner(a), owner(b)),
  };

  return [...ships]..sort((a, b) {
    final first = primary(a, b);
    if (first != 0) return first;
    final name = a.displayName.toLowerCase().compareTo(
      b.displayName.toLowerCase(),
    );
    if (name != 0) return name;
    final code = a.code.toLowerCase().compareTo(b.code.toLowerCase());
    return code != 0 ? code : a.shipRef.compareTo(b.shipRef);
  });
}

/// Per filter key, for the chip labels.
Map<String, int> communityShipFilterCounts(CommunityShipStatistics stats) {
  var flyable = 0, concept = 0;
  for (final ship in stats.ships) {
    if (CommunityShipStatistics.flyable(ship)) {
      flyable++;
    } else if (CommunityShipStatistics.concept(ship)) {
      concept++;
    }
  }
  int size(String key) =>
      (stats.sizes[key] ?? 0) + (stats.sizes['ground-$key'] ?? 0);
  return {
    'all': stats.shipCount,
    'capital': size('capital'),
    'large': size('large'),
    'medium': size('medium'),
    'small': size('small'),
    'flyable': flyable,
    'concept': concept,
    'unknown': stats.shipCount - flyable - concept,
  };
}
