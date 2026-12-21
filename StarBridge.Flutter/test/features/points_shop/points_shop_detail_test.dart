import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_decoration.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final _panel = find.byKey(const Key('points-shop-detail'));
final _primary = find.byWidgetPredicate(
  (w) =>
      w is StarBridgeActionButton &&
      w.controlKey == const Key('points-redeem-confirm-action'),
);
Finder _inside(Finder finder) => find.descendant(of: _panel, matching: finder);
PointsReadOk<PointsCatalog> _catalog(PointsCatalogItem item) => PointsReadOk(
  PointsCatalog(quality: const {}, milestones: const {}, items: [item]),
);
PointsCatalogItem _set(int price) => PointsCatalogItem(
  id: 'wallpapers.orison',
  kind: PointsItemKind.background,
  price: price,
  wallpapers: [for (var i = 50; i < 61; i++) 'w$i'],
);

Future<PointsShopController> _open(
  WidgetTester tester,
  FakePointsShopPort port,
  PointsCatalogItem item, {
  PointsItemAction? use,
  PointsItemAction? wear,
  bool present = false,
  double width = 1280,
}) async {
  size(tester, Size(width, 900));
  port.catalogRead = _catalog(item);
  final shop = PointsShopController(port);
  addTearDown(shop.dispose);
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: present),
      child: scopedApp(
        Scaffold(
          body: PointsShopPage(
            controller: shop,
            onUse: use ?? (_, _, _) {},
            onWearNow: wear,
          ),
        ),
        InteractionSuite.standard,
        reduce: true,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('points-card-${item.id}')));
  await tester.pumpAndSettle();
  expect(_panel, findsOneWidget);
  expect(port.redeemCalls, isEmpty);
  return shop;
}

class _DelayedPort extends FakePointsShopPort {
  final done = Completer<PointsRedeemOutcome>();
  @override
  Future<PointsRedeemOutcome> redeem({
    required String requestId,
    required String itemId,
    required int expectedPrice,
  }) {
    redeemCalls.add((requestId, itemId, expectedPrice));
    return done.future;
  }
}

void main() {
  testWidgets(
    'price change keeps the same panel and requires explicit reconfirmation',
    (tester) async {
      final port = FakePointsShopPort()
        ..redeemAnswers.addAll([
          const PointsRedeemRejected(PointsRedeemCode.priceChanged),
          const PointsRedeemed(price: 2400, balance: 5600),
        ]);
      await _open(tester, port, _set(2000));
      final panel = tester.element(_panel);
      expect(_inside(find.text('6,450')), findsOneWidget);
      port.catalogRead = _catalog(_set(2400));
      port.summaryRead = const PointsReadOk(
        PointsSummary(balance: 8000, earnedTotal: 8000, spentTotal: 0),
      );
      await tester.tap(_primary);
      await tester.pumpAndSettle();
      expect(tester.element(_panel), same(panel));
      expect(port.redeemCalls.single.$3, 2000);
      expect(_inside(find.text('价格变了，要继续吗？')), findsOneWidget);
      expect(
        _inside(find.textContaining('从 2,000 点变成了 2,400 点')),
        findsOneWidget,
      );
      expect(_inside(find.text('5,600')), findsOneWidget);
      await tester.tap(find.text('兑换 2,400 点'));
      await tester.pumpAndSettle();
      expect(port.redeemCalls.map((e) => e.$3), [2000, 2400]);
      expect(_panel, findsNothing);
      expect(find.byKey(const Key('points-redeem-success')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('price change can leave the balance short', (tester) async {
    final port = FakePointsShopPort()
      ..redeemAnswers.add(
        const PointsRedeemRejected(PointsRedeemCode.priceChanged),
      );
    await _open(tester, port, _set(2000));
    port.catalogRead = _catalog(_set(9000));
    await tester.tap(_primary);
    await tester.pumpAndSettle();
    expect(_inside(find.text('还差 550 点')), findsNWidgets(2));
    expect(_inside(find.text('兑换后余额')), findsNothing);
    expect(tester.widget<StarBridgeActionButton>(_primary).onActivate, isNull);
    expect(port.redeemCalls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed catalog refresh never resubmits the rejected price', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..redeemAnswers.add(
        const PointsRedeemRejected(PointsRedeemCode.priceChanged),
      );
    final shop = await _open(tester, port, _set(2000));
    port.catalogRead = const PointsUnreachable();
    await tester.tap(_primary);
    await tester.pumpAndSettle();
    expect(_panel, findsOneWidget);
    expect(tester.widget<StarBridgeActionButton>(_primary).onActivate, isNull);
    expect(_inside(find.text('兑换 2,000 点')), findsNothing);
    port.catalogRead = _catalog(_set(2400));
    await shop.refresh();
    await tester.pumpAndSettle();
    expect(_inside(find.text('兑换 2,400 点')), findsOneWidget);
    expect(port.redeemCalls, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'busy locks the next slot price and refuses repeated activation',
    (tester) async {
      final port = _DelayedPort();
      await _open(tester, port, showcase);
      expect(_inside(find.text('已有 1 / 最多 5 · 第 2 个')), findsOneWidget);
      expect(_inside(find.text('第 2 个')), findsOneWidget);
      expect(_inside(find.text('7,450')), findsOneWidget);
      final press = tester.widget<StarBridgeActionButton>(_primary).onActivate!;
      press(InteractionSource.pointer);
      press(InteractionSource.keyboard);
      await tester.pump();
      expect(
        tester.widget<StarBridgeActionButton>(_primary).onActivate,
        isNull,
      );
      expect(port.redeemCalls.single.$3, 1000);
      expect(_inside(find.text('兑换中')), findsOneWidget);
      port.done.complete(const PointsRedeemUnreachable(retryable: false));
      await tester.pumpAndSettle();
      expect(_panel, findsNothing);
      expect(port.redeemCalls, hasLength(1));
      // The suite wrapper and its native bar are one messenger entry.
      final bar = find.byType(SnackBar);
      expect(bar, findsOneWidget);
      expect(
        find.descendant(of: bar, matching: find.textContaining('暂时无法确认兑换结果')),
        findsOneWidget,
      );
      ScaffoldMessenger.of(tester.element(bar)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(bar, findsNothing, reason: 'No second message should be queued');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('owned items use existing actions without spending', (
    tester,
  ) async {
    for (final item in [verdict, _set(1000)]) {
      final port = FakePointsShopPort()
        ..ownedRead = PointsReadOk([
          PointsOwnedItem(itemId: item.id, source: 'redeem'),
        ]);
      String? used;
      await _open(
        tester,
        port,
        item,
        use: (_, item, _) => used = 'use',
        wear: (_, item, _) => used = 'wear',
      );
      expect(_inside(find.text('已拥有')), findsOneWidget);
      expect(_inside(find.text('当前余额')), findsNothing);
      await tester.tap(_primary);
      await tester.pumpAndSettle();
      expect(used, item == verdict ? 'wear' : 'use');
      expect(port.redeemCalls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets(
    'narrow wallpaper gallery reaches images beyond the first two rows',
    (tester) async {
      await _open(tester, FakePointsShopPort(), _set(900), width: 900);
      expect(tester.getSize(_panel), const Size(852, 720));
      String big() => tester
          .widgetList<WallpaperPickerThumbnail>(
            _inside(find.byType(WallpaperPickerThumbnail)),
          )
          .first
          .id;
      expect(big(), 'w50');
      final thumb = find.byKey(const Key('points-thumb-10'));
      await tester.scrollUntilVisible(
        thumb,
        70,
        scrollable: find
            .descendant(
              of: _inside(find.byType(GridView)),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(thumb);
      await tester.pumpAndSettle();
      expect(big(), 'w60');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'missing private visor images leave public artwork and redemption usable',
    (tester) async {
      await _open(tester, FakePointsShopPort(), verdict);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();
      expect(_inside(find.byType(PointsItemArt)), findsWidgets);
      expect(
        tester.widget<StarBridgeActionButton>(_primary).onActivate,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWithPromoArt(
    'visor starts with a contained game frame then opening and card',
    (tester) async {
      await _open(tester, FakePointsShopPort(), verdict, present: true);
      Image big() => tester.widget<Image>(_inside(find.byType(Image)).first);
      expect(big().fit, BoxFit.contain);
      for (final (i, key) in [
        'visor.verdict-v2.ingame',
        'visor.verdict-v2.hero',
        'visor.verdict-v2',
      ].indexed) {
        if (i != 0) {
          await tester.tap(find.byKey(ValueKey('points-thumb-$i')));
          await tester.pumpAndSettle();
        }
        expect(big().image, PointsShopArt.resolve(key));
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
