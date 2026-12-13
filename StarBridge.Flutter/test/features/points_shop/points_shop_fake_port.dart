import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

const verdict = PointsCatalogItem(
  id: 'visor.verdict-v2',
  kind: PointsItemKind.visor,
  price: 7000,
);
const nightshade = PointsCatalogItem(
  id: 'visor.nightshade-v2',
  kind: PointsItemKind.visor,
  price: 0,
  regularPrice: 7000,
  pricePeriod: 'testPeriod',
);
const g1 = PointsCatalogItem(
  id: 'celebration.g1',
  kind: PointsItemKind.celebration,
  price: 0,
  isDefault: true,
);
const showcase = PointsCatalogItem(
  id: 'slot.favorite-showcase',
  kind: PointsItemKind.slot,
  free: 0,
  max: 5,
  priceSteps: [
    PointsPriceStep(1, 1, 600),
    PointsPriceStep(2, 2, 1000),
    PointsPriceStep(3, 3, 1500),
    PointsPriceStep(4, 4, 2000),
    PointsPriceStep(5, 5, 2500),
  ],
);

/// Catalog as HK 117b76c serves it (quality, milestones, items; no draw rule).
PointsCatalog exampleCatalog({PointsDrawRule? draw}) => PointsCatalog(
  quality: const {'steel': 250, 'cyan': 600, 'gold': 1500},
  milestones: const {'scm-holiday': 600},
  items: const [
    g1,
    verdict,
    showcase,
    PointsCatalogItem(
      id: 'small.unknown-to-client',
      kind: PointsItemKind.small,
    ),
  ],
  draw: draw,
);

final exampleEntries = [
  PointsEntry(
    entryId: 9,
    kind: 'draw',
    sourceKey: 'draw:2026-11-24',
    delta: 72,
    balanceAfter: 8450,
    createdAt: DateTime.utc(2026, 11, 24, 1, 2),
  ),
  PointsEntry(
    entryId: 8,
    kind: 'achievement',
    sourceKey: 'own:first-entry',
    delta: 250,
    balanceAfter: 8378,
    createdAt: DateTime.utc(2026, 11, 23, 12, 40),
  ),
  PointsEntry(
    entryId: 7,
    kind: 'redeem',
    sourceKey: 'redeem:3',
    itemId: 'slot.favorite-showcase',
    delta: -600,
    balanceAfter: 8128,
    createdAt: DateTime.utc(2026, 11, 23, 12, 10),
  ),
  PointsEntry(
    entryId: 6,
    kind: 'draw7',
    sourceKey: 'draw7:1',
    delta: 200,
    balanceAfter: 8728,
    createdAt: DateTime.utc(2026, 11, 22, 9, 0),
  ),
  PointsEntry(
    entryId: 5,
    kind: 'milestone',
    sourceKey: 'milestone:scm-holiday',
    delta: 600,
    balanceAfter: 8528,
    createdAt: DateTime.utc(2026, 11, 21, 20, 30),
  ),
  PointsEntry(
    entryId: 4,
    kind: 'backfill',
    sourceKey: 'own:hangar-home:L3',
    delta: 250,
    balanceAfter: 7928,
    createdAt: DateTime.utc(2026, 11, 21, 20, 0),
  ),
];

/// Scripted port: every read and redemption answer can be changed per test.
class FakePointsShopPort implements PointsShopPort {
  @override
  bool canRedeem = true;

  PointsRead<PointsSummary> summaryRead = const PointsReadOk(
    PointsSummary(balance: 8450, earnedTotal: 9050, spentTotal: 600),
  );
  PointsRead<PointsCatalog> catalogRead = PointsReadOk(exampleCatalog());
  PointsRead<List<PointsOwnedItem>> ownedRead = const PointsReadOk([
    PointsOwnedItem(
      itemId: 'slot.favorite-showcase',
      source: 'redeem',
      quantity: 1,
      total: 1,
    ),
  ]);
  PointsRead<PointsEntriesPage> entriesRead = PointsReadOk(
    PointsEntriesPage(exampleEntries, null),
  );
  final redeemAnswers = <PointsRedeemOutcome>[];
  final redeemCalls = <(String, String, int)>[];

  @override
  Future<PointsRead<PointsSummary>> summary() async => summaryRead;
  @override
  Future<PointsRead<PointsCatalog>> catalog() async => catalogRead;
  @override
  Future<PointsRead<List<PointsOwnedItem>>> owned() async => ownedRead;
  @override
  Future<PointsRead<PointsEntriesPage>> entries({
    int? before,
    int limit = 50,
  }) async => entriesRead;

  @override
  Future<PointsRedeemOutcome> redeem({
    required String requestId,
    required String itemId,
    required int expectedPrice,
  }) async {
    redeemCalls.add((requestId, itemId, expectedPrice));
    final answer = redeemAnswers.isEmpty
        ? const PointsRedeemUnreachable()
        : redeemAnswers.removeAt(0);
    // Like the server: a settled redemption shows up in later reads.
    if (answer case PointsRedeemed(:final price, :final balance)) {
      final before = summaryRead;
      if (before case PointsReadOk(:final value)) {
        summaryRead = PointsReadOk(
          PointsSummary(
            balance: balance,
            earnedTotal: value.earnedTotal,
            spentTotal: value.spentTotal + price,
          ),
        );
      }
      if (ownedRead case PointsReadOk(:final value)) {
        ownedRead = PointsReadOk([
          ...value,
          PointsOwnedItem(itemId: itemId, source: 'redeem'),
        ]);
      }
    }
    return answer;
  }
}
