// build113 feedback: the filter chip said "旗舰级 3" while the grid said no
// matches, and a search for 地面战斗 found nothing. The chips classify ships
// with the client's catalog; the server filtered with its older catalog (empty
// specs, English roles). Once the complete inventory is held, the grid now
// uses the chips' own rules, so a chip's number is what the grid shows.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_ship_card.dart';
import 'package:starbridge_flutter/features/communities/community_ship_statistics.dart';
import 'package:starbridge_flutter/features/communities/community_ships_controller.dart';
import 'package:starbridge_flutter/features/communities/community_ships_filters.dart';
import 'package:starbridge_flutter/features/communities/community_ships_panel.dart';
import 'package:starbridge_flutter/features/communities/community_ships_port.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;
import 'community_ships_test.dart' show shipRow;

final _target = 'a' * 32;
final _revision = 'b' * 64;

String _ref(int i) => i.toRadixString(16).padLeft(32, '0');

Map<String, Object?> _ship(
  int i,
  String name, {
  required String category,
  required String size,
  String domain = 'spacecraft',
  String? english,
  String? catalogRole,
  String status = 'Flyable',
}) => shipRow()
  ..['shipRef'] = _ref(i)
  ..['code'] = 'fixture-$i'
  ..['displayName'] = name
  ..['englishName'] = english
  // What the server's older catalog left behind: no spec, English role.
  ..['catalogSpec'] = null
  ..['catalogRole'] = catalogRole
  ..['catalogStatus'] = status
  ..['display'] = {'category': category, 'sizeClass': size, 'domain': domain};

const _atls = 4;

List<Map<String, Object?>> _fleet() => [
  _ship(1, '旗舰甲', category: 'combat', size: 'capital'),
  _ship(2, '旗舰乙', category: 'transport', size: 'capital'),
  _ship(3, '旗舰丙', category: 'support', size: 'capital'),
  _ship(
    _atls,
    'ATLS IKTI 恶魔',
    category: 'combat',
    size: 'small',
    domain: 'ground',
    english: 'ATLS IKTI Akuma',
    catalogRole: 'Combat / Ground Mech',
  ),
  _ship(5, '大型运输', category: 'transport', size: 'large'),
  _ship(6, '中型探索', category: 'exploration', size: 'medium'),
  _ship(7, '概念船', category: 'industrial', size: 'large', status: 'Concept'),
];

/// The server behaves like build113's: any filter or search answers nothing.
final class _StalePort implements CommunityShipsPort {
  _StalePort(this.rows);
  final List<Map<String, Object?>> rows;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get shipsAvailable => true;
  @override
  Future<CommunityShipsPage> readShips(
    String targetRef, {
    int offset = 0,
    String? revision,
    CommunityShipQuery? query,
  }) async {
    final q = query ?? CommunityShipQuery();
    final matched = q.filter == 'all' && q.text.isEmpty ? rows : const [];
    return CommunityShipsPage.parse({
      'schemaVersion': 1,
      'targetRef': targetRef,
      'revision': _revision,
      'queryVersion': 2,
      'query': q.toPayload(),
      'offset': offset,
      'totalCount': rows.length,
      'matchedCount': matched.length,
      'next': null,
      'ships': [...matched],
    });
  }
}

Future<CommunityShipsController> _show(WidgetTester tester) async {
  await loadFonts();
  tester.view.physicalSize = const Size(1600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final model = CommunityShipsController(_StalePort(_fleet()), _target);
  addTearDown(model.dispose);
  await tester.pumpWidget(
    app(
      Scaffold(
        body: CommunityShipsPanel(
          port: model.port,
          targetRef: _target,
          name: 'Fleet',
          onBack: () {},
          controller: model,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return model;
}

Future<void> _filter(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey('community-ship-filter-$key')));
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(
    find.byKey(const Key('community-ships-search-field')),
    text,
  );
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

Set<String> _cards(WidgetTester tester) => {
  for (final card in tester.widgetList<CommunityShipCard>(
    find.byType(CommunityShipCard),
  ))
    card.ship.shipRef,
};

void main() {
  test('every chip count equals the ships the same filter keeps', () {
    final stats = CommunityShipStatistics([
      for (final row in _fleet()) CommunitySharedShip.parse(row),
    ]);
    final counts = communityShipFilterCounts(stats);
    for (final key in const [
      'all',
      'capital',
      'large',
      'medium',
      'small',
      'flyable',
      'concept',
      'unknown',
    ]) {
      expect(
        communityShipsFiltered(stats, key, '').length,
        counts[key],
        reason: key,
      );
    }
    expect(counts['capital'], 3);
  });

  testWidgets('the capital chip shows its three ships although the server '
      'answers none', (tester) async {
    await _show(tester);
    await _filter(tester, 'capital');
    expect(_cards(tester), {_ref(1), _ref(2), _ref(3)});
    expect(find.textContaining('没有匹配的舰船'), findsNothing);
  });

  testWidgets('search finds what the card shows: the Chinese role label, the '
      'English name and the owner', (tester) async {
    await _show(tester);
    await _search(tester, '地面战斗');
    expect(_cards(tester), {_ref(_atls)});
    await _search(tester, 'Akuma');
    expect(_cards(tester), {_ref(_atls)});
    await _search(tester, 'Pilot');
    expect(_cards(tester).length, _fleet().length);
  });

  testWidgets('chip and search together narrow the same client list', (
    tester,
  ) async {
    await _show(tester);
    await _filter(tester, 'small');
    await _search(tester, '地面战斗');
    expect(_cards(tester), {_ref(_atls)});
    await _filter(tester, 'capital');
    expect(_cards(tester), isEmpty);
    expect(find.textContaining('没有匹配的舰船'), findsOneWidget);
  });

  testWidgets('a ship hidden by the filter leaves the right column; the first '
      'remaining ship takes its place', (tester) async {
    final model = await _show(tester);
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is CommunityShipCard && w.ship.shipRef == _ref(_atls),
      ),
    );
    await tester.pumpAndSettle();
    expect(model.selectedShipRef, _ref(_atls));
    await _filter(tester, 'capital');
    expect(model.selectedShipRef, isNot(_ref(_atls)));
    expect({_ref(1), _ref(2), _ref(3)}, contains(model.selectedShipRef));
  });

  test('ten thousand ships filter, search and sort quickly on the client', () {
    final rows = [
      for (var i = 1; i <= CommunityFleetSummaryLimit.value; i++)
        _ship(
          i,
          '舰船 $i',
          category: const ['combat', 'transport', 'support'][i % 3],
          size: const ['small', 'medium', 'large', 'capital'][i % 4],
          english: 'Ship $i',
        ),
    ];
    final stats = CommunityShipStatistics([
      for (final row in rows) CommunitySharedShip.parse(row),
    ]);
    final watch = Stopwatch()..start();
    for (final sort in const ['spec', 'name', 'price', 'owner']) {
      communityShipsSorted(
        communityShipsFiltered(stats, 'large', 'ship 1'),
        sort,
        true,
      );
    }
    communityShipFilterCounts(stats);
    watch.stop();
    // ignore: avoid_print
    print(
      'client filter+sort x4 on ${rows.length} ships: '
      '${watch.elapsedMilliseconds} ms',
    );
    expect(watch.elapsedMilliseconds, lessThan(500));
  });
}

/// The inventory cap the statistics read uses (CommunityFleetSummary).
abstract final class CommunityFleetSummaryLimit {
  static const value = 10000;
}
