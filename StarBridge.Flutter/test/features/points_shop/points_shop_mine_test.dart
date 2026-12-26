import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/chat_bubble_composition.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_mine.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../daily_sign/daily_sign_fakes.dart';
import '../friends/social_layout_test.dart' show size;
import 'chat_bubble_equipment_test.dart' as appearance;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

final class _Visors extends ChangeNotifier implements PointsVisorSwitch {
  _Visors({this.worn, this.blocked});

  @override
  String? worn;
  String? blocked;
  final wears = <String>[];

  void updateBlocked(String? value) {
    blocked = value;
    notifyListeners();
  }

  @override
  String? blockedReason(String itemId) => blocked;

  @override
  void wear(String itemId) {
    wears.add(itemId);
    worn = itemId;
    notifyListeners();
  }
}

final class _CountingPort extends FakePointsShopPort {
  int reads = 0;

  @override
  Future<PointsRead<List<PointsOwnedItem>>> owned() {
    reads++;
    return super.owned();
  }
}

FakePointsShopPort _port() => FakePointsShopPort()
  ..catalogRead = PointsReadOk(
    PointsCatalog(
      quality: const {'steel': 250},
      milestones: const {},
      items: const [g1, verdict, nightshade, showcase],
    ),
  )
  ..ownedRead = const PointsReadOk([
    PointsOwnedItem(
      itemId: 'slot.favorite-showcase',
      source: 'redeem',
      total: 3,
    ),
    PointsOwnedItem(itemId: 'visor.verdict-v2', source: 'redeem'),
    // D417: retired, no longer in the catalog.
    PointsOwnedItem(itemId: 'bubble.cockpit', source: 'redeem'),
  ]);

Future<PointsShopController> _mount(
  WidgetTester tester, {
  PointsShopController? controller,
  PointsVisorSwitch? visors,
  List<PointsCatalogItem>? used,
  bool privateMedia = false,
}) async {
  size(tester, const Size(1440, 1100));
  final shop = controller ?? PointsShopController(_port());
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: privateMedia),
      child: scopedApp(
        Scaffold(
          body: PointsScope(
            balance: balance,
            focus: focus,
            child: PointsShopPage(
              key: UniqueKey(),
              controller: shop,
              visors: visors,
              onUse: (_, item, _) => used?.add(item),
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return shop;
}

void main() {
  testWithShowcaseArt('D415 我的 is the first tab and lists what you own', (
    tester,
  ) async {
    final controller = await _mount(tester, visors: _Visors());
    addTearDown(controller.dispose);

    final mine = find.byKey(const ValueKey('points-tab-mine'));
    final all = find.byKey(const ValueKey('points-tab-all'));
    expect(tester.getTopLeft(mine).dy, lessThan(tester.getTopLeft(all).dy));
    await tester.tap(mine);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('points-mine')), findsOneWidget);
    expect(find.byKey(const Key('points-card-visor.verdict-v2')), findsNothing);
    for (final id in ['visor.default', 'visor.verdict-v2']) {
      expect(find.byKey(ValueKey('points-mine-visor-$id')), findsOneWidget);
    }
    // Not owned, and retired ids the catalog no longer carries, never show.
    expect(
      find.byKey(const ValueKey('points-mine-visor-visor.nightshade-v2')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('points-mine-bubble-bubble.cockpit')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('points-mine-empty-chatBubble')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('points-mine-strip-slot.favorite-showcase')),
      findsOneWidget,
    );
    // D1178: the free celebration is not a shop item.
    expect(
      find.byKey(const ValueKey('points-mine-strip-celebration.g1')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWithShowcaseArt('D415 the shop reopens on the last tab', (tester) async {
    final controller = PointsShopController(_port());
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller);
    await tester.tap(find.byKey(const ValueKey('points-tab-mine')));
    await tester.pumpAndSettle();
    expect(controller.lastTab, 'mine');

    await _mount(tester, controller: controller);
    expect(find.byKey(const ValueKey('points-mine')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('points-tab-all')));
    await tester.pumpAndSettle();
    await _mount(tester, controller: controller);
    expect(controller.lastTab, isNull);
    expect(find.byKey(const ValueKey('points-mine')), findsNothing);
  });

  testWidgets('D415 a visor card wears it through the visor switch', (
    tester,
  ) async {
    final visors = _Visors(worn: 'visor.verdict-v2');
    final controller = PointsShopController(_port())..lastTab = 'mine';
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, visors: visors);

    expect(
      find.byKey(const ValueKey('points-mine-wear-visor.verdict-v2')),
      findsNothing,
      reason: 'the worn visor shows 使用中, not a switch',
    );
    await tester.tap(
      find.byKey(const ValueKey('points-mine-wear-visor.default')),
    );
    await tester.pumpAndSettle();
    expect(visors.wears, ['visor.default']);
    expect(
      find.byKey(const ValueKey('points-mine-wear-visor.verdict-v2')),
      findsOneWidget,
    );
  });

  testWidgets('D415 a blocked visor stays visible, greyed with its reason', (
    tester,
  ) async {
    final visors = _Visors(blocked: 'mineVisorBusy');
    final controller = PointsShopController(_port())..lastTab = 'mine';
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, visors: visors);

    final wear = find.byKey(const ValueKey('points-mine-wear-visor.default'));
    expect(wear, findsOneWidget);
    await tester.tap(wear, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(visors.wears, isEmpty);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('points-mine-visor-visor.default')),
        matching: find.textContaining('稍后再试'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an owned visor that cannot be worn says why once in details', (
    tester,
  ) async {
    final visors = _Visors(blocked: 'mineVisorUnavailable');
    final controller = PointsShopController(_port())..lastTab = 'visor';
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, visors: visors);

    await tester.tap(
      find.byKey(const ValueKey('points-card-visor.verdict-v2')),
    );
    await tester.pumpAndSettle();
    expect(find.text('这款外观暂时不能用'), findsOneWidget);
    final action = find.byKey(const ValueKey('points-redeem-confirm-action'));
    expect(
      find.descendant(of: action, matching: find.text('这款外观暂时不能用')),
      findsNothing,
    );
    await tester.tap(action, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(visors.wears, isEmpty);
  });

  testWidgets('an owned visor still being read shows 正在读取 on the button', (
    tester,
  ) async {
    final visors = _Visors(blocked: 'mineVisorReading');
    final controller = PointsShopController(_port())..lastTab = 'visor';
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, visors: visors);

    await tester.tap(find.byKey(const ValueKey('points-card-visor.verdict-v2')));
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('points-redeem-confirm-action'));
    expect(
      find.descendant(of: action, matching: find.text('正在读取…')),
      findsOneWidget,
    );
    expect(find.text('正在读取…'), findsOneWidget);
    expect(find.text('这款外观暂时不能用'), findsNothing);
  });

  testWidgets('visor switches at 10s, retries ownership and clears on recovery', (
    tester,
  ) async {
    final visors = _Visors();
    final fixture = _port();
    final port = _CountingPort()
      ..catalogRead = fixture.catalogRead
      ..ownedRead = fixture.ownedRead;
    final shop = PointsShopController(port)..lastTab = 'visor';
    addTearDown(shop.dispose);
    await _mount(tester, controller: shop, visors: visors);
    await tester.tap(find.byKey(const ValueKey('points-card-visor.verdict-v2')));
    await tester.pumpAndSettle();
    final action = find.byKey(const ValueKey('points-redeem-confirm-action'));
    final reason = find.text('暂时读不到积分记录，正在重试');
    final retry = find.byKey(const ValueKey('points-visor-retry'));
    visors.updateBlocked('mineVisorReading');
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    visors.updateBlocked(null);
    await tester.pump();
    visors.updateBlocked('mineVisorReading');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 9999));
    expect(find.text('正在读取…'), findsOneWidget);
    expect(retry, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.text('正在读取…'), findsNothing);
    expect(
      find.descendant(of: action, matching: find.text('立即装备')),
      findsOneWidget,
    );
    expect(reason, findsOneWidget);
    final before = port.reads;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(port.reads, before + 1);
    expect(reason, findsOneWidget);
    visors.updateBlocked(null);
    await tester.pump();
    expect(reason, findsNothing);
    expect(retry, findsNothing);
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(visors.wears, ['visor.verdict-v2']);
  });

  testWidgets('D415 Verdict shows its key visual (the opening frame)', (
    tester,
  ) async {
    final controller = PointsShopController(_port())..lastTab = 'mine';
    addTearDown(controller.dispose);
    await _mount(
      tester,
      controller: controller,
      visors: _Visors(),
      privateMedia: true,
    );

    final image = tester.widget<Image>(
      find
          .descendant(
            of: find.byKey(
              const ValueKey('points-mine-visor-visor.verdict-v2'),
            ),
            matching: find.byType(Image),
          )
          .first,
    );
    expect(
      (image.image as AssetImage).assetName,
      'assets/overlay-appearances/Verdict-hero-opening.png',
    );
  });

  testWidgets('Verdict card shows Visor without private media', (
    tester,
  ) async {
    await tester.pumpWidget(
      DefaultAssetBundle(
        bundle: PrivateMediaBundle(present: false),
        child: scopedApp(
          const Scaffold(
            body: SizedBox(
              width: 260,
              height: 160,
              child: PointsItemArt(item: verdict),
            ),
          ),
          InteractionSuite.standard,
        ),
      ),
    );
    final fallback = find.byWidgetPredicate(
      (widget) =>
          widget is Image &&
          widget.image ==
              const AssetImage('assets/overlay-appearances/Visor.png'),
    );
    await tester.pumpAndSettle();
    expect(fallback, findsOneWidget);
    await tester.runAsync(() async {
      await precacheImage(
        tester.widget<Image>(fallback).image,
        tester.element(fallback),
      );
    });
    await tester.pump();
    expect(
      tester
          .widget<RawImage>(
            find.descendant(of: fallback, matching: find.byType(RawImage)),
          )
          .image,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWithShowcaseArt('D415 strips open where the item is set up', (
    tester,
  ) async {
    final used = <PointsCatalogItem>[];
    final controller = PointsShopController(_port())..lastTab = 'mine';
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, used: used);

    await tester.tap(
      find.byKey(const ValueKey('points-mine-use-slot.favorite-showcase')),
    );
    await tester.tap(
      find.byKey(const ValueKey('points-mine-browse-chatBubble')),
    );
    await tester.pumpAndSettle();
    expect(used.map((item) => item.id), ['slot.favorite-showcase']);
    // No bubbles on sale here, so 去看看 lands on 全部.
    expect(controller.lastTab, isNull);
    expect(find.byKey(const ValueKey('points-mine')), findsNothing);
  });

  testWidgets('D415 a bubble card equips through the shared switch', (
    tester,
  ) async {
    size(tester, const Size(1440, 1100));
    final equips = <Object?>[];
    final host =
        DailySignTestHost(
            (request) => switch (request.name) {
              appearance.read => appearance.equipped('bubble.verdict', 1),
              appearance.equip => () {
                equips.add(request.payload['itemId']);
                return appearance.selection(
                  request.payload['itemId'] as String?,
                  2,
                );
              }(),
              'points.readOwned' => {
                'schemaVersion': 1,
                'items': [
                  {'itemId': 'bubble.verdict', 'source': 'redeem'},
                  {'itemId': 'bubble.nightshade', 'source': 'redeem'},
                ],
              },
              _ => throw StateError('Unexpected ${request.name}'),
            },
            supported: false,
          )
          ..session.acceptHostCapabilities([
            appearance.read,
            appearance.equip,
            'points.readOwned',
          ]);
    addTearDown(host.close);
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog({
          'items': [
            {'id': 'bubble.verdict', 'kind': 'chat_bubble', 'price': 5000},
            {'id': 'bubble.nightshade', 'kind': 'chat_bubble', 'price': 5000},
          ],
        }),
      )
      ..ownedRead = const PointsReadOk([
        PointsOwnedItem(itemId: 'bubble.verdict', source: 'redeem'),
        PointsOwnedItem(itemId: 'bubble.nightshade', source: 'redeem'),
      ]);
    final controller = PointsShopController(port)..lastTab = 'mine';
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: AppChatBubbleSkins(
            account: const AlwaysStoppedAnimation(
              AccountProjection(
                sessionState: AccountSessionState.signedIn,
                operation: AccountOperation.none,
                generation: 1,
                profileFreshness: AccountProfileFreshness.live,
                identity: AccountIdentityProjection.unavailable(),
                compatibility: AccountCompatibilityProjection.unavailable(),
                localeOptions: [],
                timeZoneOptions: [],
              ),
            ),
            session: host.session,
            child: PointsShopPage(controller: controller, onUse: (_, _, _) {}),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('points-mine-wear-bubble.verdict')),
      findsNothing,
      reason: 'the equipped bubble shows 使用中',
    );
    await tester.tap(
      find.byKey(const ValueKey('points-mine-wear-bubble.nightshade')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('points-mine-wear-none')));
    await tester.pumpAndSettle();
    expect(equips, ['bubble.nightshade', null]);
  });

  testWidgets('a failed bubble read says so and offers 立即重试', (tester) async {
    size(tester, const Size(1440, 1100));
    var failures = 1;
    var reads = 0;
    final host =
        DailySignTestHost(
            (request) => switch (request.name) {
              appearance.read => () {
                reads++;
                return appearance.equipped(null, 1);
              }(),
              'points.readOwned' => {
                'schemaVersion': 1,
                'items': [
                  {'itemId': 'bubble.nightshade', 'source': 'redeem'},
                ],
              },
              _ => throw StateError('Unexpected ${request.name}'),
            },
            supported: false,
            bridgeError: (request) =>
                request.name == appearance.read && failures-- > 0
                ? const BridgeErrorBody(
                    code: 'appearance.unavailable',
                    message: 'restoring',
                    retryable: true,
                  )
                : null,
          )
          ..session.acceptHostCapabilities([
            appearance.read,
            appearance.equip,
            'points.readOwned',
          ]);
    addTearDown(host.close);
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog({
          'items': [
            {'id': 'bubble.nightshade', 'kind': 'chat_bubble', 'price': 5000},
          ],
        }),
      )
      ..ownedRead = const PointsReadOk([
        PointsOwnedItem(itemId: 'bubble.nightshade', source: 'redeem'),
      ]);
    final controller = PointsShopController(port)..lastTab = 'mine';
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: AppChatBubbleSkins(
            account: const AlwaysStoppedAnimation(
              AccountProjection(
                sessionState: AccountSessionState.signedIn,
                operation: AccountOperation.none,
                generation: 1,
                profileFreshness: AccountProfileFreshness.live,
                identity: AccountIdentityProjection.unavailable(),
                compatibility: AccountCompatibilityProjection.unavailable(),
                localeOptions: [],
                timeZoneOptions: [],
              ),
            ),
            session: host.session,
            child: PointsShopPage(controller: controller, onUse: (_, _, _) {}),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('读取当前气泡失败，正在重试'), findsWidgets);
    expect(find.textContaining('登录后可换气泡'), findsNothing);
    bool wearable() => tester
        .widget<OutlinedButton>(
          find.byKey(const ValueKey('points-mine-wear-bubble.nightshade')),
        )
        .enabled;
    expect(wearable(), isFalse);
    await tester.tap(find.byKey(const ValueKey('points-mine-bubble-retry')));
    await tester.pumpAndSettle();
    expect(reads, 2);
    expect(
      find.byKey(const ValueKey('points-mine-bubble-retry')),
      findsNothing,
    );
    expect(find.textContaining('读取当前气泡失败'), findsNothing);
    expect(wearable(), isTrue);
  });

  testWithShowcaseArt('D417 an older server still listing a retired bubble', (
    tester,
  ) async {
    final port = _port()
      ..catalogRead = PointsReadOk(
        PointsCatalog(
          quality: const {'steel': 250},
          milestones: const {},
          items: const [
            g1,
            verdict,
            showcase,
            PointsCatalogItem(
              id: 'bubble.cockpit',
              kind: PointsItemKind.chatBubble,
              price: 3500,
            ),
          ],
        ),
      );
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await _mount(tester, controller: controller, visors: _Visors());

    expect(
      find.byKey(const ValueKey('points-card-bubble.cockpit')),
      findsNothing,
    );
    expect(controller.shelves[PointsItemKind.chatBubble], isEmpty);
    await tester.tap(find.byKey(const ValueKey('points-tab-mine')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('points-mine-bubble-bubble.cockpit')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
