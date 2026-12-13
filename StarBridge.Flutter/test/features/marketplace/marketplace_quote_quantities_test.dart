import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_browser.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_order_full.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_quote_quantities.dart';

import 'marketplace_test.dart' show FixturePort;

const _quote = {
  'orderNumber': 'L1',
  'displayType': 1,
  'itemsComplete': true,
  'items': <MarketRow>[],
};

class _ReadPort extends FixturePort {
  final detail = Completer<MarketRead>();
  final started = Completer<void>();

  @override
  Future<MarketRead> read(
    String operation, {
    int id = 0,
    String keyword = '',
    int category = 0,
    int side = 1,
    int page = 1,
    String language = 'CN',
    Map<String, String> options = const {},
  }) async {
    if (operation == 'order') {
      started.complete();
      return detail.future;
    }
    return MarketRead({
      'rows': [
        {..._quote, 'availableQuantity': page == 1 ? 6 : 2},
      ],
      'total': 2,
    }, DateTime.now());
  }
}

void main() {
  test(
    'an older reservation readback cannot overwrite a newer market page',
    () async {
      final port = _ReadPort();
      final controller = MarketplaceController(port);
      addTearDown(controller.dispose);
      final browser = controller.browser..kind = 'orders';
      await browser.reload();
      final snapshots = controller.quoteReservationSnapshot(_quote);
      controller.tradeReserved(_quote, 1, snapshots: snapshots);
      await port.started.future;
      await browser.reload(more: true);
      expect(browser.result?.rows.single['availableQuantity'], 2);
      port.detail.complete(
        MarketRead({..._quote, 'availableQuantity': 4}, DateTime.now()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(browser.result?.rows.single['availableQuantity'], 2);
    },
  );

  test('an older drawer detail response keeps the quantity from a newer market page', () async {
    final port = _ReadPort();
    final quantities = MarketQuoteQuantities();
    final browser = MarketplaceBrowser(port, quantities: quantities)
      ..kind = 'orders';
    final drawer = MarketOrderFull(
      port,
      language: () => 'CN',
      quantities: quantities,
    );
    addTearDown(browser.dispose);
    addTearDown(drawer.dispose);
    await browser.reload();
    final detail = drawer.fullOrder(_quote, quantity: true);
    await port.started.future;
    await browser.reload(more: true);
    port.detail.complete(
      MarketRead({..._quote, 'availableQuantity': 4}, DateTime.now()),
    );
    expect((await detail)?['availableQuantity'], 2);
    expect(browser.result?.rows.single['availableQuantity'], 2);
    expect(drawer.cachedOrder('L1')?['availableQuantity'], 2);
  });
}
