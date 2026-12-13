import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_motion_collection.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'marketplace_bridge_trade_test.dart' show Online;
import 'marketplace_listing_copy_test.dart' show localized;

class _Port implements MarketplacePort, MarketplaceTradePort, MarketplaceRealtimeEvents {
  final changes = StreamController<MarketRow>.broadcast(sync: true);
  @override
  Stream<MarketRow> get realtimeChanges => changes.stream;
  @override
  bool get available => true;
  @override
  int generation = 1;
  int reads = 0, connection = 0;
  final detailReads = <String>[];
  List<MarketRow>? secondPage;
  final marketPages = <(String, int), List<MarketRow>>{};
  final marketReads = <(String, int)>[];
  Completer<MarketRead>? marketGate;
  final orderReads = <String>[];
  bool failDetail = false;
  List<MarketRow> trades = [_trade('T1', 0)];
  @override
  Future<MarketRead> read(String operation, {
    int id = 0, String keyword = '', int category = 0, int side = 1,
    int page = 1, String language = 'CN', Map<String, String> options = const {},
  }) async {
    if (operation == 'order') {
      orderReads.add(keyword);
      return MarketRead(const {}, DateTime(2026));
    }
    final key = (operation, page);
    marketReads.add(key);
    if (marketGate case final gate?) return gate.future;
    final rows = marketPages[key] ?? const <MarketRow>[];
    final total = marketPages.entries
        .where((entry) => entry.key.$1 == operation)
        .fold<int>(0, (total, entry) => total + entry.value.length);
    return MarketRead({'rows': rows, 'total': total}, DateTime(2026));
  }
  @override
  Future<MarketRow> preferences([MarketRow? value]) async => {};
  @override
  Future<MarketRow> trade(String operation, [MarketRow input = const {}]) async {
    // Market pushes confirmed: these tests drive the push path, not the hall's
    // two-minute fallback (marketplace_hall_fallback_test.dart).
    if (operation == 'revision') return {'revision': 1, 'hallConnection': connection, 'marketConnection': 1};
    if (operation == 'detail') {
      final id = input['transactionNumber'] as String;
      detailReads.add(id);
      if (failDetail) throw const MarketplaceTradeError('marketplace.unavailable');
      return [...trades, ...?secondPage].firstWhere((row) => row['transactionNumber'] == id);
    }
    if (operation != 'list') throw const MarketplaceTradeError('marketplace.unavailable');
    reads++;
    final all = [...trades, ...?secondPage];
    final page = input['page'] == 2 ? secondPage ?? const <MarketRow>[] : trades;
    return {'rows': page, 'total': all.length};
  }
  @override
  void dispose() => unawaited(changes.close());
}

MarketRow _trade(String number, int status, {int version = 10}) => {
  'updateTime': version,
  'transactionNumber': number, 'deliveryStatus': status,
  'transactionStatus': 1, 'actorRole': 'buyer',
};

MarketRow _order(String number, int price) => {
  'updateTime': 10,
  'orderNumber': number, 'unitPrice': price, 'creatorType': 1,
  'displayType': 1, 'items': [{'itemId': 21}],
};

void main() {
  const batch = Duration(milliseconds: 40);
  const orderBatch = Duration(seconds: 1);
  testWidgets('SCM transactions merge in place and reconcile once on reconnect', (tester) async {
    final port = _Port();
    final hall = MarketplaceController(port);
    try {
      hall.trades.didChangeAppLifecycleState(AppLifecycleState.resumed);
      hall.trades.setVisible(true);
      await hall.trades.start();
      port.changes.add({'kind': 'trade', 'change': 'approved', 'timestamp': 20, 'row': _trade('T1', 1, version: 20)});
      port.changes.add({'kind': 'trade', 'change': 'created', 'timestamp': 20, 'row': _trade('T2', 0, version: 20)});
      await tester.pump(batch);
      expect(hall.trades.rows.map((row) => row['transactionNumber']), ['T2', 'T1']);
      expect(hall.trades.rows.last['deliveryStatus'], 1);
      final beforeReconnect = port.reads;
      port.trades = [_trade('T2', 0, version: 20), _trade('T1', 1, version: 20)];
      port.changes.add({'kind': 'tradeHealth', 'connection': 1});
      await tester.pump(batch);
      expect(port.reads, beforeReconnect + 1);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, beforeReconnect + 1);
      port.changes.add({'kind': 'tradeHealth', 'connection': 0});
      await tester.pump(batch);
      await tester.pump(const Duration(seconds: 59));
      expect(port.reads, beforeReconnect + 1);
      await tester.pump(const Duration(seconds: 1));
      expect(port.reads, greaterThan(beforeReconnect + 1));
    } finally {
      hall.dispose();
    }
  });

  testWidgets('market bursts read once, with REST values and retired batches discarded', (tester) async {
    final port = _Port()..marketPages[('latest', 1)] = [_order('O1', 8)];
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.loadLatest();
      port.marketReads.clear();
      port.marketPages[('latest', 1)] = [_order('O1', 10), _order('O3', 11)];
      port.changes.add({'kind': 'market', 'change': 'online', 'number': 'O2', 'row': _order('O2', 9)});
      await tester.pump(const Duration(milliseconds: 500));
      port.changes.add({'kind': 'market', 'change': 'update', 'number': 'O1', 'row': _order('O1', 7)});
      expect(hall.blocks['latest']!.rows.single['unitPrice'], 8);
      expect(port.marketReads, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(port.marketReads, [('latest', 1)]);
      expect(hall.blocks['latest']!.rows.map((row) => row['orderNumber']), ['O1', 'O3']);
      expect(hall.blocks['latest']!.rows.map((row) => row['unitPrice']), [10, 11]);
      port.changes.add({'kind': 'market', 'change': 'offline', 'number': 'O1'});
      port.generation++;
      await tester.pump(orderBatch);
      expect(port.marketReads, [('latest', 1)]);
      expect(hall.blocks['latest']!.rows, hasLength(2));
      await tester.pump(const Duration(minutes: 2));
      expect(port.marketReads, [('latest', 1)]);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('a signal received during an offer read rereads only the open offer block', (tester) async {
    final port = _Port();
    final hall = MarketplaceController(port)..hallVisible = true..itemId = 21;
    try {
      final gate = port.marketGate = Completer<MarketRead>();
      final initial = hall.reloadOffer(false);
      port.changes.add({'kind': 'market', 'change': 'update'});
      await tester.pump(orderBatch);
      expect(port.marketReads, [('offers', 1)]);
      port.marketGate = null;
      port.marketPages[('offers', 1)] = [_order('O1', 12)];
      gate.complete(MarketRead({'rows': [_order('O1', 8)], 'total': 1}, DateTime(2026)));
      await initial;
      await tester.pump();
      expect(port.marketReads, [('offers', 1), ('offers', 1)]);
      expect(hall.blocks['sell']!.rows.single['unitPrice'], 12);
      expect(hall.blocks.containsKey('buy'), isFalse);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('unversioned deletion removes a listing only after the page read', (tester) async {
    final port = _Port()..marketPages[('latest', 1)] = [_order('O1', 8)];
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.loadLatest();
      final gate = port.marketGate = Completer<MarketRead>();
      port.changes.add({'kind': 'market', 'change': 'delete', 'number': 'O1'});
      await tester.pump(orderBatch);
      expect(hall.blocks['latest']!.rows, hasLength(1));
      expect(hall.loading, isEmpty);
      expect(port.orderReads, isEmpty);
      gate.complete(MarketRead({'rows': [], 'total': 0}, DateTime(2026)));
      await tester.pump();
      expect(hall.blocks['latest']!.rows, isEmpty);
      expect(port.marketReads, [('latest', 1), ('latest', 1)]);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('trending counts move only when the REST snapshot changes', (tester) async {
    const key = ('trending', 1);
    final port = _Port()..marketPages[key] = [{'id': 21, 'orderCount': 3}];
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.load('trending', 'trending');
      final online = {'kind': 'market', 'change': 'online', 'timestamp': 20,
        'number': 'O1', 'row': _order('O1', 8)};
      port.changes.add(online);
      await tester.pump(orderBatch);
      expect(hall.blocks['trending']!.rows.single['orderCount'], 3);
      port.marketPages[key] = [{'id': 21, 'orderCount': 4}];
      port.changes.add(online);
      expect(hall.blocks['trending']!.rows.single['orderCount'], 3);
      await tester.pump(orderBatch);
      expect(hall.blocks['trending']!.rows.single['orderCount'], 4);
      expect(port.marketReads, [key, key, key]);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('market browser refreshes its loaded pages without a loading state or offset reset', (tester) async {
    final port = _Port()
      ..marketPages[('marketOrders', 1)] = [_order('O1', 8)]
      ..marketPages[('marketOrders', 2)] = [_order('O2', 9)]
      ..marketPages[('marketOrders', 3)] = [_order('O3', 10)];
    final hall = MarketplaceController(port)..hallVisible = true..mainTab = 1;
    try {
      await hall.browser.choose(kind: 'orders');
      await hall.browser.reload(more: true);
      hall.browser.offset = 310;
      port.marketReads.clear();
      port.marketPages[('marketOrders', 1)] = [_order('O1', 12)];
      port.marketPages[('marketOrders', 2)] = [_order('O1', 12), _order('O2', 13)];
      port.changes.add({'kind': 'market', 'change': 'update'});
      await tester.pump(orderBatch);
      expect(port.marketReads, [('marketOrders', 1), ('marketOrders', 2)]);
      expect(hall.browser.result!.rows.map((row) => row['unitPrice']), [12, 13]);
      expect(hall.browser.offset, 310);
      expect(hall.browser.loading, isFalse);
    } finally {
      hall.dispose();
    }
  });

  // Scheduler 11-23: a listing that appears through a push-triggered reread keeps the agreed entrance motion.
  testWidgets('a listing added by a push-triggered reread slides and fades in', (tester) async {
    final port = _Port()..marketPages[('marketOrders', 1)] = [_order('O1', 8)];
    final hall = MarketplaceController(port)..hallVisible = true..mainTab = 1;
    try {
      await hall.browser.choose(kind: 'orders');
      await tester.pumpWidget(localized(
        StarBridgeInteractionConfiguration(
          suite: InteractionSuite.standard,
          reduceMotion: false,
          child: ListenableBuilder(
            listenable: hall.browser,
            builder: (context, _) => MarketMotionCollection<MarketRow>(
              rows: hall.browser.result?.rows ?? const [],
              identity: (row) => row['orderNumber'] as Object,
              builder: (context, shown, motion) => Column(children: [
                for (final row in shown) motion.wrap(row, Text('${row['orderNumber']}')),
              ]),
            ),
          ),
        ),
        const Locale('en'),
      ));
      await tester.pumpAndSettle();
      port.marketPages[('marketOrders', 1)] = [_order('O2', 9), _order('O1', 8)];
      port.changes.add({'kind': 'market', 'change': 'online'});
      await tester.pump(orderBatch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      double opacityOf(String id) => tester.widget<Opacity>(find.ancestor(
        of: find.text(id), matching: find.byType(Opacity)).first).opacity;
      expect(find.text('O2'), findsOneWidget);
      expect(opacityOf('O2'), lessThan(1));
      expect(opacityOf('O1'), 1);
      await tester.pumpAndSettle();
      expect(opacityOf('O2'), 1);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      hall.dispose();
    }
  });

  testWidgets('own order signals share a page-one reread and retain a later page', (tester) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1);
    session.acceptHostCapabilities(['marketplace.listings', 'marketplace.read']);
    final mode = Online();
    final hall = MarketplaceController(BridgeMarketplacePort(session, mode));
    const account = BridgeAccountContext(environment: 'test', authority: 'fixture', subject: 'fixture');
    final pages = <int>[];
    var first = <MarketRow>[{'id': 'L1', 'price': 8, 'visible': true}];
    var total = 2;
    final requests = pair.host.incoming.listen((request) async {
      final page = request.payload['page'] as int? ?? 1;
      final own = request.name == 'marketplace.listings';
      if (own) pages.add(page);
      await pair.host.send(BridgeEnvelope(protocolVersion: 1, messageType: 'response',
        name: request.name, correlationId: request.correlationId, sessionGeneration: 1,
        accountContext: account, status: 'ok', payload: {
          'schemaVersion': 1,
          if (request.name == 'account.getCurrent') 'state': 'signedIn',
          'readAt': '2026-11-14T00:00:00Z',
          'data': {
            'rows': !own ? [] : page == 1 ? first : [{'id': 'L2', 'price': 10}],
            'total': own ? total : 0,
          },
        }));
    });
    var sequence = 0;
    Future<void> signal(String change) => pair.host.send(BridgeEnvelope(
      protocolVersion: 1, messageType: 'event', name: 'marketplace.realtime',
      sessionGeneration: 1, accountContext: account, sequence: ++sequence,
      payload: {'schemaVersion': 1, 'push': {
        'kind': 'self', 'change': change, 'number': 'L1', 'row': {'status': 0},
      }},
    ));
    try {
      await hall.refreshMyOrders();
      expect(pages, [1, 2]);
      final listings = hall.listings!;
      await listings.refresh(drain: false);
      expect(listings.rows.single['price'], 8);
      pages.clear();
      first = [{'id': 'L1', 'price': 9, 'visible': true}];
      await signal('update');
      await signal('update');
      await tester.pump();
      expect(hall.myListings.first['price'], 8);
      await tester.pump(orderBatch);
      expect(pages, [1]);
      expect(hall.myListings.map((row) => row['price']), [9, 10]);
      expect(hall.myListings.first['visible'], isTrue);
      expect(listings.rows.single['price'], 9);
      first = [{'id': 'L2', 'price': 10}];
      total = 1;
      await signal('delete');
      await tester.pump();
      expect(hall.myListings.first['id'], 'L1');
      await tester.pump(orderBatch);
      expect(pages, [1, 1]);
      expect(hall.myListings.map((row) => row['id']), ['L2']);
      expect(listings.rows.single['id'], 'L2');
    } finally {
      hall.dispose();
      mode.dispose();
      await tester.runAsync(() async {
        await requests.cancel();
        await session.close();
        await pair.host.close();
      });
    }
  });
  testWidgets('reopening after a hidden disconnect restores transaction polling', (tester) async {
    final port = _Port();
    final hall = MarketplaceController(port);
    try {
      hall.trades.setVisible(true);
      await hall.trades.start();
      port.changes.add({'kind': 'tradeHealth', 'connection': 1});
      await tester.pump(batch);
      final readyReads = port.reads;
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, readyReads);
      // The hidden relay suppressed the disconnect; revision reports it on reopening.
      await hall.trades.recheckHallConnection();
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, greaterThan(readyReads));
    } finally {
      hall.dispose();
    }
  });

  for (final menuOpen in [true, false]) {
    testWidgets('a listing read claims the receipt with the menu open=$menuOpen', (tester) async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1);
      session.acceptHostCapabilities(['marketplace.listings', 'marketplace.read']);
      final mode = Online();
      final hall = MarketplaceController(BridgeMarketplacePort(session, mode))
        ..hallVisible = menuOpen;
      const account = BridgeAccountContext(environment: 'test', authority: 'fixture', subject: 'fixture');
      const old = {'id': 'OLD1', 'scmListingId': '700', 'itemId': 7, 'price': 9, 'visible': true};
      final added = {...old, 'id': 'NEW1', 'scmListingId': '701'};
      var rows = <MarketRow>[old];
      final pages = <int>[];
      final requests = pair.host.incoming.listen((request) async {
        final operation = request.payload['operation'];
        final read = request.name == 'marketplace.listings' && operation == 'read';
        if (read) pages.add(request.payload['page'] as int? ?? 1);
        await pair.host.send(BridgeEnvelope(
          protocolVersion: 1, messageType: 'response', name: request.name,
          correlationId: request.correlationId, sessionGeneration: 1,
          accountContext: account, status: 'ok', payload: {
            'schemaVersion': 1,
            if (request.name == 'account.getCurrent') 'state': 'signedIn',
            'data': operation == 'create'
                ? {'confirmed': true, 'result': {'scmListingId': '701'}}
                : {'rows': read ? rows : [], 'total': read ? rows.length : 0},
          },
        ));
      });
      try {
        await hall.refreshMyOrders();
        final listings = hall.listings!;
        final writing = listings.write('create', {'itemId': 7}, seed: old);
        final draftId = listings.rows.single['id'];
        expect(await writing, isTrue);
        await tester.pump();
        expect(listings.publishSyncNotice, isTrue);
        expect(pages, [1, 1]);
        expect(hall.myListings.every((row) => row['id'] != 'NEW1'), isTrue);

        rows = [old, added];
        if (menuOpen) {
          await pair.host.send(BridgeEnvelope(
            protocolVersion: 1, messageType: 'event', name: 'marketplace.realtime',
            sessionGeneration: 1, accountContext: account, sequence: 1,
            payload: {'schemaVersion': 1, 'push': {
              'kind': 'self', 'change': 'update', 'number': 'OLD1',
              'row': {'scmListingId': '701'},
            }},
          ));
          await tester.pump();
          expect(listings.publishSyncNotice, isTrue);
          await tester.pump(orderBatch);
          await tester.pump();
        } else {
          await hall.refreshMyOrders();
        }
        expect(pages, [1, 1, 1]);
        expect(listings.publishSyncNotice, isFalse);
        expect(hall.myListings.map((row) => row['id']), ['OLD1', 'NEW1']);
        expect(hall.myListingsTotal, 2);
        expect(hall.myListings.last, containsPair('replaces', draftId));
        expect(listings.rows.singleWhere((row) => row['id'] == 'NEW1'),
            containsPair('orderNumber', 'NEW1'));
        await tester.pump(const Duration(seconds: 30));
        expect(pages, [1, 1, 1]);
      } finally {
        hall.dispose();
        mode.dispose();
        await tester.runAsync(() async {
          await requests.cancel();
          await session.close();
          await pair.host.close();
        });
      }
    });
  }

  testWidgets('reconnection retries a missing later-page trade and reads the open detail', (tester) async {
    final port = _Port()..secondPage = [_trade('T2', 1)];
    final hall = MarketplaceController(port);
    try {
      hall.trades.setVisible(true);
      await hall.trades.start();
      await hall.trades.refresh(more: true);
      await hall.trades.open('T1');
      port.detailReads.clear();
      port.secondPage = [{..._trade('T2', 1, version: 30), 'transactionStatus': 3}];
      port.failDetail = true;
      port.changes.add({'kind': 'tradeHealth', 'connection': 1});
      await tester.pump(batch);
      expect(port.detailReads, unorderedEquals(['T1', 'T2']));
      expect(hall.trades.rows.last['transactionStatus'], 1);
      final first = port.reads;
      port.failDetail = false;
      await tester.pump(const Duration(seconds: 60));
      expect(hall.trades.rows.last['transactionStatus'], 3);
      expect(port.reads, first + 1);
      await tester.pump(const Duration(seconds: 60));
      expect(port.reads, first + 1);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('late listing signals keep REST values and unversioned trades still read by number', (tester) async {
    final port = _Port()..trades = [_trade('T1', 1, version: 50)];
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.trades.start();
      port.marketPages[('latest', 1)] = [{..._order('O1', 8), 'updateTime': 50}];
      await hall.loadLatest();
      port.marketReads.clear();
      port.changes.add({'kind': 'trade', 'change': 'shipped', 'timestamp': 30, 'row': _trade('T1', 2)});
      port.changes.add({'kind': 'market', 'change': 'update', 'timestamp': 30, 'number': 'O1', 'row': _order('O1', 5)});
      await tester.pump(batch);
      expect(hall.trades.rows.single['deliveryStatus'], 1);
      expect(hall.blocks['latest']!.rows.single['unitPrice'], 8);
      expect(port.detailReads, isEmpty);
      expect(port.orderReads, isEmpty);
      await tester.pump(orderBatch - batch);
      expect(port.marketReads, [('latest', 1)]);
      expect(hall.blocks['latest']!.rows.single['unitPrice'], 8);
      port.marketPages[('latest', 1)] = [{..._order('O1', 9), 'updateTime': 60}];
      port.trades = [_trade('T1', 2, version: 60)];
      port.changes.add({'kind': 'trade', 'change': 'shipped', 'row': _trade('T1', 2)});
      port.changes.add({'kind': 'market', 'change': 'update', 'number': 'O1', 'row': _order('O1', 5)});
      await tester.pump(batch);
      expect(port.detailReads, ['T1']);
      expect(port.orderReads, isEmpty);
      expect(hall.blocks['latest']!.rows.single['unitPrice'], 8);
      await tester.pump(orderBatch - batch);
      expect(port.marketReads, [('latest', 1), ('latest', 1)]);
      expect(hall.trades.rows.single['deliveryStatus'], 2);
      expect(hall.blocks['latest']!.rows.single['unitPrice'], 9);
    } finally {
      hall.dispose();
    }
  });

  testWidgets('a matching row supplied only by push does not settle an unknown create', (tester) async {
    final port = _Port();
    final hall = MarketplaceController(port);
    try {
      await hall.trades.start();
      await hall.trades.submit('create', {'orderNumber': 'O1', 'number': 2}, seed: {'amount': 5});
      expect(hall.trades.writeUncertain, isTrue);
      port.changes.add({
        'kind': 'trade', 'change': 'created', 'timestamp': 20,
        'row': {..._trade('T2', 0), 'orderNumber': 'O1', 'number': 2, 'amount': 5,
          'createTime': DateTime.now().toUtc().add(const Duration(minutes: 1)).toIso8601String()},
      });
      await tester.pump(batch);
      expect(hall.trades.rows.first['transactionNumber'], 'T2');
      expect(await hall.trades.inspectUncertainWrite(), isFalse);
      expect(hall.trades.writeUncertain, isTrue);
      hall.trades.abandonUncertainWrite(hall.trades.pendingCreates.single);
      expect(hall.trades.writeUncertain, isFalse);
    } finally {
      hall.dispose();
    }
  });

}
