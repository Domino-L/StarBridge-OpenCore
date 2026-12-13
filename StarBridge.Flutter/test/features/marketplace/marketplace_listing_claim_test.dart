import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_motion_collection.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_pending_write.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_row_changes.dart';

import 'marketplace_listing_copy_test.dart' show localized;

const _old = <String, Object?>{
  'id': 'L1',
  'scmListingId': '9223372036854775806',
  'name': 'Fixture item',
  'itemId': 12,
  'side': 'sell',
  'visible': true,
  'quantity': 4,
  'price': 99,
};
const _listingId = '9223372036854775807';
final _published = {..._old, 'id': 'L2', 'scmListingId': _listingId};
const _receipt = {
  'confirmed': true,
  'result': {'scmListingId': _listingId},
};
const _input = {'itemId': 12, 'side': 'sell', 'quantity': 4, 'price': 99};
const _notice = 'Published. Your listing is syncing.';

class _Listings implements MarketplaceListingsPort, MarketplaceListingResults {
  final receipt = Completer<MarketRow>();
  final targets = <String>[];
  int pageReads = 0;
  MarketRow page = const {
    'rows': [_old],
    'total': 1,
  };
  Completer<MarketRow>? pageGate;

  @override
  Future<MarketRow> read() async => page;

  @override
  Future<MarketRow> readFirstPage() async {
    pageReads++;
    return pageGate?.future ?? page;
  }

  @override
  Future<MarketRow?> readOrder(String id) async {
    targets.add(id);
    return null;
  }

  @override
  Future<void> write(String operation, MarketRow input) async {
    await writeResult(operation, input);
  }

  @override
  Future<MarketRow> writeResult(String operation, MarketRow input) =>
      receipt.future;
}

class _RowProbe extends StatefulWidget {
  const _RowProbe(this.id);
  final String id;

  @override
  State<_RowProbe> createState() => _RowProbeState();
}

class _RowProbeState extends State<_RowProbe> {
  late final original = widget.id;

  @override
  Widget build(BuildContext context) => Text('${widget.id} from $original');
}

void main() {
  testWidgets(
    'the exact publication keeps the explicit draft key and slides in',
    (tester) async {
      final port = _Listings()
        ..page = const {
          'rows': [_old],
          'total': 2,
        }
        ..pageGate = Completer();
      final c = MarketplaceListingsController(port);
      addTearDown(c.dispose);
      await c.refresh();
      await tester.pumpWidget(
        localized(
          StarBridgeInteractionConfiguration(
            suite: InteractionSuite.standard,
            reduceMotion: false,
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) => MarketMotionCollection<MarketRow>(
                rows: c.rows,
                identity: (row) => row['id']!,
                pending: (row) => row['pending'] == true,
                replaces: (row) => row['replaces'],
                enterOnReplace: (row) => row['claimedPublish'] == true,
                builder: (context, shown, motion) => Column(
                  children: [
                    for (final row in shown)
                      motion.wrap(row, _RowProbe(row['id'] as String)),
                  ],
                ),
              ),
            ),
          ),
          const Locale('en'),
        ),
      );
      final writing = c.write('create', _input, seed: _old);
      final draftRow = c.rows.singleWhere((row) => row['pending'] == true);
      final draft = draftRow['id'];
      await tester.pumpAndSettle();
      expect(find.text('$draft from $draft'), findsOneWidget);
      port.receipt.complete(_receipt);
      expect(await writing, isTrue);
      expect(c.publishSyncNotice, isTrue);
      expect(c.allListingsLoaded, isFalse);
      expect(await c.setVisibility([draftRow], false), isEmpty);
      expect(port.pageReads, 1);
      port.pageGate!.complete({
        'rows': [_published, _old],
        'total': 2,
      });
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));

      expect(c.publishSyncNotice, isFalse);
      expect(c.rows.map((row) => row['id']), ['L2', 'L1']);
      expect(c.rows.first, containsPair('orderNumber', 'L2'));
      expect(c.rows.first, containsPair('replaces', draft));
      expect(c.rows.last.containsKey('replaces'), isFalse);
      expect(port.targets, isEmpty);
      final confirmed = find.text('L2 from $draft');
      double opacity(Finder child) => tester
          .widget<Opacity>(
            find.ancestor(of: child, matching: find.byType(Opacity)).first,
          )
          .opacity;
      expect(confirmed, findsOneWidget);
      expect(opacity(confirmed), lessThan(1));
      expect(opacity(find.text('L1 from L1')), 1);
      final enteringY = tester.getTopLeft(confirmed).dy;
      await tester.pumpAndSettle();
      expect(opacity(confirmed), 1);
      expect(tester.getTopLeft(confirmed).dy, greaterThan(enteringY));
      await tester.pump(const Duration(seconds: 30));
      expect(port.pageReads, 1);
    },
  );

  testWidgets(
    'a publication already shown by an earlier read still takes over the draft state',
    (tester) async {
      final port = _Listings();
      final c = MarketplaceListingsController(port);
      addTearDown(c.dispose);
      await c.refresh();
      await tester.pumpWidget(
        localized(
          StarBridgeInteractionConfiguration(
            suite: InteractionSuite.standard,
            reduceMotion: false,
            child: ListenableBuilder(
              listenable: c,
              builder: (context, _) => MarketMotionCollection<MarketRow>(
                rows: c.rows,
                identity: (row) => row['id']!,
                pending: (row) => row['pending'] == true,
                replaces: (row) => row['replaces'],
                enterOnReplace: (row) => row['claimedPublish'] == true,
                builder: (context, shown, motion) => Column(
                  children: [
                    for (final row in shown)
                      motion.wrap(row, _RowProbe(row['id'] as String)),
                  ],
                ),
              ),
            ),
          ),
          const Locale('en'),
        ),
      );
      final writing = c.write('create', _input, seed: _old);
      final draft = c.rows.singleWhere((row) => row['pending'] == true)['id'];
      await tester.pumpAndSettle();
      // A push-triggered read shows the real listing before the receipt arrives.
      port.page = {
        'rows': [_published, _old],
        'total': 2,
      };
      await c.refreshPublishedListings(retryIds: false);
      await tester.pumpAndSettle();
      expect(find.text('L2 from L2'), findsOneWidget);
      expect(find.text('$draft from $draft'), findsOneWidget);

      port.receipt.complete(_receipt);
      expect(await writing, isTrue);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      // No second entrance: the row already on screen stays fully shown.
      expect(
        tester.widget<Opacity>(find.ancestor(
          of: find.text('L2 from $draft'), matching: find.byType(Opacity)).first).opacity,
        1,
      );
      await tester.pumpAndSettle();
      expect(c.rows.map((row) => row['id']), ['L2', 'L1']);
      expect(c.rows.first, containsPair('replaces', draft));
      expect(c.publishSyncNotice, isFalse);
      expect(find.text('L2 from $draft'), findsOneWidget);
      expect(find.text('L2 from L2'), findsNothing);
      expect(find.text('L1 from L1'), findsOneWidget);
    },
  );

  testWidgets(
    'a missed ID keeps the notice after two retries and a normal read can claim it',
    (tester) async {
      final port = _Listings();
      final c = MarketplaceListingsController(port);
      addTearDown(c.dispose);
      await c.refresh();
      await tester.pumpWidget(
        localized(MarketplaceListingsPage(c), const Locale('en')),
      );
      await tester.pumpAndSettle();

      final writing = c.write('create', _input);
      port.receipt.complete(_receipt);
      expect(await writing, isTrue);
      await tester.pump();
      expect(find.text(_notice), findsOneWidget);
      expect(port.pageReads, 1);
      await tester.pump(const Duration(seconds: 10));
      expect(port.pageReads, 2);
      await tester.pump(const Duration(seconds: 10));
      expect(port.pageReads, 3);
      await tester.pump(const Duration(seconds: 40));
      expect(port.pageReads, 3);
      expect(find.text(_notice), findsOneWidget);
      expect(c.rows.single, _old);
      expect(c.writeUncertain, isFalse);

      port.page = {
        'rows': [_old, _published],
        'total': 2,
      };
      await c.refresh();
      await tester.pumpAndSettle();
      expect(find.text(_notice), findsNothing);
      expect(c.rows.last, containsPair('orderNumber', 'L2'));
      expect(port.targets, isEmpty);
    },
  );

  testWidgets('receipt loss stays unknown and can be manually abandoned', (
    tester,
  ) async {
    final port = _Listings();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh();
    final writing = c.write('create', _input, seed: _old);
    port.receipt.completeError(
      const MarketplaceTradeError('marketplace.unavailable'),
    );
    expect(await writing, isFalse);
    expect(c.publishSyncNotice, isFalse);
    expect(c.writeUncertain, isTrue);
    expect(c.rows.single, _old);
    expect(await c.inspectUncertainWrite(), MarketWriteCheck.unknown);
    await tester.pump(const Duration(seconds: 30));
    expect(port.pageReads, 1); // Only the explicit inspection.
    c.abandonUncertainWrite(c.uncertainWrites.single);
    expect(c.error, marketAbandonedWriteWarning);
    expect(c.writeUncertain, isFalse);
  });
}
