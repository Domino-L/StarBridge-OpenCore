import 'package:starbridge_flutter/features/local_records/local_records_port.dart';

LocalRecordsData shipDisplayWire() => {
  'name': '箭矢',
  'englishName': 'Arrow',
  'image': 'assets/ships/catalog-arrow.webp',
  'thumbnail': 'assets/ships/catalog-square-arrow.png',
};

LocalRecordsData monthWire({String month = '2028-02', bool empty = false}) {
  final date = '$month-01';
  final id = '${month.replaceAll('-', '')}01:firstShip:ship_a';
  return {
    'state': empty ? 'empty' : 'ok',
    'month': month,
    'today': '2028-02-29',
    'firstRecordedDate': empty ? null : date,
    'shipHoursSince': null,
    'shipCatalog': <String, LocalRecordsData>{
      if (!empty) 'ship_a': shipDisplayWire(),
    },
    'placeCatalog': <String, LocalRecordsData>{
      if (!empty)
        'place_a': {'name': '18区', 'englishName': 'Area18', 'art': 'area18'},
    },
    'totals': <String, Object?>{
      'playSeconds': empty ? null : 900,
      'activeDays': empty ? null : 1,
      'elapsedDays': month == '2028-02' ? 29 : 31,
      'longestDay': empty ? null : {'date': date, 'seconds': 900},
      'missions': null,
      'achievements': null,
      'quantumJumps': empty ? null : 3,
      'downs': null,
      'shipsDestroyed': null,
    },
    'days': <LocalRecordsData>[
      if (!empty)
        {
          'date': date,
          'playSeconds': 900,
          'shipIds': ['ship_a'],
          'placeIds': ['place_a'],
          'missions': null,
          'achievements': null,
          'downs': null,
          'shipsDestroyed': null,
          'star': {'kind': 'firstShip', 'subjectId': 'ship_a', 'value': null},
          'momentIds': [id],
        },
    ],
    'ships': <LocalRecordsData>[
      if (!empty)
        {
          'modelId': 'ship_a',
          'activeDays': 1,
          'secondsEstimate': null,
          'boardings': null,
          'destroyed': null,
          'firstKnownDrive': date,
          'partial': true,
        },
    ],
    'places': <LocalRecordsData>[
      if (!empty)
        {'placeId': 'place_a', 'visits': 2, 'firstKnownVisit': '2027-01-01'},
    ],
    'moments': <LocalRecordsData>[
      if (!empty)
        {
          'id': id,
          'date': date,
          'kind': 'firstShip',
          'subjectId': 'ship_a',
          'value': null,
        },
    ],
  };
}

LocalRecordsData historyWire({bool empty = false, String? topModelId}) => {
  'state': empty ? 'empty' : 'ok',
  'shipCatalog': <String, LocalRecordsData>{
    if (!empty && topModelId != null) topModelId: shipDisplayWire(),
  },
  'months': <LocalRecordsData>[
    if (!empty)
      {
        'month': '2028-02',
        'playSeconds': null,
        'activeDays': 2,
        'topModelId': topModelId,
        'momentCount': 0,
      },
  ],
};
