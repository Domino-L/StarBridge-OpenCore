import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_rail.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show loadFonts;

import 'points_shop_fake_port.dart';

Future<(PointsShopController, FakePointsShopPort)> _ready() async {
  final port = FakePointsShopPort();
  final controller = PointsShopController(port);
  addTearDown(controller.dispose);
  await controller.refresh();
  return (controller, port);
}

/// Catalog body as 117b76c serves it, plus the proposed `drawRules` block.
Map<String, Object?> _catalogJson({
  bool withDraw = true,
  bool withRed = false,
}) => {
  'schemaVersion': 1,
  'quality': {
    'steel': 250,
    'cyan': 600,
    'gold': 1500,
    if (withRed) 'red': 3000,
  },
  'milestones': {'scm-holiday': 600},
  'items': [
    {
      'id': 'celebration.g1',
      'kind': 'celebration_appearance',
      'price': 0,
      'default': true,
    },
    {'id': 'visor.verdict-v2', 'kind': 'visor_appearance', 'price': 7000},
    {
      'id': 'slot.favorite-showcase',
      'kind': 'showcase_slot',
      'free': 0,
      'max': 5,
      'priceSteps': [
        for (final (n, price) in [
          (1, 600),
          (2, 1000),
          (3, 1500),
          (4, 2000),
          (5, 2500),
        ])
          {'from': n, 'to': n, 'price': price},
      ],
    },
    {'id': 'future.thing', 'kind': 'hologram'},
  ],
  if (withDraw)
    'drawRules': {
      'rule': 2,
      'base': {
        'iron': 20,
        'copper': 30,
        'silver': 45,
        'platinum': 60,
        'gold': 80,
        'quantum': 200,
      },
      'multipliers': {
        'great-blessing': [1.8, 2.2],
        'neutral': [1.0, 1.0],
        'super-lucky': [5.0, 5.0],
        'super-unlucky': [3.0, 3.0],
      },
      'highlight': [
        'great-blessing',
        'great-curse',
        'super-lucky',
        'super-unlucky',
      ],
      'draw7Bonus': 200,
    },
};

Widget _earn(PointsShopController controller) => scopedApp(
  Scaffold(body: PointsEarnTable(catalog: controller.catalog)),
  InteractionSuite.standard,
);

void main() {
  setUpAll(loadFonts);

  test(
    'only 404 hides the shop; offline after data keeps it, dimmed',
    () async {
      final (controller, port) = await _ready();
      expect(controller.phase, PointsShopPhase.ready);
      port.summaryRead = const PointsUnreachable();
      await controller.refresh();
      expect(controller.phase, PointsShopPhase.ready);
      expect(controller.stale, isTrue);
      expect(controller.summary!.balance, 8450);

      final fresh = PointsShopController(
        FakePointsShopPort()..summaryRead = const PointsUnreachable(),
      );
      addTearDown(fresh.dispose);
      await fresh.refresh();
      expect(fresh.phase, PointsShopPhase.unreachable);

      final absent = PointsShopController(
        FakePointsShopPort()..summaryRead = const PointsNotLive(),
      );
      addTearDown(absent.dispose);
      await absent.refresh();
      expect(absent.phase, PointsShopPhase.notLive);
    },
  );

  test(
    'shelves keep the fixed order and hide ids the client cannot name',
    () async {
      final (controller, _) = await _ready();
      final shelves = controller.shelves;
      expect(shelves.keys, pointsShelfOrder);
      expect(shelves[PointsItemKind.visor]!.single.id, 'visor.verdict-v2');
      expect(
        shelves[PointsItemKind.small],
        isEmpty,
        reason: 'unknown id hidden',
      );
    },
  );

  test(
    'card states: redeemable, short, default, slot next price, cap',
    () async {
      final (controller, port) = await _ready();
      expect(controller.stateFor(verdict).status, PointsCardStatus.redeemable);
      expect(controller.stateFor(g1).status, PointsCardStatus.ownedByDefault);
      final slot = controller.stateFor(showcase);
      expect(slot.status, PointsCardStatus.redeemable);
      expect((slot.price, slot.total), (1000, 1));

      port.summaryRead = const PointsReadOk(
        PointsSummary(balance: 5200, earnedTotal: 5800, spentTotal: 600),
      );
      await controller.refresh();
      final short = controller.stateFor(verdict);
      expect((short.status, short.missing), (PointsCardStatus.short, 1800));

      port.ownedRead = const PointsReadOk([
        PointsOwnedItem(
          itemId: 'slot.favorite-showcase',
          source: 'redeem',
          quantity: 5,
          total: 5,
        ),
      ]);
      await controller.refresh();
      expect(controller.stateFor(showcase).status, PointsCardStatus.atLimit);
    },
  );

  test(
    'legacy SCM verdict grant counts as owned (server cannot see it)',
    () async {
      final (controller, port) = await _ready();
      port.ownedRead = const PointsReadOk([
        PointsOwnedItem.legacy('overlay.skin.verdict'),
      ]);
      await controller.refresh();
      expect(controller.stateFor(verdict).status, PointsCardStatus.owned);
    },
  );

  test(
    'a dropped redemption retries once and keeps the same request id',
    () async {
      final (controller, port) = await _ready();
      final first = await controller.redeem(verdict, 7000);
      expect(first, isA<PointsRedeemUnreachable>());
      expect(port.redeemCalls, hasLength(2));
      expect(port.redeemCalls[0].$1, port.redeemCalls[1].$1);

      port.redeemAnswers.add(const PointsRedeemed(price: 7000, balance: 1450));
      final second = await controller.redeem(verdict, 7000);
      expect(second, isA<PointsRedeemed>());
      expect(
        port.redeemCalls[2].$1,
        port.redeemCalls[0].$1,
        reason: 'the next press continues the same attempt',
      );
      expect(port.redeemCalls[2].$3, 7000, reason: 'expectedPrice sent');

      port.redeemAnswers.add(
        const PointsRedeemRejected(PointsRedeemCode.alreadyOwned),
      );
      await controller.redeem(verdict, 7000);
      expect(
        port.redeemCalls[3].$1,
        isNot(port.redeemCalls[0].$1),
        reason: 'a settled attempt never reuses its id',
      );
    },
  );

  for (final ownStates in [
    ['pending', 'unknown', 'done'],
    ['done'],
  ]) {
    test(
      'backfill_pending clears only after own backfill is done: $ownStates',
      () async {
        final (controller, port) = await _ready();
        PointsReadOk<PointsSummary> summary(String own) => PointsReadOk(
          parsePointsSummary({
            'balance': 8450,
            'earnedTotal': 9050,
            'spentTotal': 600,
            'backfill': {'own': own, 'scm': 'done'},
          }),
        );
        port.summaryRead = summary(ownStates.first);
        port.redeemAnswers.add(
          const PointsRedeemRejected(PointsRedeemCode.backfillPending),
        );
        final retryLaterStates = <PointsCardStatus>[];
        controller.addListener(() {
          retryLaterStates.add(controller.stateFor(showcase).status);
        });
        await controller.redeem(showcase, 1000);
        await Future<void>.delayed(Duration.zero);
        expect(
          controller.stateFor(showcase).status,
          ownStates.first == 'done'
              ? PointsCardStatus.redeemable
              : PointsCardStatus.retryLater,
          reason: 'state after the automatic readback',
        );
        expect(
          controller.summary!.showBackfillNotice,
          ownStates.first == 'pending',
        );
        for (final own in ownStates.skip(1)) {
          port.summaryRead = summary(own);
          await controller.refresh();
          expect(
            controller.stateFor(showcase).status,
            own == 'done'
                ? PointsCardStatus.redeemable
                : PointsCardStatus.retryLater,
          );
          expect(controller.summary!.showBackfillNotice, isFalse);
        }
        expect(retryLaterStates, contains(PointsCardStatus.retryLater));
      },
    );
  }

  test('SCM backfill is shown without blocking redemption', () async {
    final (controller, port) = await _ready();
    port.summaryRead = PointsReadOk(
      parsePointsSummary({
        'balance': 8450,
        'earnedTotal': 9050,
        'spentTotal': 600,
        'backfill': {'own': 'done', 'scm': 'pending'},
      }),
    );
    await controller.refresh();
    expect(controller.summary!.showBackfillNotice, isTrue);
    expect(controller.stateFor(showcase).status, PointsCardStatus.redeemable);
  });

  test('ledger lines read in words', () {
    final text = AppStrings.resolve(const Locale('zh', 'CN'));
    expect(pointsEntryLabel(exampleEntries[0], text), '今日签');
    expect(pointsEntryLabel(exampleEntries[1], text), '成就 · 初入星海');
    expect(pointsEntryLabel(exampleEntries[2], text), '兑换 · 最爱舰船展柜');
    expect(pointsEntryLabel(exampleEntries[3], text), '累计抽满 7 次');
    // D317: backfilled lines read like normal ones.
    expect(pointsEntryLabel(exampleEntries[5], text), startsWith('成就 · '));
    expect(pointsEntryLabel(exampleEntries[5], text), isNot(contains('补发')));
    final scmBackfill = PointsEntry(
      entryId: 1,
      kind: 'backfill',
      sourceKey: 'scm:legacy',
      delta: 250,
      balanceAfter: 250,
      createdAt: DateTime.utc(2026, 10, 13),
    );
    expect(pointsEntryLabel(scmBackfill, text), 'SCM 成就');
    expect(formatPointsDelta(-600), '−600');
    expect(formatPoints(12340), '12,340');
  });

  test('Nightshade is catalog gated and keeps ownership after the test price changes', () async {
    final (controller, port) = await _ready();
    expect(
      controller.shelves[PointsItemKind.visor],
      isNot(contains(nightshade)),
    );
    port.catalogRead = PointsReadOk(
      parsePointsCatalog({
        'items': [
          {
            'id': nightshade.id,
            'kind': 'visor_appearance',
            'price': 0,
            'regularPrice': 7000,
            'pricePeriod': 'testPeriod',
          },
        ],
      }),
    );
    await controller.refresh();
    final offer = controller.shelves[PointsItemKind.visor]!.single;
    expect(offer.isDiscounted, isTrue);
    expect(offer.regularPrice, 7000);
    expect(controller.stateFor(offer).price, 0);
    port.ownedRead = const PointsReadOk([
      PointsOwnedItem.legacy('overlay.skin.night-shadow'),
    ]);
    await controller.refresh();
    expect(controller.stateFor(offer).status, PointsCardStatus.owned);
    port.ownedRead = const PointsReadOk([]);
    await controller.refresh();
    port.redeemAnswers.add(
      parsePointsRedeemed({'itemId': offer.id, 'price': 0, 'balance': 8450}),
    );
    final redeemed = await controller.redeem(offer, 0) as PointsRedeemed;
    expect(redeemed.redemptionId, isNull);
    expect(port.redeemCalls.single.$3, 0);
    port.catalogRead = PointsReadOk(
      parsePointsCatalog({
        'items': [
          {'id': nightshade.id, 'kind': 'visor_appearance', 'price': 7000},
        ],
      }),
    );
    await controller.refresh();
    final paid = controller.shelves[PointsItemKind.visor]!.single;
    expect(paid.isDiscounted, isFalse);
    expect(controller.stateFor(paid).status, PointsCardStatus.owned);
    expect(
      controller.entries.any((entry) => entry.itemId == offer.id),
      isFalse,
    );
    expect(controller.summary?.balance, 8450);
  });

  test('request ids are RFC 4122 v4', () {
    expect(
      newPointsRequestId(),
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
  });

  test('catalog wire: drawRules parsed when present, absent otherwise', () {
    final catalog = parsePointsCatalog(_catalogJson());
    expect(catalog.items.map((item) => item.id), [
      'celebration.g1',
      'visor.verdict-v2',
      'slot.favorite-showcase',
    ], reason: 'unknown kind skipped');
    expect(catalog.items[2].priceAfter(1), 1000);
    final draw = catalog.draw!;
    expect(draw.rule, 2);
    expect(draw.base['quantum'], 200);
    expect(draw.multipliers['super-lucky'], (5.0, 5.0));
    expect(draw.multipliers['great-blessing'], (1.8, 2.2));
    expect(draw.highlight, contains('super-unlucky'));
    expect(draw.draw7Bonus, 200);
    expect(parsePointsCatalog(_catalogJson(withDraw: false)).draw, isNull);
    // Fallbacks from the HK handoff (66a6fcf): unknown quality → smallest
    // base, unknown fortune → ×1.0 and never gold.
    expect(draw.baseFor('quantum'), 200);
    expect(draw.baseFor('obsidian'), 20);
    expect(draw.rangeFor('mystery'), (1.0, 1.0));
    expect(draw.highlights('super-lucky'), isTrue);
    expect(
      draw.highlights('great-curse'),
      isFalse,
      reason: 'listed in highlight but absent from this multipliers map',
    );
    expect(draw.highlights('mystery'), isFalse);
  });

  testWidgets('how to earn writes the draw numbers when the catalog has them', (
    t,
  ) async {
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(parsePointsCatalog(_catalogJson()));
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refresh();
    await t.pumpWidget(_earn(controller));
    await t.pumpAndSettle();
    expect(find.text('铁 20 · 铜 30 · 银 45 · 铂 60 · 金 80 · 量子 200'), findsOne);
    expect(find.text('大吉 ×1.8–2.2 · 超级好运 ×5 · 超级厄运 ×3'), findsOne);
    expect(find.text('另加 200'), findsOne);
    expect(find.text('每天一次，签越好点数越多'), findsNothing);
  });

  testWidgets('how to earn falls back to words without draw rules', (t) async {
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog(_catalogJson(withDraw: false)),
      );
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refresh();
    await t.pumpWidget(_earn(controller));
    await t.pumpAndSettle();
    expect(find.text('每天一次，签越好点数越多'), findsOne);
    // Before the red tier ships on the server (D1302) only the three tiers show.
    expect(find.text('铁 250 · 银 600 · 金 1,500'), findsOne);
    expect(find.textContaining('量子'), findsNothing);
  });

  testWidgets('how to earn lists the red tier once the catalog has it', (
    t,
  ) async {
    final port = FakePointsShopPort()
      ..catalogRead = PointsReadOk(
        parsePointsCatalog(_catalogJson(withDraw: false, withRed: true)),
      );
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refresh();
    await t.pumpWidget(_earn(controller));
    await t.pumpAndSettle();
    expect(find.text('铁 250 · 银 600 · 金 1,500 · 量子 3,000'), findsOne);
  });

  test('redeem rows name the item when the ledger carries itemId', () {
    final text = AppStrings.resolve(const Locale('zh', 'CN'));
    final page = parsePointsEntries({
      'schemaVersion': 1,
      'entries': [
        {
          'entryId': 15,
          'kind': 'redeem',
          'sourceKey': 'redeem:15',
          'delta': -7000,
          'balanceAfter': 1450,
          'createdAtUtc': '2026-11-24T10:00:00.000Z',
          'itemId': 'visor.verdict-v2',
        },
        {
          'entryId': 14,
          'kind': 'redeem',
          'sourceKey': 'redeem:14',
          'delta': -500,
          'balanceAfter': 8450,
          'createdAtUtc': '2026-11-24T09:00:00.000Z',
          'itemId': 'small.not-in-client-yet',
        },
        {
          'entryId': 13,
          'kind': 'draw',
          'sourceKey': 'draw:2026-11-24',
          'delta': 72,
          'balanceAfter': 8950,
          'createdAtUtc': '2026-11-24T01:00:00.000Z',
        },
        {'entryId': 'broken'},
      ],
      'nextBefore': 13,
    });
    expect(page.entries, hasLength(3), reason: 'malformed row skipped');
    expect(page.nextBefore, 13);
    expect(page.entries[0].itemId, 'visor.verdict-v2');
    expect(page.entries[2].itemId, isNull, reason: 'no key on non-redeem rows');
    expect(pointsEntryLabel(page.entries[0], text), '兑换 · 裁决');
    expect(pointsEntryLabel(page.entries[1], text), '兑换', reason: 'unknown id');
    expect(pointsEntryLabel(page.entries[2], text), '今日签');
  });
}
