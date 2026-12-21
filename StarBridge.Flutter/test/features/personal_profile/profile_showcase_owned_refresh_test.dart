import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';

import '../points_shop/points_shop_fake_port.dart';

class _OwnedOnlyPort extends FakePointsShopPort {
  int reads = 0;
  Future<PointsRead<List<PointsOwnedItem>>>? pending;

  @override
  Future<PointsRead<PointsSummary>> summary() async => fail('summary read');

  @override
  Future<PointsRead<PointsCatalog>> catalog() async => fail('catalog read');

  @override
  Future<PointsRead<PointsEntriesPage>> entries({
    int? before,
    int limit = 50,
  }) async => fail('entries read');

  @override
  Future<PointsRead<List<PointsOwnedItem>>> owned() {
    reads++;
    return pending ?? super.owned();
  }
}

void main() {
  test(
    'editor distinguishes the old catalog from an unpurchased free slot',
    () async {
      final port = FakePointsShopPort()..ownedRead = const PointsReadOk([]);
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      await controller.refreshOwned(includeSlotCatalog: true);
      expect(controller.slotTotal(achievementShowcaseSlotItemId), isNull);
      controller.invalidateAccount();
      port.catalogRead = const PointsReadOk(
        PointsCatalog(
          quality: {},
          milestones: {},
          items: [
            PointsCatalogItem(
              id: achievementShowcaseSlotItemId,
              kind: PointsItemKind.slot,
              free: 1,
              max: 5,
            ),
          ],
        ),
      );
      await controller.refreshOwned(includeSlotCatalog: true);
      expect(controller.slotTotal(achievementShowcaseSlotItemId), 1);
      port.ownedRead = const PointsReadOk([
        PointsOwnedItem(
          itemId: achievementShowcaseSlotItemId,
          source: 'redeem',
          quantity: 4,
        ),
      ]);
      await controller.refreshOwned();
      expect(controller.slotTotal(achievementShowcaseSlotItemId), 5);
    },
  );
  test(
    'refreshOwned reads only the ledger and ignores a previous account',
    () async {
      final port = _OwnedOnlyPort();
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      var notifications = 0;
      controller.addListener(() => notifications++);

      expect(controller.slotTotal(favoriteShowcaseSlotItemId), isNull);
      await controller.refreshOwned();
      expect(port.reads, 1);
      expect(controller.slotTotal(favoriteShowcaseSlotItemId), 1);
      expect(notifications, 1);

      final oldRead = Completer<PointsRead<List<PointsOwnedItem>>>();
      port.pending = oldRead.future;
      final refreshing = controller.refreshOwned();
      controller.invalidateAccount();
      expect(controller.slotTotal(favoriteShowcaseSlotItemId), isNull);
      oldRead.complete(port.ownedRead);
      await refreshing;
      expect(port.reads, 2);
      expect(controller.owned, isEmpty);
      expect(controller.slotTotal(favoriteShowcaseSlotItemId), isNull);
      expect(notifications, 2);
    },
  );

  test(
    'an unavailable ledger stops exposing a total without replacing owned',
    () async {
      final port = _OwnedOnlyPort();
      final controller = PointsShopController(port);
      addTearDown(controller.dispose);
      await controller.refreshOwned();
      final previous = controller.owned;
      port.ownedRead = const PointsNotLive();
      await controller.refreshOwned();
      expect(controller.owned, same(previous));
      expect(controller.slotTotal(favoriteShowcaseSlotItemId), isNull);
    },
  );

  test('a read ledger without a showcase row counts as zero', () async {
    final port = _OwnedOnlyPort()..ownedRead = const PointsReadOk([]);
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    await controller.refreshOwned();
    expect(controller.slotTotal(favoriteShowcaseSlotItemId), 0);
    // Offline afterwards keeps the last known total.
    port.ownedRead = const PointsUnreachable();
    await controller.refreshOwned();
    expect(controller.slotTotal(favoriteShowcaseSlotItemId), 0);
  });

  test('a newer owned read wins over an older response', () async {
    final port = _OwnedOnlyPort();
    final controller = PointsShopController(port);
    addTearDown(controller.dispose);
    final oldRead = Completer<PointsRead<List<PointsOwnedItem>>>();
    port.pending = oldRead.future;
    final refreshing = controller.refreshOwned();
    port.pending = null;
    await controller.refreshOwned();
    oldRead.complete(
      const PointsReadOk([
        PointsOwnedItem(
          itemId: favoriteShowcaseSlotItemId,
          source: 'redeem',
          total: 5,
        ),
      ]),
    );
    await refreshing;
    expect(controller.slotTotal(favoriteShowcaseSlotItemId), 1);
  });
}
