import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/hangar/legacy_profile_hangar.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_copy.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_log_data.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_page.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_ship_details.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_hangar_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';

import '../gameplay_time/gameplay_time_test.dart' show app;
import '../personal_profile/profile_favorite_model_test.dart' show page;

const _a = 'Example Ship A', _b = 'Example Ship B', _c = 'Example Ship C';
const _first = '2026-01-02', _second = '2026-02-03', _third = '2026-03-04';

final _listDate = DateTime(2026, 1, 2);

Map<String, Object?> _step(String from, String to, String on) => {
  'fromTitle': from,
  'toTitle': to,
  'on': on,
};

LocalHangarShip _ship(Map<String, Object?>? facts, {bool former = false}) =>
    LocalHangarShip(
      id: 'example',
      title: _c,
      acquiredOn: _listDate,
      removedAt: former ? DateTime(2026, 4, 5, 14, 30) : null,
      logFacts: LocalHangarLogFacts.parse(facts),
    );

Future<BuildContext> _details(
  WidgetTester tester,
  LocalHangarShip ship, {
  bool former = false,
  Locale locale = const Locale('zh', 'CN'),
}) async {
  await tester.pumpWidget(
    app(
      LocalHangarShipDetails(
        ship: ship,
        former: former,
        instanceIndex: 1,
        instanceCount: 1,
        onImageSaved: () {},
      ),
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
  return tester.element(find.byType(LocalHangarShipDetails));
}

String _date(BuildContext context, String date) =>
    MaterialLocalizations.of(context).formatCompactDate(DateTime.parse(date));

Finder _text(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('ship details hide old log dates and upgrade labels', (
    tester,
  ) async {
    final ship = _ship({
      'origin': 'upgraded',
      'currentSince': _second,
      'earliestPurchase': _first,
      'upgradeChain': [_step(_a, _b, _second), _step(_b, _c, _third)],
      'removal': {
        'reason': 'upgradedTo',
        'source': 'log',
        'on': _third,
        'upgradedTo': _c,
      },
    }, former: true);
    final context = await _details(tester, ship, former: true);
    final copy = LocalHangarCopy(context);
    expect(_text('入库时间  ${_date(context, _first)}'), findsOneWidget);
    expect(
      _text('最后移出机库  ${copy.dateTime(context, ship.removedAt!)}'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('hangar-detail-upgrade-chain-toggle')),
      findsNothing,
    );
    for (final label in ['入库日期', '最早购买', '升级而来', '升级为', '官网记录', '估计', '由官网']) {
      expect(_text(label), findsNothing);
    }
  });

  testWidgets('formerly owned hangar hides log-only rows and counts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final port = _Inventory(
      LocalHangarSnapshot(
        revision: 1,
        ships: [],
        formerShips: [
          LocalHangarShip(
            id: 'log-only',
            title: _a,
            fromLog: true,
            removedAt: DateTime.parse(_second),
          ),
          LocalHangarShip(
            id: 'former',
            title: _b,
            removedAt: DateTime.parse(_third),
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      app(
        SizedBox(height: 960, child: LocalHangarPage(port: port, onRead: null)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('hangar-former')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('local-hangar-ship-former')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('local-hangar-ship-log-only')),
      findsNothing,
    );
    final copy = LocalHangarCopy(tester.element(find.byType(LocalHangarPage)));
    expect(find.text(copy.count(1)), findsOneWidget);
    expect(find.text(copy.count(2)), findsNothing);
    expect(find.byKey(const Key('hangar-show-log-ships')), findsNothing);
    expect(_text('显示由日志补出的船'), findsNothing);
  });

  testWidgets('legacy former detail keeps date labels and local removal time', (
    tester,
  ) async {
    final ship = _ship(null, former: true);
    final context = await _details(tester, ship, former: true);
    final copy = LocalHangarCopy(context);
    expect(_text('入库时间  ${_date(context, _first)}'), findsOneWidget);
    expect(
      _text('最后移出机库  ${copy.dateTime(context, ship.removedAt!)}'),
      findsOneWidget,
    );
    for (final label in ['入库日期', '最早购买', '受赠', '官网记录', '估计', '由官网']) {
      expect(_text(label), findsNothing);
    }
  });

  testWidgets(
    'visitor and self hangar modules exclude incoming log-only ships',
    (tester) async {
      for (final editable in [false, true]) {
        final payload = page(editable: editable, modules: {});
        (payload['profile']! as Map<String, Object?>)['hangar'] = {
          'logStatus': 'incomplete',
          'ships': [
            {
              'code': 'example-ship-b',
              'displayName': _b,
              'isInventoryEntry': true,
            },
            {
              'code': 'example-ship-a',
              'displayName': _a,
              'isInventoryEntry': true,
              'fromLog': true,
              'logFacts': {
                'origin': 'giftClaimed',
                'currentSince': _third,
                'earliestPurchase': _first,
                'upgradeChain': [_step(_a, _b, _second), _step(_b, _c, _third)],
                'removal': {
                  'reason': 'reclaimed',
                  'source': 'log',
                  'on': _third,
                },
              },
            },
          ],
        };
        final PersonalProfileSnapshot snapshot = parsePersonalProfileSnapshot(
          payload,
        );
        expect(snapshot.hangarSummary.shipCount, 1);
        expect(legacyProfileHangar(payload)!.ships.single.title, _b);
        await tester.pumpWidget(
          app(ProfileHangarShowcase(summary: snapshot.hangarSummary)),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('profile-hangar-count-panel')),
          findsOneWidget,
        );
        for (final label in [
          '入库日期',
          '最早购买',
          '升级而来',
          '受赠',
          '回收',
          '官网记录',
          '估计',
          '由官网机库日志补出',
          '显示由日志补出的船',
          '读取机库日志暂停了',
          '这次没读到机库日志',
        ]) {
          expect(_text(label), findsNothing);
        }
      }
    },
  );
}

class _Inventory implements LocalHangarPort {
  _Inventory(this.snapshot);

  final LocalHangarSnapshot snapshot;

  @override
  Future<LocalHangarSnapshot> read() async => snapshot;

  @override
  Future<LocalHangarSnapshot> save(
    String operationId,
    int expectedRevision, {
    bool confirmEmpty = false,
  }) => throw UnimplementedError();
}
