import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_models.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';

import 'journal_fixtures.dart';

void main() {
  test('only the known backfill state means waiting for the game', () {
    final wire = monthWire(empty: true);
    expect(JournalMonth.parse(wire).data!.backfillWaitingForGame, isFalse);
    wire['backfill'] = 'waitingForGame';
    expect(JournalMonth.parse(wire).data!.backfillWaitingForGame, isTrue);
    wire['backfill'] = 'unknown';
    expect(JournalMonth.parse(wire).data!.backfillWaitingForGame, isFalse);
  });

  test('preserves coverage and unknown metrics even on an empty month', () {
    final result = JournalMonth.parse(monthWire(empty: true));
    expect(result.state, LocalRecordsState.empty);
    final data = result.data!;
    expect(data.today, DateTime(2028, 2, 29));
    expect(data.firstRecordedDate, isNull);
    expect(data.shipHoursSince, isNull);
    expect(data.totals.elapsedDays, 29);
    expect(data.totals.activeDays, isNull);
    expect(data.totals.playSeconds, isNull);
    expect(data.totals.longestDay, isNull);
    expect(data.days, isEmpty);
    expect(data.moments, isEmpty);
    expect(data.shipCatalog, isEmpty);
    expect(data.placeCatalog, isEmpty);
  });

  test('reads all month sections and separates zero from partial data', () {
    final wire = monthWire();
    final ships = wire['ships'] as List<LocalRecordsData>;
    (wire['shipCatalog'] as LocalRecordsData)['ship_b'] = <String, Object?>{
      'name': 'ship_b',
      'englishName': 'ship_b',
      'image': null,
      'thumbnail': null,
    };
    ships.add({
      ...ships.first,
      'modelId': 'ship_b',
      'secondsEstimate': 0,
      'boardings': 1,
      'destroyed': 0,
    });
    final result = JournalMonth.parse(wire);
    expect(result.state, LocalRecordsState.ok);
    final data = result.data!;
    expect(data.month, DateTime(2028, 2));
    expect(data.firstRecordedDate, DateTime(2028, 2, 1));
    expect(data.totals.quantumJumps, 3);
    expect(data.totals.longestDay!.seconds, 900);
    expect(data.totals.downs, isNull);
    expect(data.days.single.missions, isNull);
    expect(data.days.single.star!.kind, JournalKind.firstShip);
    expect(data.days.single.momentIds, [data.moments.single.id]);
    expect(data.moments.single.subjectId, 'ship_a');
    expect(data.moments.single.value, isNull);
    expect(data.ships.first.partial, isTrue);
    expect(data.ships.first.secondsEstimate, isNull);
    expect(data.ships.first.boardings, isNull);
    expect(data.ships.first.destroyed, isNull);
    expect(data.ships.last.secondsEstimate, 0);
    expect(data.ships.last.destroyed, 0);
    expect(data.places.single.firstKnownVisit, DateTime(2027));
    expect(data.places.single.visits, 2);
    final ship = data.shipCatalog['ship_a']!;
    expect(ship.name, '箭矢');
    expect(ship.englishName, 'Arrow');
    expect(ship.image, 'assets/ships/catalog-arrow.webp');
    expect(ship.thumbnail, 'assets/ships/catalog-square-arrow.png');
    expect(data.shipCatalog['ship_b']!.image, isNull);
    expect(data.shipCatalog['ship_b']!.thumbnail, isNull);
    final place = data.placeCatalog['place_a']!;
    expect(place.name, '18区');
    expect(place.englishName, 'Area18');
    expect(place.art, 'area18');
  });

  test('skips unknown kinds and their references, keeps return stars', () {
    final wire = monthWire();
    final moments = wire['moments'] as List<LocalRecordsData>;
    moments.insert(0, {'id': 'new', 'kind': 'futureKind'});
    final day = (wire['days'] as List<LocalRecordsData>).single;
    day['momentIds'] = ['new', moments.last['id']];
    day['star'] = {'kind': 'futureKind'};
    final month = JournalMonth.parse(wire).data!;
    expect(month.moments.single.kind, JournalKind.firstShip);
    expect(month.days.single.momentIds, [month.moments.single.id]);
    expect(month.days.single.star, isNull);
    day['star'] = {'kind': 'returnShip', 'subjectId': 'ship_b', 'value': 31};
    expect(JournalMonth.parse(wire).state, LocalRecordsState.unavailable);
    (wire['shipCatalog'] as LocalRecordsData)['ship_b'] = shipDisplayWire();
    final star = JournalMonth.parse(wire).data!.days.single.star!;
    expect(star.kind, JournalKind.returnShip);
    expect(star.value, 31);
  });

  test('history retains nullable playtime and a real zero moment count', () {
    final result = JournalHistory.parse(historyWire());
    expect(result.state, LocalRecordsState.ok);
    final row = result.data!.months.single;
    expect(row.month, DateTime(2028, 2));
    expect(row.playSeconds, isNull);
    expect(row.topModelId, isNull);
    expect(row.momentCount, 0);
    expect(row.activeDays, 2);
    final empty = JournalHistory.parse(historyWire(empty: true));
    expect(empty.state, LocalRecordsState.empty);
    expect(empty.data!.months, isEmpty);
    expect(empty.data!.shipCatalog, isEmpty);
    final history = JournalHistory.parse(historyWire(topModelId: 'ship_a'));
    final data = history.data!;
    expect(data.shipCatalog[data.months.single.topModelId]!.name, '箭矢');
  });

  test('requires both catalogs and explicit nullable fields', () {
    void invalid(LocalRecordsData wire) {
      expect(JournalMonth.parse(wire).state, LocalRecordsState.unavailable);
    }

    for (final key in ['shipCatalog', 'placeCatalog']) {
      invalid(monthWire(empty: true)..remove(key));
      invalid(monthWire()..[key] = <String, Object?>{});
      invalid(monthWire()..[key] = []);
    }
    for (final key in ['name', 'englishName', 'image', 'thumbnail']) {
      final wire = monthWire();
      final ships = wire['shipCatalog'] as Map<String, LocalRecordsData>;
      ships['ship_a']!.remove(key);
      invalid(wire);
    }
    final wire = monthWire();
    final places = wire['placeCatalog'] as Map<String, LocalRecordsData>;
    final place = places['place_a']!;
    for (final key in ['name', 'englishName', 'art']) {
      places['place_a'] = {...place}..remove(key);
      invalid(wire);
    }
    places['place_a'] = {...place, 'art': 'unlisted'};
    invalid(wire);
    places['place_a'] = {...place, 'art': null};
    expect(JournalMonth.parse(wire).data!.placeCatalog['place_a']!.art, isNull);
    final ships = wire['shipCatalog'] as Map<String, LocalRecordsData>;
    ships['ship_a']!['image'] = 'C:/ships/arrow.png';
    invalid(wire);
    ships['ship_a'] = shipDisplayWire()
      ..['thumbnail'] = 'assets/ships/../a.png';
    invalid(wire);

    for (final history in [
      historyWire(empty: true)..remove('shipCatalog'),
      historyWire(topModelId: 'ship_a')..['shipCatalog'] = <String, Object?>{},
      historyWire(topModelId: 'ship_a')
        ..['shipCatalog'] = {'ship_a': shipDisplayWire()..remove('image')},
    ]) {
      expect(
        JournalHistory.parse(history).state,
        LocalRecordsState.unavailable,
      );
    }
  });

  test('non-readable states expose no data even if extra fields arrive', () {
    for (final state in [
      LocalRecordsState.off,
      LocalRecordsState.confirmationRequired,
      LocalRecordsState.unavailable,
    ]) {
      final month = JournalMonth.parse({...monthWire(), 'state': state.name});
      final history = JournalHistory.parse({
        ...historyWire(),
        'state': state.name,
      });
      expect(month.state, state);
      expect(history.state, state);
      expect(month.data, isNull);
      expect(history.data, isNull);
    }
  });

  test('rejects invalid dates, field types and incomplete records', () {
    final wire = monthWire();
    final totals = wire['totals'] as LocalRecordsData;
    final moment = (wire['moments'] as List<LocalRecordsData>).single;
    for (final changes in <LocalRecordsData>[
      {'state': 'unknown'},
      {'month': '2028-13'},
      {'today': '2028-02-30'},
      {'firstRecordedDate': '2027-02-29'},
      {'days': []},
      {
        'ships': [42],
      },
      {'places': null},
      {
        'moments': [
          {'kind': 42},
        ],
      },
      {
        'moments': [
          {...moment, 'value': '0'},
        ],
      },
      {
        'totals': {...totals, 'missions': -1},
      },
      {
        'totals': {...totals, 'playSeconds': 1.5},
      },
      {
        'totals': {...totals}..remove('downs'),
      },
    ]) {
      final result = JournalMonth.parse({...wire, ...changes});
      expect(result.state, LocalRecordsState.unavailable, reason: '$changes');
      expect(result.data, isNull);
    }
    for (final invalid in <LocalRecordsData>[
      {'state': 'empty'},
      {'state': 'ok', 'months': []},
      {
        'state': 'ok',
        'months': [null],
      },
      {
        'state': 'ok',
        'months': [
          {'month': '2028-02'},
        ],
      },
    ]) {
      final result = JournalHistory.parse(invalid);
      expect(result.state, LocalRecordsState.unavailable);
    }
  });
}
