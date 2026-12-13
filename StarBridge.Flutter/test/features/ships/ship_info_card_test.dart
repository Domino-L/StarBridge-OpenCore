import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/features/communities/community_ship_detail_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_ships_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_log_data.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_favorite_ships.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_local_projection.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';
import 'package:starbridge_flutter/features/ships/ship_info_card.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';
import 'package:starbridge_flutter/shared/remote_image_loader.dart';
import 'package:starbridge_flutter/shared/ships/scm_ship_thumbnail.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../support/synthetic_image.dart';
import '../communities/bridge_communities_test.dart' show CommunityHarness;
import '../communities/community_ships_test.dart' show shipPage, shipRow;
import '../communities/community_workspace_test.dart' show WorkspaceTestPort;
import '../official_fleet/polish_evidence_refresh_test.dart' show app;

const _asset = 'assets/ships/synthetic-info-card.png';
const _missingAsset = 'assets/ships/missing-info-card.png';
const _name = 'Perseus';
const _id = 'fixture-ship';
const _hero = Key('profile-ship-data-hero');
const _mine = Key('ship-info-mine');
const _specs = Key('ship-info-specifications');
const _placeholder = Key('ship-info-placeholder');
const _locale = Locale('zh', 'CN');

const _fields = [
  ('length', '100', 'm'),
  ('width', '56', 'm'),
  ('height', '22', 'm'),
  ('crew', '4–6', '人'),
  ('seats', '6', ''),
  ('cargo', '96', 'SCU'),
  ('flight.speed.scm', '170', 'm/s'),
  ('flight.speed.max', '980', 'm/s'),
  ('dps.pilotDps', '110.5', 'DPS'),
  ('dps.turretDps', '125', 'DPS'),
  ('shield.hp', '20000', 'HP'),
];

Map<String, Object?> _specification({
  String state = 'ready',
  List<(String, String, String)> fields = _fields,
}) => {
  'state': state,
  'modelName': _name,
  'dataVersion': 'fixture-4',
  'groups': [
    {
      'key': 'overview',
      'fields': [
        for (final (key, value, unit) in fields)
          {'key': key, 'value': value, 'unit': unit},
      ],
    },
  ],
};

class _Bundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async => switch (key) {
    _asset => syntheticImageData(),
    _missingAsset => throw FlutterError('Missing fixture art'),
    _ => rootBundle.load(key),
  };
}

class _OnlineMode extends ChangeNotifier implements ConnectionModeControl {
  @override
  ConnectionModeSnapshot get snapshot => const ConnectionModeSnapshot();
  @override
  bool get allowsOnlineTraffic => true;
  @override
  bool get busy => false;
  @override
  bool get failed => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
}

class _CommunityPort extends WorkspaceTestPort implements CommunityShipsPort {
  final page = CommunityShipsPage.parse({
    ...shipPage(),
    'ships': [
      {
        ...shipRow(),
        'ownerCallsign': 'Fixture sharer',
        'hasCustomImage': false,
      },
    ],
  });

  @override
  bool get shipsAvailable => true;

  @override
  Future<CommunityShipsPage> readShips(
    String targetRef, {
    int offset = 0,
    String? revision,
    CommunityShipQuery? query,
  }) async => page;
}

PersonalProfileSnapshot _snapshot({bool editable = false}) =>
    parsePersonalProfileSnapshot({
      'schemaVersion': 1,
      'editable': editable,
      'profile': {
        'isPublic': true,
        'identity': {'callSign': 'Fixture', 'gameHandle': 'Fixture'},
        'content': {
          'favoriteShipCodes': [_id],
        },
        'hangar': {
          'ships': [
            {
              'code': _id,
              'displayName': _name,
              'mine': {'origin': 'giftClaimed'},
              'presentation': {
                'title': _name,
                'catalogId': _id,
                'priceUsd': 800,
                'deliveryStatus': 'flyable',
                'mine': {'acquiredOn': '2025-06-12'},
              },
            },
          ],
        },
      },
    });

PersonalProfileSnapshot _local({
  String? asset,
  num? price = 800,
  bool former = true,
  bool legacy = false,
  DateTime? acquiredOn,
  String? origin = 'giftClaimed',
}) {
  final ship = LocalHangarShip(
    id: _id,
    title: _name,
    cn: '英仙座',
    tw: '英仙座',
    manufacturer: 'RSI',
    category: 'combat',
    sizeClass: 'large',
    deliveryStatus: 'flyable',
    priceUsd: price,
    acquiredOn: acquiredOn,
    addedAt: DateTime(2025, 6, 12, 14, 45),
    imageAsset: asset,
    removedAt: former ? DateTime(2026, 7, 18, 21, 30) : null,
    logFacts: LocalHangarLogFacts(origin: origin),
  );
  return projectLocalProfile(
    _snapshot(editable: true),
    {
      'favoriteShipIds': [_id],
    },
    LocalHangarSnapshot(
      revision: 1,
      ships: former ? [] : [ship],
      formerShips: former ? [ship] : [],
      fromLegacyProfile: legacy,
    ),
    null,
  );
}

Future<void> _openProfile(
  WidgetTester tester,
  PersonalProfileShipSummary ship, {
  Locale locale = _locale,
  Map<String, Object?>? Function(String)? specifications,
  ChangeNotifier? notifier,
}) async {
  final page = app(
    Builder(
      builder: (context) => TextButton(
        onPressed: () => showProfileShipDataDialog(
          context,
          ship,
          source: InteractionSource.keyboard,
        ),
        child: const Text('Open fixture'),
      ),
    ),
    locale,
  );
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: _Bundle(),
      child: specifications == null
          ? page
          : ShipThumbnailScope(
              // Without cached facts the card starts the shared read; this
              // fixture's read finds nothing, like a failed lookup.
              read: (_) async => null,
              specifications: specifications,
              notifier: notifier,
              child: page,
            ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open fixture'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('local former ship shows dates and origin only', (tester) async {
    final ship = _local(acquiredOn: DateTime(2025, 6, 14)).favoriteShips.single;
    await _openProfile(tester, ship);
    final history = find.byKey(_mine);
    expect(history, findsOneWidget);
    expect(find.text('我的这艘'), findsOneWidget);
    expect(find.text('曾拥有'), findsOneWidget);
    expect(find.text('入库日期'), findsOneWidget);
    expect(find.text('受赠'), findsOneWidget);
    expect(find.text('最后移出机库'), findsOneWidget);
    final format = MaterialLocalizations.of(tester.element(history))
        .formatCompactDate;
    expect(find.text(format(DateTime(2025, 6, 14))), findsOneWidget);
    expect(find.text(format(DateTime(2026, 7, 18))), findsOneWidget);
    expect(find.text(format(DateTime(2025, 6, 12))), findsNothing);
    final labels = tester.widgetList<Text>(
      find.descendant(of: history, matching: find.byType(Text)),
    );
    for (final label in labels) {
      expect(label.data, isNot(matches(r'第\s*\d|\d\s*次|\d{1,2}:\d{2}')));
    }
  });

  testWidgets(
    'local added date is a fallback and an unknown origin is omitted',
    (tester) async {
      final ship = _local(
        former: false,
        origin: 'unknown-fixture',
      ).favoriteShips.single;
      await _openProfile(tester, ship);
      final format = MaterialLocalizations.of(tester.element(find.byKey(_mine)))
          .formatCompactDate;
      expect(find.text(format(DateTime(2025, 6, 12))), findsOneWidget);
      expect(find.text('来源'), findsNothing);
      expect(find.text('最后移出机库'), findsNothing);
    },
  );

  testWidgets('visitor favorites never show the local history', (tester) async {
    await _openProfile(tester, _snapshot().favoriteShips.single);
    expect(find.byKey(_mine), findsNothing);
    expect(find.byKey(const Key('ship-info-sharer')), findsNothing);
  });

  testWidgets('community dialog shows the sharer without local history', (
    tester,
  ) async {
    final port = _CommunityPort();
    addTearDown(port.changes.close);
    await tester.pumpWidget(
      app(
        CommunityShipDetailDialog(
          port: port,
          page: port.page,
          shipRef: port.page.ships.single.shipRef,
          ownerTargetFactory: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ShipInfoCard), findsOneWidget);
    expect(find.byKey(const Key('ship-info-sharer')), findsOneWidget);
    expect(find.text('分享者'), findsOneWidget);
    expect(find.text('Fixture sharer'), findsOneWidget);
    expect(find.byKey(_mine), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'menu uses a display-only projection without a specification scope',
    (tester) async {
      final menu = MenuProfileView.parse(MenuProfileView.encodeSelf(_local()));
      await _openProfile(tester, menu.snapshot!.favoriteShips.single);
      final context = tester.element(find.byType(ShipInfoCard));
      expect(
        context.getInheritedWidgetOfExactType<ShipThumbnailScope>(),
        isNull,
      );
      expect(find.byKey(_specs), findsNothing);
      expect(find.byKey(_mine), findsNothing);
    },
  );

  test(
    'snapshot parsing and menu serialization omit the local-only history',
    () {
      for (final isEditable in [true, false]) {
        expect(
          _snapshot(editable: isEditable).favoriteShips.single.mine,
          isNull,
        );
      }
      final own = _local();
      expect(own.favoriteShips.single.mine, isNotNull);
      expect(_local(legacy: true).favoriteShips.single.mine, isNull);
      expect(
        jsonEncode(MenuProfileView.encodeSelf(own)),
        isNot(contains('"mine"')),
      );
    },
  );

  testWidgets('ready cache yields six equal cells and versioned attribution', (
    tester,
  ) async {
    await _openProfile(
      tester,
      _local().favoriteShips.single,
      specifications: (model) => model == _name ? _specification() : null,
    );
    final cells = [
      for (final key in [
        'length',
        'crew',
        'cargo',
        'flight.speed.scm',
        'dps',
        'shield.hp',
      ])
        find.byKey(Key('ship-info-spec-$key')),
    ];
    expect(find.byKey(_specs), findsOneWidget);
    for (final cell in cells) {
      expect(cell, findsOneWidget);
      expect(
        tester.getSize(cell).width,
        closeTo(tester.getSize(cells.first).width, .01),
      );
    }
    expect(find.text('宽 56 m · 高 22 m'), findsOneWidget);
    expect(find.text('最大速度 980 m/s'), findsOneWidget);
    expect(find.text('110.5 + 125 DPS'), findsOneWidget);
    expect(find.text('驾驶员 + 炮塔'), findsOneWidget);
    expect(find.text('规格来自 SCM 舰船资料 · 数据版本 fixture-4'), findsOneWidget);
  });

  testWidgets('partial data only renders populated cells', (tester) async {
    await _openProfile(
      tester,
      _local().favoriteShips.single,
      specifications: (_) => _specification(
        fields: [
          ('cargo', '96', 'SCU'),
          ('dps.turretDps', '125', 'DPS'),
          ('shield.hp', '—', 'HP'),
        ],
      ),
    );
    expect(find.byKey(const Key('ship-info-spec-cargo')), findsOneWidget);
    expect(find.byKey(const Key('ship-info-spec-dps')), findsOneWidget);
    expect(find.text('125 DPS'), findsOneWidget);
    expect(find.text('炮塔'), findsOneWidget);
    expect(find.text('驾驶员'), findsNothing);
    for (final absent in ['length', 'crew', 'flight.speed.scm', 'shield.hp']) {
      expect(find.byKey(Key('ship-info-spec-$absent')), findsNothing);
    }
    expect(find.text('—'), findsNothing);
  });

  testWidgets('pending, not found and failed specifications stay hidden', (
    tester,
  ) async {
    final changed = ChangeNotifier();
    addTearDown(changed.dispose);
    Map<String, Object?>? response;
    await _openProfile(
      tester,
      _local().favoriteShips.single,
      specifications: (_) => response,
      notifier: changed,
    );
    for (final unavailable in [
      null,
      _specification(state: 'notFound'),
      _specification(state: 'ambiguous'),
      {..._specification(), 'stale': true},
      {..._specification(), 'groups': false},
    ]) {
      response = unavailable;
      changed.notifyListeners();
      await tester.pump();
      expect(find.byKey(_specs), findsNothing);
      expect(find.text('—'), findsNothing);
    }
    response = _specification();
    changed.notifyListeners();
    await tester.pump();
    expect(find.byKey(_specs), findsOneWidget);
  });

  testWidgets('missing or invalid art keeps the same cover-frame height', (
    tester,
  ) async {
    double? height;
    for (final asset in [null, _missingAsset, _asset]) {
      await _openProfile(tester, _local(asset: asset).favoriteShips.single);
      final hero = find.byKey(_hero);
      height ??= tester.getSize(hero).height;
      expect(tester.getSize(hero).height, height);
      if (asset == _asset) {
        final image = find.descendant(of: hero, matching: find.byType(Image));
        final art = tester.widget<Image>(image);
        expect(art.fit, BoxFit.cover);
        expect((art.alignment as Alignment).y, greaterThan(0));
      } else {
        expect(find.byKey(_placeholder), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  for (final (locale, price, title, mine) in const [
    (_locale, '目录价格', '舰船资料', '我的这艘'),
    (Locale('zh', 'TW'), '目錄價格', '艦船資料', '我的這艘'),
    (Locale('en'), 'Catalog price', 'Ship details', 'My ship'),
  ]) {
    for (final width in [420.0, 760.0]) {
      testWidgets('${locale.toLanguageTag()} layout at $width', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 720);
        addTearDown(tester.view.reset);
        await _openProfile(
          tester,
          _local().favoriteShips.single,
          specifications: (_) => _specification(),
          locale: locale,
        );
        expect(find.text(price), findsOneWidget);
        expect(find.text(title), findsOneWidget);
        expect(find.text(mine), findsOneWidget);
        expect(find.text(r'$800 USD'), findsOneWidget);
        expect(find.textContaining('USD'), findsOneWidget);
        for (final wording in ['参考', '估值', '官网价值']) {
          expect(find.textContaining(wording), findsNothing);
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('unpriced ships omit the price and copy the primary name', (
    tester,
  ) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _openProfile(tester, _local(price: null).favoriteShips.single);
    expect(find.byKey(const Key('ship-info-price')), findsNothing);
    await tester.tap(find.byKey(const Key('ship-info-copy-name')));
    await tester.pump();
    expect(clipboard, '英仙座');
  });

  testWidgets('thumbnail and card share one specification request', (
    tester,
  ) async {
    final host = CommunityHarness(
      capabilities: ['ships.specifications'],
      responses: {
        'ships.specifications': {
          'schemaVersion': 1,
          'specifications': {
            ..._specification(),
            'thumbnailUrl': 'https://media.example.test/info-card.png',
          },
        },
      },
    );
    addTearDown(host.close);
    final mode = _OnlineMode();
    final loader = RemoteImageLoader(
      mode: mode,
      createClient: () => throw StateError('No network in this test'),
    );
    addTearDown(() async {
      await loader.retireAsync();
      loader.dispose();
      mode.dispose();
    });
    late ShipThumbnailScope scope;
    await tester.pumpWidget(
      app(
        RemoteImageScope(
          loader: loader,
          child: BridgeShipThumbnailScope(
            session: host.session,
            child: Builder(
              builder: (context) {
                scope = ShipThumbnailScope.of(context)!;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(host.requests, isEmpty);
    // The card asks first: that starts the one shared read, and the thumbnail
    // read that follows reuses it instead of requesting again.
    expect(scope.specificationsFor(_name), isNull);
    final thumbnail = scope.read!(_name);
    expect(scope.specificationsFor(_name), isNull);
    await tester.pumpAndSettle();
    expect(await thumbnail, 'https://media.example.test/info-card.png');
    expect(scope.specificationsFor(_name)?['dataVersion'], 'fixture-4');
    expect(
      host.requests.where((request) => request.name == 'ships.specifications'),
      hasLength(1),
    );
    // R1 P1: many other models read within the same minute never evict a live
    // lookup, so opening the card again does not read this model twice.
    for (var i = 0; i < 140; i++) {
      unawaited(scope.read!('Fixture model $i'));
    }
    await tester.pumpAndSettle();
    expect(scope.specificationsFor(_name)?['dataVersion'], 'fixture-4');
    await tester.pumpAndSettle();
    expect(
      host.requests.where(
        (request) =>
            request.name == 'ships.specifications' &&
            request.payload['model'] == _name,
      ),
      hasLength(1),
    );
  });
}
