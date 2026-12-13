import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_reads.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'marketplace_slice4_test.dart' show ListingsFixture;
import 'marketplace_trades_round_test.dart' show settle;

class _Port extends ListingsFixture implements MarketplaceListingSections, MarketplaceListingLookup {
  @override
  int get generation => 0;
  final gate = Completer<MarketRow>();
  bool blocked = true;
  bool drain = false;
  @override
  Future<MarketRow> readSection(ListingReadSection section) async {
    if (drain) await Future<void>.delayed(const Duration(seconds: 3));
    if (section == ListingReadSection.listings) return {'rows': [{'id': 1}], 'total': drain ? 3 : 1};
    if (section == ListingReadSection.items && blocked && !drain) return gate.future;
    return section == ListingReadSection.items ? {'items': [{'id': 2}]} : {};
  }
  @override
  Future<MarketRow> nextPage(int page) => gate.future;
  @override
  Future<List<MarketRow>> categories() async => [];
  @override
  Future<List<MarketRow>> searchItems(String query, {int category = 0, int page = 1}) async => [];
}

void main() {
  testWidgets('listing sections end at 20s, retain read data and ignore late support', (tester) async {
    final p = _Port();
    final c = MarketplaceListingsController(p);
    addTearDown(c.dispose);
    unawaited(c.refresh());
    await settle(tester);
    await tester.pump(const Duration(seconds: 20));
    await settle(tester);
    expect(c.loading, isFalse);
    expect(c.rows.single['id'], 1);
    expect(c.readFailures[ListingReadSection.items], 'marketplace.read_timeout');
    expect(c.readFailures[ListingReadSection.locations], 'marketplace.read_timeout');
    p.blocked = false;
    await c.refresh(section: ListingReadSection.items);
    p.gate.complete({'items': [{'id': 99}]});
    await settle(tester);
    expect(c.items.single['id'], 2);
  });

  testWidgets('listing first reads and remaining pages share one 20s budget', (tester) async {
    final p = _Port()..drain = true;
    final c = MarketplaceListingsController(p);
    addTearDown(c.dispose);
    unawaited(c.refresh());
    await settle(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    }
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(c.loadingMore, isFalse);
    expect(c.rows.single['id'], 1);
    expect(c.readFailures[ListingReadSection.listings], 'marketplace.read_timeout');
  });
}
