import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_redeem_success_effect.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_art.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_rail.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/restricted_files.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'points_private_media_bundle.dart';
import 'points_shop_fake_port.dart';

final class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(8450),
  );
}

const _hero = Key('points-hero-visor.verdict-v2');
const _showcaseCard = Key('points-card-slot.favorite-showcase');
const _highlight = Key('points-highlight-slot.favorite-showcase');

Future<PointsShopFocus> _mount(
  WidgetTester tester,
  Size window,
  FakePointsShopPort port, {
  bool still = false,
  InteractionSuite suite = InteractionSuite.standard,
  DateTime Function()? now,
  PointsShopController? shopController,
  PointsItemAction? onWearNow,
  PointsItemAction? onUse,
  void Function(PointsShopController)? onController,
  bool privateMedia = false,
}) async {
  size(tester, window);
  final controller = shopController ?? PointsShopController(port);
  onController?.call(controller);
  final focus = PointsShopFocus();
  final balance = _Balance();
  addTearDown(() {
    focus.dispose();
    controller.dispose();
    balance.state.dispose();
  });
  await tester.pumpWidget(
    DefaultAssetBundle(
      bundle: PrivateMediaBundle(present: privateMedia),
      child: scopedApp(
        Scaffold(
          body: MediaQuery(
            data: MediaQueryData(size: window, disableAnimations: still),
            child: PointsScope(
              balance: balance,
              focus: focus,
              child: PointsShopPage(
                controller: controller,
                onUse: onUse ?? (_, _, _) {},
                onWearNow: onWearNow,
                now: now ?? DateTime.now,
              ),
            ),
          ),
        ),
        suite,
        reduce: still,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return focus;
}

final _success = find.byKey(const Key('points-redeem-success'));
final _successUse = find.byKey(const Key('points-success-use'));

PointsRedeemSuccessPainter _successFrame(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(
                of: _success,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is CustomPaint &&
                      widget.painter is PointsRedeemSuccessPainter,
                ),
              ),
            )
            .painter!
        as PointsRedeemSuccessPainter;

Future<void> _confirmRedeem(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
  await tester.pump();
  await tester.pump();
}

Future<void> _redeemItem(WidgetTester tester, PointsCatalogItem item) async {
  final redeem = find.byKey(Key('points-redeem-${item.id}'));
  await tester.ensureVisible(redeem);
  await tester.tap(redeem);
  await tester.pumpAndSettle();
  await _confirmRedeem(tester);
}

class _RecordingController extends PointsShopController {
  _RecordingController(super.port);

  int calls = 0;

  @override
  Future<PointsRedeemOutcome> redeem(PointsCatalogItem item, int price) {
    calls++;
    return super.redeem(item, price);
  }
}

void main() {
  testWithShowcaseArt('journey milestone labels the earn table and ledger entry', (
    tester,
  ) async {
    final base = exampleCatalog();
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(
          quality: base.quality,
          milestones: {...base.milestones, 'journey': 1725},
          items: base.items,
        ),
      );
    await _mount(tester, const Size(1440, 1000), port, still: true);
    final table = find.byType(PointsEarnTable);
    final strings = AppStrings.of(tester.element(table));
    final journey = strings.text('points.shop.journeyMilestone');
    final holiday = strings.text('points.shop.milestone');
    expect(
      find.descendant(of: table, matching: find.text(journey)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: table, matching: find.text('1,725')),
      findsOneWidget,
    );
    PointsEntry entry(String key) => PointsEntry(
      entryId: 1,
      kind: 'milestone',
      sourceKey: key,
      delta: 1725,
      balanceAfter: 1725,
      createdAt: DateTime.utc(2026, 11, 29),
    );
    expect(pointsEntryLabel(entry('milestone:journey'), strings), journey);
    expect(pointsEntryLabel(entry('milestone:scm-holiday'), strings), holiday);
  });

  test('controller refuses a direct redeem call without capability', () async {
    final port = FakePointsShopPort()..canRedeem = false;
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refresh();

    expect(
      await controller.redeem(verdict, 7000),
      isA<PointsRedeemUnreachable>().having(
        (result) => result.retryable,
        'retryable',
        isFalse,
      ),
    );
    expect(port.redeemCalls, isEmpty);
  });

  testWithShowcaseArt('Tab draws the cut-corner focus border outside the suite clip', (
    tester,
  ) async {
    await _mount(
      tester,
      const Size(1600, 1000),
      FakePointsShopPort(),
      suite: InteractionSuite.values.firstWhere(
        (s) => s != InteractionSuite.standard,
      ),
    );
    final button = find.byKey(const Key('points-redeem-visor.verdict-v2'));
    final border = find.ancestor(
      of: button,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.position == DecorationPosition.foreground &&
            widget.decoration is ShapeDecoration &&
            (widget.decoration as ShapeDecoration).shape is OutlinedBorder,
      ),
    );
    BorderSide side() =>
        ((tester.widget<DecoratedBox>(border).decoration as ShapeDecoration)
                    .shape
                as OutlinedBorder)
            .side;
    expect(side(), BorderSide.none);
    for (var step = 0; step < 20 && side() == BorderSide.none; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(side().width, 2);
    final clip = tester.widget<ClipPath>(
      find.descendant(of: border, matching: find.byType(ClipPath)).first,
    );
    final shape = (clip.clipper! as ShapeBorderClipper).shape as OutlinedBorder;
    final ring =
        (tester.widget<DecoratedBox>(border).decoration as ShapeDecoration)
                .shape
            as OutlinedBorder;
    expect(ring.copyWith(side: BorderSide.none), isA<OutlinedBorder>());
    final rect = Offset.zero & tester.getSize(border);
    expect(
      ring.getOuterPath(rect).computeMetrics().single.length,
      shape.getOuterPath(rect).computeMetrics().single.length,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWithShowcaseArt(
    'wide layout shows the featured item and opens records as a dialog',
    (tester) async {
      await _mount(tester, const Size(1600, 1000), FakePointsShopPort());
      expect(find.byKey(_hero), findsOneWidget);
      expect(find.byKey(const Key('points-shop-balance')), findsOneWidget);
      await tester.tap(find.byKey(const Key('points-all-records')));
      await tester.pumpAndSettle();
      final dialog = find.byKey(const Key('points-records-dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text('今日签')),
        findsWidgets,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final (window, button) in [
    (const Size(1600, 1000), 'points-all-records'),
    (const Size(700, 720), 'points-strip-records'),
  ]) {
    testWithShowcaseArt(
      'records keep the balance column clear of the scrollbar (${window.width})',
      (tester) async {
        await _mount(tester, window, FakePointsShopPort());
        await tester.tap(find.byKey(Key(button)));
        await tester.pumpAndSettle();
        final list = tester.getRect(find.byKey(const Key('points-records')));
        expect(list.left, greaterThanOrEqualTo(0));
        expect(list.right, lessThanOrEqualTo(window.width));
        final balances = find.descendant(
          of: find.byKey(const Key('points-records')),
          matching: find.textContaining('余额'),
        );
        expect(balances, findsWidgets);
        for (final element in balances.evaluate()) {
          final right = tester.getRect(find.byWidget(element.widget)).right;
          // Theme scrollbar is space.xs thick at the list's right edge.
          expect(right, lessThanOrEqualTo(list.right - 12));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWithShowcaseArt('narrow layout shows the summary strip above the shelves', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..summaryRead = const PointsReadOk(
        PointsSummary(
          balance: 5200,
          earnedTotal: 5800,
          spentTotal: 600,
          scmBackfillPending: true,
        ),
      );
    await _mount(tester, const Size(800, 720), port);
    expect(find.byKey(const Key('points-shop-strip')), findsOneWidget);
    expect(find.byKey(_hero), findsOneWidget);
    expect(find.byKey(const Key('points-shop-balance')), findsNothing);
    expect(find.text('还差 1,800 点'), findsOneWidget);
    expect(find.text('老成就的点数正在补发'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWithShowcaseArt('featured visor shows its category without a tier word', (
    tester,
  ) async {
    await _mount(tester, const Size(1280, 900), FakePointsShopPort());
    expect(
      find.descendant(of: find.byKey(_hero), matching: find.text('面罩外观')),
      findsOneWidget,
    );
    expect(find.textContaining('旗舰'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final still in [false, true]) {
    testWithShowcaseArt('focus reveals the filtered card and expires (still=$still)', (
      tester,
    ) async {
      final focus = await _mount(
        tester,
        const Size(800, 520),
        FakePointsShopPort(),
        still: still,
      );
      await tester.tap(find.byKey(const Key('points-tab-visor')));
      await tester.pumpAndSettle();
      expect(find.byKey(_showcaseCard), findsNothing);
      focus.value = showcase.id;
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 16));
      expect(focus.value, isNull);
      expect(find.byKey(_highlight), findsOneWidget);
      final viewport = tester.getRect(
        find.byKey(const Key('points-shop-shelves')),
      );
      expect(
        viewport.contains(tester.getCenter(find.byKey(_showcaseCard))),
        isTrue,
      );
      expect(find.byKey(const Key('points-redeem-confirm')), findsNothing);
      await tester.pump(Duration(milliseconds: still ? 1800 : 800));
      expect(find.byKey(_highlight), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(_highlight), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWithShowcaseArt('Tab reaches the redeem button and Enter opens confirmation', (
    tester,
  ) async {
    await _mount(tester, const Size(1600, 1000), FakePointsShopPort());
    final button = find.byKey(const Key('points-redeem-visor.verdict-v2'));
    var focused = false;
    for (var step = 0; step < 20 && !focused; step++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final target = button.evaluate().single;
      final focusContext = FocusManager.instance.primaryFocus?.context;
      focused = identical(focusContext, target);
      focusContext?.visitAncestorElements((ancestor) {
        if (ancestor != target) return true;
        focused = true;
        return false;
      });
    }
    expect(focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('points-redeem-confirm')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWithShowcaseArt(
    'page skips the controller when redeem capability retires in confirmation',
    (tester) async {
      final port = FakePointsShopPort();
      final controller = _RecordingController(port);
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        shopController: controller,
      );

      await tester.tap(find.byKey(const Key('points-redeem-visor.verdict-v2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('points-redeem-confirm')), findsOneWidget);
      port.canRedeem = false;
      await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
      await tester.pumpAndSettle();
      expect(controller.calls, 0);
      expect(port.redeemCalls, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWithPromoArt('Verdict confirmation and success stay in dialogs', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..redeemAnswers.add(const PointsRedeemed(price: 7000, balance: 1450));
    String? equipped;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      privateMedia: true,
      onWearNow: (_, item, _) => equipped = item.id,
    );
    final context = tester.element(find.byType(PointsShopPage));
    await tester.runAsync(
      () => precacheImage(
        PointsShopArt.resolve('visor.verdict-v2.hero')!,
        context,
      ),
    );
    await tester.tap(find.byKey(const Key('points-redeem-visor.verdict-v2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('points-redeem-confirm')), findsOneWidget);
    expect(find.text('兑换后余额'), findsOneWidget);
    expect(port.redeemCalls, isEmpty);
    await _confirmRedeem(tester);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.verdict);
    expect(_successFrame(tester).progress, lessThan(1));
    final disabled = tester.widget<StarBridgeActionButton>(
      find.ancestor(
        of: _successUse,
        matching: find.byType(StarBridgeActionButton),
      ),
    );
    expect(disabled.onActivate, isNull);
    // Holding the skip press must not also close the card.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_success, findsOneWidget);
    expect(equipped, isNull);
    expect(_successFrame(tester).progress, 1);
    expect(find.byKey(const Key('redeem-success-promo')), findsOneWidget);
    expect(find.text('立即装备'), findsOneWidget);
    expect(port.redeemCalls.single.$3, 7000);
    await tester.tap(_successUse);
    await tester.pumpAndSettle();
    expect(equipped, verdict.id);
    expect(_success, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final still in [false, true]) {
    testWidgets('Nightshade success equips with reduced motion=$still', (
      tester,
    ) async {
      final port = FakePointsShopPort()
        ..catalogRead = const PointsReadOk(
          PointsCatalog(quality: {}, milestones: {}, items: [nightshade]),
        )
        ..redeemAnswers.add(const PointsRedeemed(price: 0, balance: 8450));
      String? equipped;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        still: still,
        onWearNow: (_, item, _) => equipped = item.id,
      );
      await _redeemItem(tester, nightshade);
      expect(_success, findsOneWidget);
      final initial = _successFrame(tester);
      expect(initial.frame, PointsRedeemSuccessFrame.nightshade);
      if (still) {
        expect(initial.progress, 1);
      } else {
        expect(initial.progress, lessThan(1));
        await tester.pump(PointsRedeemSuccessCard.effectDuration);
      }
      expect(_successFrame(tester).progress, 1);
      expect(find.byKey(const Key('redeem-success-promo')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(_successUse);
      await tester.pumpAndSettle();
      expect(equipped, nightshade.id);
      expect(_success, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Nightfall Signal success plays its own frame and equips', (
    tester,
  ) async {
    const nightfall = PointsCatalogItem(
      id: 'visor.nightfall-signal',
      kind: PointsItemKind.visor,
      price: 0,
    );
    final port = FakePointsShopPort()
      ..catalogRead = const PointsReadOk(
        PointsCatalog(quality: {}, milestones: {}, items: [nightfall]),
      )
      ..redeemAnswers.add(const PointsRedeemed(price: 0, balance: 8450));
    String? equipped;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      onWearNow: (_, item, _) => equipped = item.id,
    );
    await _redeemItem(tester, nightfall);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.nightfall);
    expect(_successFrame(tester).progress, lessThan(1));
    await tester.pump(PointsRedeemSuccessCard.effectDuration);
    expect(_successFrame(tester).progress, 1);
    expect(tester.takeException(), isNull);
    await tester.tap(_successUse);
    await tester.pumpAndSettle();
    expect(equipped, nightfall.id);
    expect(_success, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final item in [
    showcase,
    const PointsCatalogItem(
      id: 'bubble.nightfall-signal',
      kind: PointsItemKind.chatBubble,
      price: 3500,
    ),
  ]) {
    final register = item == showcase ? testWithShowcaseArt : testWidgets;
    register('standard success for ${item.id} has no artwork or icons', (
      tester,
    ) async {
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          PointsCatalog(quality: const {}, milestones: const {}, items: [item]),
        )
        ..redeemAnswers.add(const PointsRedeemed(price: 1000, balance: 7450));
      String? used;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onUse: (_, selected, _) => used = selected.id,
      );
      await _redeemItem(tester, item);
      expect(_success, findsOneWidget);
      expect(_successFrame(tester).frame, PointsRedeemSuccessFrame.standard);
      expect(_successFrame(tester).progress, 1);
      for (final type in [StarBridgeIcon, Icon, PointsRedeemSuccessArt]) {
        expect(
          find.descendant(of: _success, matching: find.byType(type)),
          findsNothing,
        );
      }
      if (item.kind == PointsItemKind.chatBubble) {
        expect(_successUse, findsNothing);
        expect(find.text('立即装备'), findsNothing);
        await tester.tap(find.byKey(const Key('points-success-close')));
      } else {
        await tester.tap(_successUse);
      }
      await tester.pumpAndSettle();
      expect(_success, findsNothing);
      expect(used, item.kind == PointsItemKind.slot ? item.id : null);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWithShowcaseArt('Escape closes a settled success card without using it', (
    tester,
  ) async {
    const item = showcase;
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(quality: const {}, milestones: const {}, items: [item]),
      )
      ..redeemAnswers.add(const PointsRedeemed(price: 1000, balance: 7450));
    String? used;
    await _mount(
      tester,
      const Size(1600, 1000),
      port,
      onUse: (_, selected, _) => used = selected.id,
    );
    await _redeemItem(tester, item);
    expect(_success, findsOneWidget);
    expect(_successFrame(tester).progress, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_success, findsNothing);
    expect(used, isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Nightshade still opens confirmation at 0 points', (
    tester,
  ) async {
    final base = exampleCatalog();
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        PointsCatalog(
          quality: base.quality,
          milestones: base.milestones,
          items: [nightshade],
        ),
      );
    await _mount(tester, const Size(1280, 850), port);
    expect(find.text('限时免费'), findsOneWidget);
    expect(find.text('7,000'), findsOneWidget);
    await tester.tap(
      find.byKey(const Key('points-redeem-visor.nightshade-v2')),
    );
    await tester.pumpAndSettle();
    expect(find.text('限时免费，兑换后永久保留'), findsOneWidget);
    expect(port.redeemCalls, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final (price, regularPrice) in [(-1, 7000), (4900, -1)]) {
    testWidgets(
      'invalid prices hide offers and disable redemption ($price, $regularPrice)',
      (tester) async {
        final port = FakePointsShopPort()
          ..catalogRead = PointsReadOk(
            parsePointsCatalog({
              'items': [
                {
                  'id': verdict.id,
                  'kind': 'visor_appearance',
                  'price': price,
                  'regularPrice': regularPrice,
                  'pricePeriod': 'limited',
                },
              ],
            }),
          );
        await _mount(tester, const Size(1600, 1000), port);
        final redeem = find.byKey(Key('points-redeem-${verdict.id}'));
        expect(redeem, findsOneWidget);
        expect(find.text('-1'), findsNothing);
        expect(find.text('4,900'), findsNothing);
        expect(find.text('7,000'), findsNothing);
        expect(find.byKey(const Key('points-offer-strike')), findsNothing);
        expect(find.byKey(const Key('points-tab-discount')), findsNothing);
        await tester.tap(redeem, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('points-redeem-confirm')), findsNothing);
        expect(port.redeemCalls, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWithShowcaseArt('slot backfill retains the owned and maximum slot counts', (
    tester,
  ) async {
    final port = FakePointsShopPort()
      ..summaryRead = const PointsReadOk(
        PointsSummary(
          balance: 8450,
          earnedTotal: 9050,
          spentTotal: 600,
          backfillPending: true,
        ),
      )
      ..redeemAnswers.add(
        const PointsRedeemRejected(PointsRedeemCode.backfillPending),
      );
    await _mount(tester, const Size(1600, 1000), port);
    await tester.tap(find.byKey(Key('points-redeem-${showcase.id}')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('points-redeem-confirm-action')));
    await tester.pumpAndSettle();
    final slotCard = find.byKey(_showcaseCard);
    expect(
      find.descendant(of: slotCard, matching: find.text('老玩家的格子还在补发，稍后再试')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: slotCard, matching: find.text('已有 1 / 最多 5')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'default items are owned but never listed or counted in the shop',
    (tester) async {
      final port = FakePointsShopPort()
        ..catalogRead = const PointsReadOk(
          PointsCatalog(quality: {}, milestones: {}, items: [verdict, g1]),
        );
      late PointsShopController controller;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onController: (value) => controller = value,
      );
      String tabText(String key) => tester
          .widget<RichText>(
            find.descendant(
              of: find.byKey(ValueKey(key)),
              matching: find.byType(RichText),
            ),
          )
          .text
          .toPlainText();

      expect(find.byKey(Key('points-card-${g1.id}')), findsNothing);
      expect(controller.shelves[PointsItemKind.visor], [verdict]);
      expect(tabText('points-tab-all'), endsWith('  1'));
      // D489: an empty shelf's tab says 即将上架 instead of 0.
      expect(tabText('points-tab-celebration'), endsWith('  即将上架'));
      expect(controller.shelves[PointsItemKind.celebration], isEmpty);
      expect(controller.owns(g1), isTrue);
      await tester.tap(find.byKey(const ValueKey('points-tab-celebration')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('points-card-${g1.id}')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  restrictedTestWidgets(
    'discount and bubble tabs switch, and returning offers keep All selected',
    (tester) async {
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          parsePointsCatalog({
            'bundleDiscount': 1000,
            'items': [
              {
                'id': verdict.id,
                'kind': 'visor_appearance',
                'price': 4000,
                'regularPrice': 5000,
                'pricePeriod': 'bundle',
              },
              {
                'id': nightshade.id,
                'kind': 'visor_appearance',
                'price': 2100,
                'regularPrice': 3000,
                'pricePeriod': 'limited',
              },
              // A paid, non-discounted item that must stay on "All". Default
              // items are not listed at all, so this one is not default.
              {'id': g1.id, 'kind': 'celebration_appearance', 'price': 1200},
              {
                'id': 'bubble.nightfall-signal',
                'kind': 'chat_bubble',
                'price': 3500,
              },
            ],
          }),
        );
      late PointsShopController controller;
      await _mount(
        tester,
        const Size(1600, 1000),
        port,
        onController: (value) => controller = value,
      );
      final discountTab = find.byKey(const Key('points-tab-discount'));
      final allTab = find.byKey(const Key('points-tab-all'));
      final bubbleTab = find.byKey(const Key('points-tab-chatBubble'));
      final bubble = find.byKey(
        const Key('points-card-bubble.nightfall-signal'),
      );
      final celebration = find.byKey(Key('points-card-${g1.id}'));
      expect(discountTab, findsOneWidget);
      expect(find.text('套装 −1000'), findsOneWidget);
      expect(find.text('−30%'), findsOneWidget);
      expect(celebration, findsOneWidget);
      await tester.tap(discountTab);
      await tester.pumpAndSettle();
      expect(celebration, findsNothing);

      final discountedCard = find.byKey(Key('points-card-${nightshade.id}'));
      expect(bubble, findsNothing);
      await tester.tap(bubbleTab);
      await tester.pumpAndSettle();
      expect(bubble, findsOneWidget);
      expect(discountedCard, findsNothing);
      expect(celebration, findsNothing);
      await tester.tap(discountTab);
      await tester.pumpAndSettle();
      expect(bubble, findsNothing);
      expect(discountedCard, findsOneWidget);

      final oldPrice = find.descendant(
        of: discountedCard,
        matching: find.text('3,000'),
      );
      final price = find.descendant(
        of: discountedCard,
        matching: find.text('2,100'),
      );
      final redeem = find.byKey(Key('points-redeem-${nightshade.id}'));
      expect(
        tester.getCenter(oldPrice).dx,
        lessThan(tester.getCenter(price).dx),
      );
      expect(tester.getCenter(price).dx, lessThan(tester.getCenter(redeem).dx));
      expect(tester.getCenter(price).dy, tester.getCenter(redeem).dy);
      final strike = find.descendant(
        of: discountedCard,
        matching: find.byKey(const Key('points-offer-strike')),
      );
      expect(tester.getSize(strike).height, 2.5);
      await tester.tap(redeem);
      await tester.pumpAndSettle();
      expect(find.text('折扣价 2,100 点（原价 3,000 点）'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      port.ownedRead = const PointsReadOk([
        PointsOwnedItem(itemId: 'visor.verdict-v2', source: 'redeem'),
        PointsOwnedItem(itemId: 'visor.nightshade-v2', source: 'redeem'),
      ]);
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(discountTab, findsNothing);
      expect(allTab, findsOneWidget);
      expect(celebration, findsOneWidget);
      expect(find.text('套装 −1000'), findsNothing);
      expect(find.text('−30%'), findsNothing);
      expect(bubble, findsOneWidget);

      port.catalogRead = const PointsReadOk(
        PointsCatalog(
          quality: {},
          milestones: {},
          items: [
            PointsCatalogItem(
              id: 'celebration.g1',
              kind: PointsItemKind.celebration,
              price: 1200,
            ),
            PointsCatalogItem(
              id: 'bubble.nightfall-signal',
              kind: PointsItemKind.chatBubble,
              price: 3500,
              regularPrice: 5000,
              pricePeriod: 'limited',
            ),
          ],
        ),
      );
      await controller.refresh();
      await tester.pumpAndSettle();
      expect(discountTab, findsOneWidget);
      expect(bubble, findsOneWidget);
      expect(celebration, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    kind: 'media',
    path: 'assets/profile-wallpapers/formation-flight.jpg',
  );

  testWidgets('featured countdown expires while the discount stays visible', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 1);
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog({
          'items': [
            {
              'id': verdict.id,
              'kind': 'visor_appearance',
              'price': 4900,
              'regularPrice': 7000,
              'pricePeriod': 'testPeriod',
              'discountLabelKey': 'discount.limited',
              'discountEndsAt': '2026-12-01T08:02:00+08:00',
            },
          ],
        }),
      );
    await _mount(tester, const Size(1600, 1000), port, now: () => now);
    expect(find.text('限时折扣 · 还剩 2 分钟'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('限时折扣 · 还剩 1 分钟'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining('还剩'), findsNothing);
    expect(find.text('−30%'), findsOneWidget);
    expect(find.text('4,900'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  const manifestTest = 'Nightshade art names stay private and out of the manifest';
  const manifestPath = 'assets/overlay-appearances/manifest.json';
  test(manifestTest, () {
    const keyVisual = 'assets/overlay-appearances/NightShadow-key-visual.png';
    expect(
      (PointsShopArt.resolve('visor.nightshade-v2.hero')! as AssetImage)
          .assetName,
      keyVisual,
    );
    // D341: the card uses the private D311 render, Visor.png when missing.
    expect(
      (PointsShopArt.resolve('visor.nightshade-v2')! as AssetImage).assetName,
      'assets/overlay-appearances/NightShadow-card.png',
    );
    expect(
      (PointsShopArt.fallback['visor.nightshade-v2']! as AssetImage).assetName,
      'assets/overlay-appearances/Visor.png',
    );
    // D340: private media stays out of the public appearance manifest.
    final manifest = File(manifestPath).readAsStringSync();
    expect(jsonDecode(manifest), isA<Map<String, dynamic>>());
    expect(manifest, isNot(contains('NightShadow')));
  }, skip: restrictedFileSkip(manifestTest, 'manifest', manifestPath));

  for (final present in [false, true]) {
    final register = present ? testWithPromoArt : testWidgets;
    register(
      present
          ? 'Nightshade hero shows the private key visual when installed'
          : 'Nightshade hero and card fall back without private media',
      (tester) async {
        final base = exampleCatalog();
        final port = FakePointsShopPort()
          ..catalogRead = PointsReadOk(
            PointsCatalog(
              quality: base.quality,
              milestones: base.milestones,
              items: [nightshade],
            ),
          );
        await _mount(
          tester,
          const Size(1600, 1000),
          port,
          privateMedia: present,
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pumpAndSettle();
        final hero = find.byKey(const Key('points-hero-visor.nightshade-v2'));
        expect(hero, findsOneWidget);
        final shown = tester
            .widgetList<Image>(
              find.descendant(of: hero, matching: find.byType(Image)),
            )
            .map((image) => image.image)
            .whereType<AssetImage>()
            .map((image) => image.assetName);
        if (present) {
          // The key visual decodes, so neither fallback is built.
          expect(
            find.descendant(of: hero, matching: find.byType(PointsItemArt)),
            findsNothing,
          );
          expect(
            shown,
            contains('assets/overlay-appearances/NightShadow-key-visual.png'),
          );
          expect(
            shown,
            isNot(contains('assets/overlay-appearances/Visor.png')),
          );
        } else {
          // Hero falls back to the card art, which falls back to Visor.png.
          expect(
            find.descendant(of: hero, matching: find.byType(PointsItemArt)),
            findsOneWidget,
          );
          expect(shown, contains('assets/overlay-appearances/Visor.png'));
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
