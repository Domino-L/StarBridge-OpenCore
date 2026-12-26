import 'dart:ui';

import 'achievement_checklist_data.dart';

// Server-confirmed station awards are progress evidence, never catalog entries.
// Only the stations in business count (D970): the game marks the rest as closed
// or has no station there. The server still records markers for the others.
const pyroMajorStationMarkers = <String>{
  'journey-station-rr-p2-l4',
  'journey-station-rr-p3-leo',
  'journey-station-rr-p6-leo',
};

const pyroStationMarkers = <String>{
  ...pyroMajorStationMarkers,
  'journey-station-rr-p3-l1',
  'journey-station-rr-p3-l3',
  'journey-station-rr-p5-l2',
  'journey-station-rr-p5-l4',
  'journey-station-rr-p5-l5',
  'journey-station-rr-p6-l3',
  'journey-station-rr-p6-l4',
  'journey-station-rr-p6-l5',
};

const journeyCollectionMarkers = <String, Set<String>>{
  'journey-pyro-majors': pyroMajorStationMarkers,
  'journey-pyro-all': pyroStationMarkers,
};

/// Station names from data/location-names/location-name-pack.json (zh, en).
const journeyStationNames = <String, (String?, String)>{
  'journey-station-rr-p2-l4': ("死局空间站", "Checkmate"),
  'journey-station-rr-p3-l1': ("星光服务站", "Starlight Service Station"),
  'journey-station-rr-p3-l3': ("补丁城", "Patch City"),
  'journey-station-rr-p3-leo': ("轨道讣闻站", "Orbituary"),
  'journey-station-rr-p5-l2': ("煤气灯空间站", "Gaslight"),
  'journey-station-rr-p5-l4': ("路德补给站", "Rod's Fuel 'N Supplies"),
  'journey-station-rr-p5-l5': ("鼠巢空间站", "Rat's Nest"),
  'journey-station-rr-p6-l3': ("终局空间站", "Endgame"),
  'journey-station-rr-p6-l4': ("达德利父女空间站", "Dudley & Daughters"),
  'journey-station-rr-p6-l5': ("恩惠加油站", "Megumi Refueling"),
  'journey-station-rr-p6-leo': ("废墟空间站", "Ruin Station"),
};

final _traditionalStations = {
  for (final group in achievementChecklists['journey-pyro-all']!)
    for (final (id, name) in group.items) id: name.$2,
};

/// Names of the server-confirmed stations, in catalog order.
List<String> journeyReachedStationNames(
  Set<String> markers,
  bool Function(String id) confirmed, {
  required Locale locale,
  Map<String, (String?, String)> names = journeyStationNames,
}) => [
  for (final id in markers)
    if (confirmed(id))
      switch (names[id]) {
        (_, final en) when locale.languageCode == 'en' => en,
        (_, final en)
            when locale.countryCode == 'TW' || locale.scriptCode == 'Hant' =>
          _traditionalStations[id] ?? en,
        (final zh?, _) when zh.trim().isNotEmpty => zh,
        (_, final en) => en,
        null => id,
      },
];
