import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_tab_store.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

Future<void> _mount(
  WidgetTester tester,
  PointsShopController controller,
) async {
  size(tester, const Size(1440, 1000));
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: false),
      child: scopedApp(
        Scaffold(
          body: PointsScope(
            balance: balance,
            focus: focus,
            child: PointsShopPage(
              key: UniqueKey(),
              controller: controller,
              onUse: (_, _, _) {},
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWithShowcaseArt('D415 a fresh start reopens the tab the Host kept', (
    tester,
  ) async {
    final store = InMemoryPointsShopTabStore('mine');
    final controller = PointsShopController(
      FakePointsShopPort(),
      tabStore: store,
    );
    addTearDown(controller.dispose);
    await _mount(tester, controller);
    expect(find.byKey(const ValueKey('points-mine')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('points-tab-all')));
    await tester.pumpAndSettle();
    expect(store.writes, [null]);

    // The next start reads 全部 back.
    final next = PointsShopController(FakePointsShopPort(), tabStore: store);
    addTearDown(next.dispose);
    await _mount(tester, next);
    expect(find.byKey(const ValueKey('points-mine')), findsNothing);
  });

  testWidgets('a pick in this run beats a saved tab that arrives late', (
    tester,
  ) async {
    final memory = PointsShopTabMemory(InMemoryPointsShopTabStore('mine'))
      ..tab = 'discount';
    await memory.restore();
    expect(memory.tab, 'discount');
  });

  test('another profile reads its own tab', () async {
    final store = InMemoryPointsShopTabStore('mine');
    final memory = PointsShopTabMemory(store);
    await memory.restore();
    expect(memory.tab, 'mine');
    memory.reset();
    expect(memory.tab, isNull);
    store.tab = 'visor';
    await memory.restore();
    expect(memory.tab, 'visor');
  });

  testWithShowcaseArt(
    'a saved bubble tab with no bubbles on sale opens on 全部',
    (tester) async {
      final controller = PointsShopController(
        FakePointsShopPort(),
        tabStore: InMemoryPointsShopTabStore('chatBubble'),
      );
      addTearDown(controller.dispose);
      await _mount(tester, controller);
      expect(
        find.byKey(const Key('points-card-visor.verdict-v2')),
        findsOneWidget,
      );
    },
  );

  testWidgets('a saved 限时折扣 tab read before the catalog is kept', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(
          quality: const {'steel': 250},
          milestones: const {},
          items: const [g1, verdict, nightshade, showcase],
        ),
      );
    final controller = PointsShopController(
      port,
      tabStore: InMemoryPointsShopTabStore('discount'),
    );
    addTearDown(controller.dispose);
    await _mount(tester, controller);
    expect(controller.lastTab, 'discount');
    // 限时折扣 shows offers only, without regular items.
    expect(find.byKey(const Key('points-card-visor.verdict-v2')), findsNothing);
    expect(
      find.byKey(const ValueKey('points-card-visor.nightshade-v2')),
      findsOneWidget,
    );
  });

  test('a Host without the store is asked again on a later refresh', () async {
    final store = InMemoryPointsShopTabStore('mine')..available = false;
    final memory = PointsShopTabMemory(store);
    await memory.restore();
    expect(memory.tab, isNull);
    store.available = true;
    await memory.restore();
    expect(memory.tab, 'mine');
  });

  test('switching profile tells the page to go back to 全部', () async {
    final memory = PointsShopTabMemory(InMemoryPointsShopTabStore('mine'));
    await memory.restore();
    var told = 0;
    memory.addListener(() => told++);
    memory.reset();
    expect((told, memory.tab), (1, null));
  });

  test('opening an item counts as a pick', () async {
    final memory = PointsShopTabMemory(InMemoryPointsShopTabStore('mine'))
      ..markPicked();
    await memory.restore();
    expect(memory.tab, isNull);
  });

  for (final (name, capable, payload, expected) in [
    ('saved tab', true, {'available': true, 'tab': 'mine'}, 'mine'),
    ('unknown value', true, {'available': true, 'tab': 'trading'}, null),
    ('no profile', true, {'available': false, 'tab': 'mine'}, null),
    ('older Host', false, {'available': true, 'tab': 'mine'}, null),
  ]) {
    testWidgets('bridge store: $name', (tester) async {
      final writes = <Object?>[];
      final host =
          DailySignTestHost(
              (request) => switch (request.name) {
                'points.shopTab.read' => {'schemaVersion': 1, ...payload},
                'points.shopTab.write' => () {
                  writes.add(request.payload['tab']);
                  return {'schemaVersion': 1, ...payload};
                }(),
                _ => throw StateError('Unexpected ${request.name}'),
              },
              supported: false,
            )
            ..session.acceptHostCapabilities([
              if (capable) BridgePointsShopTabStore.capability,
            ]);
      addTearDown(host.close);
      final store = BridgePointsShopTabStore(host.session);

      expect(await store.read(), expected);
      await store.write('visor');
      expect(writes, capable ? ['visor'] : isEmpty);
    });
  }
}
