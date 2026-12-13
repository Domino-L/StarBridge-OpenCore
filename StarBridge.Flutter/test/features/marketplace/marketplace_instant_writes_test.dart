import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_browser.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_details.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_row_changes.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_pending_write.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trades_controller.dart';

import 'marketplace_test.dart' show FixturePort;
import 'marketplace_listing_copy_test.dart' show localized;

const _listing = <String, Object?>{
  'id': 'L1',
  'name': 'Fixture item',
  'itemId': 12,
  'side': 'sell',
  'visible': true,
  'quantity': 4,
  'price': 99,
};

class _Listings implements MarketplaceListingsPort, MarketplaceListingResults {
  int fullReads = 0, firstReads = 0;
  final detailIds = <String>[], writes = <String>[];
  Completer<MarketRow> receipt = Completer();
  Completer<MarketRow?> detail = Completer();
  Completer<MarketRow>? firstPage, fullPage;
  MarketRow first = {'rows': [_listing], 'total': 2};

  @override
  Future<MarketRow> read() async {
    fullReads++;
    if (fullPage != null) return fullPage!.future;
    return {
      'rows': [
        _listing,
        {..._listing, 'id': 'L2'},
      ],
      'total': 2,
    };
  }

  @override
  Future<MarketRow> readFirstPage() async {
    firstReads++;
    return firstPage?.future ?? first;
  }

  @override
  Future<MarketRow?> readOrder(String id) {
    detailIds.add(id);
    return detail.future;
  }

  @override
  Future<void> write(String operation, MarketRow input) async {
    await writeResult(operation, input);
  }

  @override
  Future<MarketRow> writeResult(String operation, MarketRow input) {
    writes.add(operation);
    return receipt.future;
  }
}

class _PagedListings extends _Listings implements MarketplaceListingLookup {
  final pages = <int>[];

  @override
  Future<List<MarketRow>> categories() async => [];

  @override
  Future<List<MarketRow>> searchItems(String query, {int category = 0, int page = 1}) async => [];

  @override
  Future<MarketRow> nextPage(int page) async {
    pages.add(page);
    return {
      'rows': [{..._listing, 'id': 'L2', 'visible': false, 'availableQuantity': 2}],
      'total': 2,
    };
  }
}

const _order = <String, Object?>{
  'orderNumber': 'OTHER1',
  'itemName': 'Fixture item',
  'creatorType': 1,
  'availableQuantity': 3,
  'remainingQuantity': 10,
};
const _trade = <String, Object?>{
  'transactionNumber': 'T1',
  'transactionStatus': 1,
  'deliveryStatus': 0,
  'actorRole': 'buyer',
  'creatorType': 0,
  'itemsName': 'Fixture item',
};

class _Trades extends FixturePort implements MarketplaceTradePort {
  final calls = <(String, MarketRow)>[];
  List<MarketRow> first = [_trade];
  int revision = 0;
  Completer<MarketRow> write = Completer();
  Completer<MarketRow>? detailRead;

  @override
  Future<MarketRow> trade(
    String operation, [
    MarketRow input = const {},
  ]) async {
    calls.add((operation, input));
    if (operation == 'revision') return {'revision': revision};
    if (operation == 'list') {
      if (input['status'] == 1) return {'rows': first, 'total': first.length};
      return {
        'rows': input['page'] == 2
            ? [
                {..._trade, 'transactionNumber': 'T2', 'transactionStatus': 2},
              ]
            : first,
        'total': first.length + 1,
      };
    }
    if (operation == 'detail') return detailRead?.future ?? first.first;
    return write.future;
  }
}

class _Settings extends FixturePort {
  final save = Completer<MarketRow>();
  final reads = <String>[];

  @override
  Future<MarketRow> preferences([MarketRow? value]) =>
      value == null ? super.preferences() : save.future;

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
  }) {
    reads.add(operation);
    return super.read(
      operation,
      id: id,
      keyword: keyword,
      category: category,
      side: side,
      page: page,
      language: language,
      options: options,
    );
  }
}

const _contract = <String, Object?>{
  'id': 17,
  'type': 'SERVICE',
  'title': 'Fixture delivery',
  'status': 1,
  'mine': true,
  'taken': 1,
  'slots': 3,
  'applications': 2,
};

class _Contracts implements MarketplaceContractsPort {
  final calls = <(String, MarketRow)>[];
  Completer<MarketRow> write = Completer();
  Completer<MarketRow>? detailRead;

  @override
  bool get contractsSupported => true;

  @override
  Future<MarketRow> contracts(
    String operation, [
    MarketRow input = const {},
  ]) async {
    calls.add((operation, input));
    switch (operation) {
      case 'list':
        return {
          'rows': [
            input['page'] == 2 ? {..._contract, 'id': 18} : _contract,
          ],
          'total': 5,
        };
      case 'detail':
        return detailRead?.future ??
            {
              'contract': _contract,
              'participants': {
                'total': 1,
                'rows': [
                  {'reference': 'p1', 'status': 3, 'name': 'Fixture'},
                ],
              },
            };
      default:
        return write.future;
    }
  }
}

class _MarketPages extends FixturePort {
  final nextPage = Completer<MarketRead>();

  @override
  Future<MarketRead> read(String operation, {int id = 0, String keyword = '',
    int category = 0, int side = 1, int page = 1, String language = 'CN',
    Map<String, String> options = const {}}) async {
    if (operation == 'marketOrders' && page == 2) return nextPage.future;
    return MarketRead({'rows': [_order], 'total': 3}, DateTime(2026, 11, 23));
  }
}

void main() {
  test('unnumbered publication locks only its draft and can be abandoned', () async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    const draft = {'itemId': 42, 'side': 'sell', 'quantity': 4, 'price': 99};
    final first = c.write('create', draft);
    port.receipt.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await first, isFalse);
    expect(await c.write('create', {...draft}), isFalse);
    expect(c.error, marketPreviousWritePending);
    expect(port.writes, hasLength(1));
    port.receipt = Completer()..complete({'result': {'orderNumber': 'L3'}});
    expect(await c.write('create', {...draft, 'itemId': 43}), isTrue);
    c.abandonUncertainWrite(c.uncertainWrites.single);
    expect(c.error, marketAbandonedWriteWarning);
    port.receipt = Completer();
    final rejected = c.write('create', draft);
    port.receipt.completeError(const MarketplaceTradeError('marketplace.listing_rejected'));
    expect(await rejected, isFalse);
    expect(c.writeUncertain, isFalse);
    expect(port.writes, hasLength(3));

    port.receipt = Completer();
    final again = c.write('create', draft);
    port.receipt.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await again, isFalse);
    port.first = {'rows': [
      {...draft, 'id': 'L4', 'createTime': DateTime.now().toUtc().add(const Duration(seconds: 1)).toIso8601String()},
    ], 'total': 4};
    expect(await c.inspectUncertainWrite(), MarketWriteCheck.confirmed);
  });

  test('unnumbered trade locks only its quote and can confirm uniquely or be abandoned', () async {
    final p = _Trades();
    final c = MarketplaceTradesController(p);
    addTearDown(c.dispose);
    const args = {'orderNumber': 'O1', 'number': 2};
    final first = c.submit('create', args);
    p.write.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await first, isNull);
    expect(await c.submit('create', args), isNull);
    expect(c.writeError, marketPreviousWritePending);
    p.write = Completer()..complete({'transactionNumber': 'T2'});
    expect(await c.submit('create', {...args, 'orderNumber': 'O2'}), 'T2');
    p.write = Completer()..complete({'transactionNumber': 'T3'});
    expect(await c.submit('create', args, seed: {'amount': 5}), 'T3');
    final fresh = {...args, 'createTime': DateTime.now().toUtc().add(const Duration(seconds: 1)).toIso8601String()};
    p.first = [{...fresh, 'transactionNumber': 'T4'}, {...fresh, 'transactionNumber': 'T5'}];
    expect(await c.inspectUncertainWrite(), isFalse);
    // A second pending quote retains its own record after the first is dropped.
    p.write = Completer();
    final second = c.submit('create', {...args, 'number': 3});
    p.write.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await second, isNull);
    c.abandonUncertainWrite(c.pendingCreate(args, null)!);
    expect(c.writeError, marketAbandonedWriteWarning);
    p.write = Completer()..complete({'transactionNumber': 'T6'});
    expect(await c.submit('create', args), 'T6');
    p.first = [{...fresh, 'number': 3, 'transactionNumber': 'T7'}];
    expect(await c.inspectUncertainWrite(), isTrue);
    expect(c.writeUncertain, isFalse);
  });

  test('unknown contract survives page disposal while the request is in flight', () async {
    final port = _Contracts();
    final account = MarketContractPendingWrites();
    final original = MarketplaceContractsController(port, pendingWrites: account);
    final create = original.act('create', {'contract': {..._contract, 'expireTime': 100}}, const Duration(days: 7));
    original.dispose();
    port.write.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await create, isFalse);
    final reopened = MarketplaceContractsController(port, pendingWrites: account);
    addTearDown(reopened.dispose);
    expect(await reopened.act('create', {'contract': {..._contract, 'expireTime': 200}}, const Duration(days: 7)), isFalse);
    expect(reopened.actionError, marketPreviousWritePending);
    expect(port.calls.where((call) => call.$1 == 'create'), hasLength(1));
  });

  test('listing create, edit, visibility and delete merge by ID without a base reload', () async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    final loading = <bool>[];
    c.addListener(() => loading.add(c.loading));
    final create = c.write('create', const {}, seed: _listing);
    expect(c.rows.first['pending'], isTrue);
    port.receipt.complete({'result': {'orderNumber': 'L3'}});
    expect(await create, isTrue);
    expect(c.rows.map((row) => row['id']), ['L3', 'L1', 'L2']);
    expect(c.rows.first, containsPair('visible', true));
    expect(c.rows.first, containsPair('pending', true));
    expect(port.detailIds, ['L3']);
    port.detail.complete({'id': 'L3', 'name': 'Confirmed title'});
    await Future<void>.delayed(Duration.zero);
    expect(c.rows.first, containsPair('visible', true));
    expect(c.rows.first, containsPair('pending', false));

    for (final (action, fields) in <(String, MarketRow)>[
      ('update', {'visible': true, 'price': 100, 'quantity': 8}),
      ('visibility', {'visible': false}),
      ('delete', {}),
    ]) {
      port.receipt = Completer();
      port.detail = Completer();
      final actionWork = c.write(action, {'id': 'L1', ...fields});
      port.receipt.complete({'confirmed': true});
      expect(await actionWork, isTrue);
      final row = c.rows.where((row) => row['id'] == 'L1').firstOrNull;
      if (action == 'delete') {
        expect(row, isNull);
      } else {
        for (final field in fields.entries) {
          expect(row?[field.key], field.value);
        }
      }
      port.detail.complete(null);
      await Future<void>.delayed(Duration.zero);
    }
    expect(c.rows.map((row) => row['id']), ['L3', 'L2']);
    expect(port.fullReads, 1);
    expect(loading, everyElement(isFalse));
  });

  testWidgets('a confirmed publication without an ID shows a notice and merges the homepage', (tester) async {
    final port = _Listings()..firstPage = Completer();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    await tester.pumpWidget(localized(MarketplaceListingsPage(c), const Locale('en')));
    await tester.pumpAndSettle();

    final writing = c.write('create', {'itemId': 12}, seed: _listing);
    port.receipt.complete({'confirmed': true, 'result': true});
    expect(await writing, isTrue);
    await tester.pump();
    expect(find.text('Published. Your listing is syncing.'), findsOneWidget);
    expect(c.rows.map((row) => row['id']), ['L1', 'L2']);
    expect(port.detailIds, isEmpty);

    port.firstPage!.complete({
      'rows': [
        {..._listing, 'id': 'L0'}, // An older identical listing has moved into page one.
        {..._listing, 'id': 'L3', 'name': 'Published listing'},
        _listing,
      ],
      'total': 4,
    });
    await tester.pumpAndSettle();
    expect(c.rows.map((row) => row['id']), ['L0', 'L3', 'L1', 'L2']);
    expect(c.rows.any((row) => row['replaces'] != null), isFalse);
    expect(c.rows.singleWhere((row) => row['id'] == 'L3')['name'], 'Published listing');
    expect(port.firstReads, 1);
  });

  test('an older refresh cannot erase a newer publication homepage', () async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    port.fullPage = Completer();
    final oldRefresh = c.refresh();
    port.first = {'rows': [{..._listing, 'id': 'L3'}, _listing], 'total': 3};
    final publish = c.write('create', {'itemId': 12}, seed: _listing);
    port.receipt.complete({'confirmed': true, 'result': true});
    expect(await publish, isTrue);
    await Future<void>.delayed(Duration.zero);
    port.fullPage!.complete({'rows': [_listing, {..._listing, 'id': 'L2'}], 'total': 2});
    await oldRefresh;

    expect(c.rows.map((row) => row['id']), ['L3', 'L1', 'L2']);
    expect(c.total, 3);
  });

  test('confirmed ID stays pending after detail failure until the listing is read', () async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    final writing = c.write('create', {'itemId': 12}, seed: _listing);
    port.receipt.complete({'confirmed': true, 'result': 'L3'});
    expect(await writing, isTrue);
    port.detail.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    await Future<void>.delayed(Duration.zero);
    expect(c.hasSyncingListing, isTrue);
    expect(c.rows.first, containsPair('visible', true));
    port.first = {'rows': [{..._listing, 'id': 'L3', 'quantity': 3}], 'total': 3};
    await c.refreshPublishedListings();
    expect(c.hasSyncingListing, isFalse);
    expect(c.rows.first, containsPair('quantity', 3));
  });

  test('a missing target stays locked and sparse detail preserves visibility', () async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    final writing = c.write('visibility', {'id': 'L2', 'visible': false});
    port.receipt.completeError(const MarketplaceTradeError('marketplace.unavailable'));
    expect(await writing, isFalse);
    port.detail.complete({'id': 'L2', 'name': 'Sparse detail'});
    expect(await c.inspectUncertainWrite(), MarketWriteCheck.unknown);
    expect(c.rows.singleWhere((r) => r['id'] == 'L2')['visible'], isTrue);
    expect(await c.write('visibility', {'id': 'L2', 'visible': false}), isFalse);
    expect(port.writes, ['visibility']);
    port.first = {'rows': [{..._listing, 'id': 'L2', 'visible': false}], 'total': 2};
    expect(await c.inspectUncertainWrite(), MarketWriteCheck.confirmed);
    expect(c.writeUncertain, isFalse);
    expect(c.rows.singleWhere((r) => r['id'] == 'L2')['visible'], isFalse);
  });

  test('batch visibility reconciles a hidden listing from page two', () async {
    final port = _PagedListings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    final applying = c.setVisibility([c.rows.last], false);
    port.receipt.complete({'confirmed': true});
    expect((await applying).single['success'], isTrue);
    port.detail.complete({'id': 'L2'});
    await Future<void>.delayed(Duration.zero);
    expect(port.detailIds, ['L2']);
    expect(port.pages, [2]);
    final hidden = c.rows.singleWhere((row) => row['id'] == 'L2');
    expect(hidden['visible'], isFalse);
    expect(hidden['availableQuantity'], 2);
  });

  test('listing quantity edits preserve the available amount already on a quote', () {
    final patch = marketOwnListingCard({..._listing, 'id': 'OTHER1', 'quantity': 20});
    final edited = marketMergeRow([_order], 'orderNumber', 'OTHER1', patch).single;
    expect(edited['remainingQuantity'], 20);
    expect(edited['availableQuantity'], 3);
  });

  test('page two never restores a deleted order and deduplicates overlapping pages', () async {
    final port = _MarketPages();
    final browser = MarketplaceBrowser(port)..kind = 'orders';
    addTearDown(browser.dispose);
    await browser.reload();
    final loading = browser.reload(more: true);
    browser.patchOrder('DELETED', null);
    port.nextPage.complete(MarketRead({
      'rows': [_order, {..._order, 'orderNumber': 'DELETED'}, {..._order, 'orderNumber': 'OTHER2'}],
      'total': 3,
    }, DateTime(2026, 11, 23, 1)));
    await loading;
    expect(browser.result!.rows.map((row) => row['orderNumber']), ['OTHER1', 'OTHER2']);
    expect(browser.result!.total, 2);
  });

  test(
    'failed listing edit rolls back and uncertain write reads back once',
    () async {
      final port = _Listings();
      final c = MarketplaceListingsController(port);
      addTearDown(c.dispose);
      await c.refresh();
      final edit = c.write('update', {
        'id': 'L1',
        'visible': true,
        'price': 100,
        'quantity': 4,
      });
      expect(c.rows.first['price'], 100);
      port.receipt.completeError(
        const MarketplaceTradeError('marketplace.unavailable'),
      );
      expect(await edit, isFalse);
      expect(c.rows.first['price'], 99);
      expect(c.errorCode, 'marketplace.unavailable');
      expect(c.writeUncertain, isTrue);
      expect(await c.write('update', {
        'id': 'L1', 'visible': true, 'price': 100, 'quantity': 4,
      }), isFalse);
      port.detail.complete(_listing);
      expect(await c.inspectUncertainWrite(), MarketWriteCheck.unknown);
      expect(port.firstReads, 1);
      expect(port.fullReads, 1);
      expect(port.writes, ['update']);
      expect(c.writeUncertain, isTrue);

      port.detail = Completer()..complete({
        ..._listing,
        'updateTime': DateTime.now().toUtc().add(const Duration(minutes: 1)).toIso8601String(),
      });
      expect(await c.inspectUncertainWrite(), MarketWriteCheck.rejected);
      expect(c.writeUncertain, isFalse);
    },
  );

  testWidgets(
    'own trade receipt keeps both 60-second probes on page one',
    (tester) async {
      final port = _Trades();
      final c = MarketplaceTradesController(port)..setVisible(true);
      addTearDown(c.dispose);
      await c.start();
      await c.refresh(more: true);
      await c.checkUpdates();
      await c.open('T1');
      port.detailRead = Completer();
      final loading = <bool>[];
      c.addListener(() => loading.add(c.loading));
      final sending = c.submit('approve', {'transactionNumber': 'T1'});
      port.revision = 1;
      port.first = [
        {..._trade, 'deliveryStatus': 1},
      ];
      port.write.complete({
        'transactionNumber': 'T1',
        'previousRevision': 0,
        'revision': 1,
      });
      expect(await sending, 'T1');
      expect(c.detail?['deliveryStatus'], 1);
      expect(c.rows.map((row) => row['transactionNumber']), ['T1', 'T2']);
      expect(c.rows.first['deliveryStatus'], 1);
      port.detailRead!.complete(port.first.first);
      await tester.pump();
      final afterWrite = port.calls.length;
      await tester.pump(MarketplaceTradesController.reconciliationInterval);
      expect(port.calls.skip(afterWrite).map((x) => x.$1), ['revision', 'list']);
      await tester.pump(MarketplaceTradesController.reconciliationInterval);
      final probes = port.calls.skip(afterWrite);
      expect(probes.map((x) => x.$1), ['revision', 'list', 'revision', 'list']);
      expect(probes.where((x) => x.$1 == 'list').map((x) => x.$2['page']), [1, 1]);
      expect(c.notices, 0);
      expect(loading, everyElement(isFalse));
      c.setVisible(false);
    },
  );

  testWidgets('receipt on the same trade is detected at the next 120-second poll', (tester) async {
    final port = _Trades()..first = [{..._trade, 'deliveryStatus': 1}];
    final c = MarketplaceTradesController(port)..setVisible(true);
    try {
      await c.start();
      await c.checkUpdates();
      port.detailRead = Completer();
      final ship = c.submit('ship', {'transactionNumber': 'T1'});
      port.revision = 1;
      port.write.complete({'confirmed': true, 'transactionNumber': 'T1', 'previousRevision': 0, 'revision': 1});
      expect(await ship, 'T1');
      port.detailRead!.complete({..._trade, 'deliveryStatus': 2});
      await tester.pump();
      expect(c.rows.first['deliveryStatus'], 2);
      port.first = [{..._trade, 'deliveryStatus': 3, 'transactionStatus': 2}];
      await tester.pump(const Duration(seconds: 120));
      expect(c.rows.first['deliveryStatus'], 3);
      expect(c.rows.first['transactionStatus'], 2);
      expect(c.notices, 1);
    } finally {
      c.dispose();
    }
  });
  test(
    'downstream order quantity is patched in all loaded quote surfaces',
    () async {
      final port = _Trades();
      final market = MarketplaceController(port);
      addTearDown(market.dispose);
      final timestamp = DateTime(2026, 11, 22);
      for (final key in ['sell', 'latest', 'trending', 'watch-price:12']) {
        market.blocks[key] = MarketRead({
          'rows': [
            _order,
            {..._order, 'orderNumber': 'OTHER2'},
          ],
          'total': 5,
          'loadedPage': 2,
        }, timestamp);
      }
      final snapshots = market.quoteReservationSnapshot(_order);
      final sending = market.trades.submit(
        'create',
        {'orderNumber': 'OTHER1', 'number': 4},
        seed: {
          'itemsName': 'Fixture item',
          'actorRole': 'buyer',
          'creatorType': 1,
        },
      );
      port.write.complete({
        'transactionNumber': 'T3',
        'previousRevision': 0,
        'revision': 1,
      });
      expect(await sending, 'T3');
      expect(market.trades.rows.first['transactionNumber'], 'T3');
      market.tradeReserved(_order, 4, snapshots: snapshots);
      for (final block in market.blocks.values) {
        expect(block.rows.first['availableQuantity'], 0);
        expect(block.rows.last['availableQuantity'], 3);
        expect(block.data['loadedPage'], 2);
        expect(block.readAt, timestamp);
      }
    },
  );

  for (final (operation, field, next) in <(String, String, Object)>[
    ('ship', 'deliveryStatus', 2),
    ('receive', 'transactionStatus', 2),
    ('cancel', 'deliveryStatus', 4),
    ('review', 'reviewedLocally', true),
    ('block', 'blockedByMe', true),
  ]) {
    test(
      '$operation changes the current trade and open sheet before readback',
      () async {
        final port = _Trades();
        final c = MarketplaceTradesController(port);
        addTearDown(c.dispose);
        await c.refresh();
        await c.open('T1');
        port.detailRead = Completer();
        final writing = c.submit(operation, {'transactionNumber': 'T1'});
        port.write.complete({'confirmed': true, 'transactionNumber': 'T1'});
        expect(await writing, 'T1');
        expect(c.rows.first[field], next);
        expect(c.detail?[field], next);
        expect(port.calls.where((entry) => entry.$1 == 'list'), hasLength(2));
        port.detailRead!.complete({});
      },
    );
  }

  test(
    'trade uncertain status retains its row and confirms through a read',
    () async {
      final port = _Trades();
      final c = MarketplaceTradesController(port);
      addTearDown(c.dispose);
      await c.refresh();
      final sending = c.submit('approve', {'transactionNumber': 'T1'});
      port.write.completeError(
        const MarketplaceTradeError('marketplace.unavailable'),
      );
      expect(await sending, isNull);
      expect(c.rows.first['deliveryStatus'], 0);
      expect(c.writeErrorCode, 'marketplace.unavailable');
      expect(c.writeUncertain, isTrue);
      expect(await c.submit('approve', {'transactionNumber': 'T1'}), isNull);
      port.detailRead = Completer()..complete(_trade);
      expect(await c.inspectUncertainWrite('T1'), isFalse);
      expect(c.writeUncertain, isTrue);
      port.detailRead = Completer()..complete({..._trade, 'deliveryStatus': 1});
      expect(await c.inspectUncertainWrite('T1'), isTrue);
      expect(c.rows.first['deliveryStatus'], 1);
      expect(port.calls.where((x) => x.$1 == 'approve'), hasLength(1));
    },
  );

  test('follow changes immediately and settings failure restores the previous selection', () async {
    final port = _Settings();
    final c = MarketplaceController(port);
    addTearDown(c.dispose);
    await c.readPreferences();
    final saving = c.toggleFavorite(12);
    expect(c.favorites, contains(12));
    expect(c.favoritePendingId, 12);
    port.save.completeError(StateError('fixture disk error'));
    await saving;
    expect(c.favorites, isNot(contains(12)));
    expect(c.favoritePendingId, isNull);
    expect(c.preferencesFailed, isTrue);
    expect(port.reads, isEmpty);
  });

  test(
    'contract start and participant removal update detail, keeping page two',
    () async {
      final port = _Contracts();
      final c = MarketplaceContractsController(port)..status = null;
      addTearDown(c.dispose);
      await c.loadPublic();
      await c.loadPublic(more: true);
      await c.open(17);
      port.detailRead = Completer();
      final starting = c.act('start');
      port.write.complete({'confirmed': true, 'revision': 1});
      expect(await starting, isTrue);
      expect(c.public.page, 2);
      expect(c.public.rows.map((row) => row['id']), [17, 18]);
      expect(c.public.rows.first['status'], 2);
      expect(c.public.loading, isFalse);
      expect((c.detail!['contract'] as Map)['status'], 2);
      port.detailRead!.complete({
        'contract': {..._contract, 'status': 2},
        'participants': {
          'rows': [
            {'reference': 'p1', 'status': 3},
          ],
          'total': 1,
        },
      });
      await Future<void>.delayed(Duration.zero);

      port.detailRead = Completer();
      port.write = Completer();
      final remove = c.act('remove', {'participantRef': 'p1'});
      port.write.complete({'confirmed': true, 'revision': 2});
      expect(await remove, isTrue);
      expect((c.detail!['participants'] as Map)['rows'], isEmpty);
      expect(c.public.rows.first['taken'], 0);
      expect(c.public.page, 2);
      expect(port.calls.where((entry) => entry.$1 == 'list'), hasLength(2));
      port.detailRead!.complete({
        'contract': {..._contract, 'status': 2, 'taken': 0},
      });
    },
  );

  test('contract publication installs the SCM ID in both lists before detail returns', () async {
    final port = _Contracts();
    final c = MarketplaceContractsController(port);
    addTearDown(c.dispose);
    await c.loadPublic();
    await c.loadPublic(more: true);
    port.detailRead = Completer();
    final publish = c.act('create', {
      'contract': {..._contract, 'title': 'New contract'},
    });
    port.write.complete({'id': 19, 'revision': 1});
    expect(await publish, isTrue);
    expect(c.created.rows.single['id'], 19);
    expect(c.public.rows.map((row) => row['id']), [19, 17, 18]);
    expect(c.public.page, 2);
    expect(c.public.loading, isFalse);
    expect(port.calls.where((call) => call.$1 == 'list'), hasLength(2));
    port.detailRead!.complete({
      'contract': {..._contract, 'id': 19, 'title': 'New contract'},
    });
  });

  test('contract creation rolls back on failure and unknown result requires readback', () async {
    final port = _Contracts();
    final c = MarketplaceContractsController(port);
    addTearDown(c.dispose);
    await c.loadPublic();
    final create = c.act('create', {'contract': _contract});
    expect(c.created.rows.first['pending'], isTrue);
    port.write.completeError(
      const MarketplaceTradeError('marketplace.unavailable'),
    );
    expect(await create, isFalse);
    expect(c.created.rows, isEmpty);
    expect(c.public.rows.single['id'], 17);
    expect(c.actionError, 'marketplace.unavailable');
    expect(c.pendingCreates, hasLength(1));
    expect(await c.act('create', {'contract': _contract}), isFalse);
    port.write = Completer()
      ..complete({
        'rows': [
          {..._contract, 'id': 19},
        ],
        'total': 1,
      });
    await c.inspectUnknownCreate();
    expect(c.created.rows.first['id'], 19);
    expect(c.pendingCreates, hasLength(1));
    expect(await c.act('create', {'contract': _contract}), isFalse);
    expect(port.calls.where((call) => call.$1 == 'create'), hasLength(1));
  });
}
