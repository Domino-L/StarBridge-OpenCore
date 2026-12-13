// Slice22: the listings page's buttons — row edit, batch actions, clear
// selection, the batch result dialog (close and "got it"), the read-back
// confirmation and "publish from checklist". Native geometry measured before
// the change is pinned for the standard suite; every suite keeps one reader
// action per control, pointer activation and the pending gate.
// ignore_for_file: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_reads.dart'
    show MarketplaceListingSections;
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_states.dart'
    show MarketNotice;

import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_slice4_test.dart' show ListingsFixture;
import 'marketplace_trade_inner_motion_test.dart' show namedButton, activate;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

Finder _edit(Object id) =>
    find.byKey(ValueKey<(String, Object?)>(('market-listing-edit', id)));
final _clear = find.byKey(const Key('market-listings-clear-selection'));
final _close = find.byKey(const Key('market-listing-batch-close'));
final _ok = find.byKey(const Key('market-listing-batch-ok'));
const _first = '科力晶（单个矿块）';
Finder _rowBox(Object id) =>
    find.byKey(ValueKey<(String, Object?)>(('market-listing-select', id)));
// The keyed checkbox is decorative under IgnorePointer; its tile owns input.
Finder _rowTile(Object id) => find.ancestor(
  of: _rowBox(id),
  matching: find.byType(StarBridgeCheckboxTile),
);

class _SectionListingsFixture extends ListingsFixture
    implements MarketplaceListingSections, MarketplaceListingLookup {
  @override
  int get generation => 0;
  final sectionReads = <ListingReadSection>[];
  final failed = ListingReadSection.values.toSet();
  final pageReads = <int>[];
  Completer<void>? locationGate;
  Completer<MarketRow>? listingPage, backgroundPage;
  final listingPages = <int, MarketRow>{};
  bool paged = false, failNextPage = false;

  @override
  Future<MarketRow> readSection(ListingReadSection section) async {
    sectionReads.add(section);
    if (failed.contains(section)) throw StateError('fixture');
    if (section == ListingReadSection.listings) {
      if (listingPage != null) return listingPage!.future;
      if (listingPages[1] case final first?) return first;
      if (!paged) return read();
      return {'rows': [rows.first], 'total': 2};
    }
    if (section == ListingReadSection.locations) {
      await locationGate?.future;
      return {'locations': (await read())['locations']};
    }
    return {};
  }

  @override
  Future<List<MarketRow>> categories() async => [];

  @override
  Future<List<MarketRow>> searchItems(
    String query, {
    int category = 0,
    int page = 1,
  }) async => [];

  @override
  Future<MarketRow> nextPage(int page) async {
    pageReads.add(page);
    if (page == 1 && backgroundPage != null) return backgroundPage!.future;
    if (failNextPage) throw StateError('fixture page');
    return listingPages[page] ?? {'rows': [rows[1]], 'total': 2};
  }
}

class _RecoveryListingsFixture extends ListingsFixture {
  Completer<void>? batchGate;
  @override
  Future<void> write(String operation, MarketRow input) async {
    if (operation == 'visibility') await batchGate?.future;
    if (operation == 'create') throw const MarketplaceTradeError('marketplace.unavailable');
    return super.write(operation, input);
  }
}

Future<(MarketplaceListingsController, ListingsFixture)> _page(
  WidgetTester tester,
  InteractionSuite suite, {
  bool manifests = false,
}) async {
  size(tester, const Size(1280, 900));
  final port = _RecoveryListingsFixture();
  final c = MarketplaceListingsController(port);
  await tester.pumpWidget(
    scopedApp(MarketplaceListingsPage(c, initialManifests: manifests), suite),
  );
  await tester.pumpAndSettle();
  return (c, port);
}

Finder _button(String label) => find
    .ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    )
    .last;

/// Batch results clear the selection; select the first row again.
Future<void> _select(WidgetTester tester) async {
  if (_clear.evaluate().isNotEmpty) return;
  await tester.tap(_rowTile(_first));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('publish retries only locations and keeps the draft on step 3', (
    tester,
  ) async {
    size(tester, const Size(1280, 900));
    final port = _SectionListingsFixture()
      ..failed.retainAll({ListingReadSection.locations});
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.prepare();
    expect(c.prepared, isTrue);
    final draft = ListingDraft(item: {'id': 7, 'name': '物品'}, price: '120');
    await tester.pumpWidget(scopedApp(
      ListingPublishDialog(c, draft, initialStep: 2),
      InteractionSuite.standard,
    ));
    await tester.pumpAndSettle();
    final retry = find.text('重试地点');
    expect(retry, findsOneWidget);
    port.sectionReads.clear();
    port.failed.clear();
    final gate = port.locationGate = Completer<void>();
    await tester.tap(retry);
    await tester.pump();
    final action = find.ancestor(
      of: retry,
      matching: find.byType(StarBridgeActionButton),
    );
    expect(tester.widget<StarBridgeActionButton>(action).onActivate, isNull);
    gate.complete();
    await tester.pumpAndSettle();
    expect(port.sectionReads, [ListingReadSection.locations]);
    expect(port.pageReads, isEmpty);
    expect(retry, findsNothing);
    expect(find.byKey(const ValueKey('publish-step-2')), findsOneWidget);
    await tester.tap(find.byKey(const Key('market-publish-location')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新巴贝奇').last);
    await tester.pumpAndSettle();
    expect(draft.location, '1');
    expect(draft.price, '120');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('first-page failure blocks paging and a later-page failure stays retryable', () async {
    final port = _SectionListingsFixture()
      ..failed.clear()
      ..paged = true;
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.prepare();
    port.failed.add(ListingReadSection.listings);
    await c.refresh(section: ListingReadSection.listings);
    await c.loadRemaining();
    await c.loadMore();
    expect(port.pageReads, isEmpty);
    expect(c.readFailures, contains(ListingReadSection.listings));
    expect(c.rows, [port.rows.first]);

    port.failed.clear();
    await c.refresh(section: ListingReadSection.listings, drain: false);
    port.failNextPage = true;
    await c.loadRemaining();
    expect(c.readFailures, contains(ListingReadSection.listings));
    port.failNextPage = false;
    await c.loadRemaining();
    expect(port.pageReads, [2, 2]);
    expect(c.rows.map((r) => r['id']), port.rows.take(2).map((r) => r['id']));
    expect(c.readFailures, isEmpty);
  });

  test('a post-publish check cannot supersede a first-page retry', () async {
    final port = _SectionListingsFixture()..paged = true;
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await c.refresh(section: ListingReadSection.listings);
    expect(c.readFailures, contains(ListingReadSection.listings));

    port.failed.clear();
    final retry = c.refresh(section: ListingReadSection.listings);
    final backgroundPage = port.backgroundPage = Completer<MarketRow>();
    final check = c.refreshPublishedListings(retryIds: false);
    await retry;
    expect(c.readFailures, isEmpty);
    expect(port.pageReads, [1, 2]);

    backgroundPage.complete({'rows': [port.rows[2]], 'total': 3});
    await check;
    expect(c.rows.map((row) => row['id']), containsAll(port.rows.take(3).map((row) => row['id'])));
  });

  test('a newer first page resets pagination when a retry finishes', () async {
    final port = _SectionListingsFixture()..failed.clear();
    final c = MarketplaceListingsController(port);
    Object? id(MarketRow row) => row['id'];
    addTearDown(c.dispose);
    for (var page = 1; page <= 3; page++) {
      port.listingPages[page] = {'rows': [port.rows[page - 1]], 'total': 3};
    }
    await c.refresh(section: ListingReadSection.listings);
    expect(port.pageReads, [2, 3]);
    expect(c.rows.map(id), port.rows.take(3).map(id));

    port.failed.add(ListingReadSection.listings);
    await c.refresh(section: ListingReadSection.listings);
    expect(c.readFailures, contains(ListingReadSection.listings));
    port.failed.clear();
    final listingPage = port.listingPage = Completer<MarketRow>();
    final retry = c.refresh(section: ListingReadSection.listings, drain: false);
    port.backgroundPage = Completer<MarketRow>()
      ..complete({'rows': [port.rows[3]], 'total': 2});
    await c.refreshPublishedListings(retryIds: false);
    expect(c.rows.length, 4);
    expect(c.readFailures, contains(ListingReadSection.listings));

    listingPage.complete(port.listingPages[1]!);
    await retry;
    expect(c.readFailures, isEmpty);
    expect(c.rows.map(id), [id(port.rows[3])]);
    expect(c.total, 2);
    expect(c.allListingsLoaded, isFalse);

    port.listingPages[2] = {'rows': [port.rows[2]], 'total': 2};
    await c.loadRemaining();
    expect(port.pageReads, [2, 3, 1, 2]);
    expect(c.rows.map(id), [id(port.rows[3]), id(port.rows[2])]);
    expect(c.allListingsLoaded, isTrue);
  });

  testWidgets(
    'batch selection explains disabled copy and shows write progress',
    (tester) async {
      final (c, fixture) = await _page(tester, InteractionSuite.standard);
      final port = fixture as _RecoveryListingsFixture;
      final gate = Completer<void>();
      try {
        // The row checkbox opens the batch bar containing Select all.
        await tester.tap(_rowTile(_first));
        await tester.pumpAndSettle();
        final selectAll = find.byKey(const Key('market-listings-select-all'));
        await tester.tapAt(tester.getCenter(selectAll));
        await tester.pumpAndSettle();
        expect(find.text('已选 ${port.rows.length} 单'), findsOneWidget);
        expect(find.text('仅可复制一条'), findsOneWidget);

        port.batchGate = gate;
        await tester.tap(find.text('上架'));
        await tester.pump();
        expect(find.text('正在处理批量操作…'), findsOneWidget);
        expect(find.text('仅可复制一条'), findsOneWidget);
      } finally {
        gate.complete();
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    },
  );

  testWidgets('the listings notice and support retries stay scoped', (tester) async {
    size(tester, const Size(1280, 900));
    final port = _SectionListingsFixture();
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await tester.pumpWidget(scopedApp(MarketplaceListingsPage(c), InteractionSuite.standard));
    await tester.pumpAndSettle();
    final notice = find.byType(MarketNotice);
    expect(notice, findsOneWidget);
    expect(find.text('重试挂单'), findsOneWidget);
    expect(c.error, '暂时读不到挂单，请重试');
    port.failed.remove(ListingReadSection.listings);
    port.sectionReads.clear();
    await tester.tap(find.descendant(of: notice, matching: find.text('重试挂单')));
    await tester.pumpAndSettle();
    expect(port.sectionReads, [ListingReadSection.listings]);
    expect(c.error, isNull);
    expect(c.errorCode, isNull);
    const labels = {
      ListingReadSection.profile: '重试交易资料',
      ListingReadSection.timeZones: '重试时区',
      ListingReadSection.items: '重试物品',
      ListingReadSection.locations: '重试地点',
    };
    for (final entry in labels.entries) {
      port.failed.remove(entry.key);
      port.sectionReads.clear();
      await tester.tap(find.text(entry.value));
      await tester.pumpAndSettle();
      expect(port.sectionReads, [entry.key]);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a write error leaves one separate, loading-aware listings retry', (tester) async {
    size(tester, const Size(1280, 900));
    final port = _SectionListingsFixture()
      ..failed.retainAll({ListingReadSection.listings});
    final c = MarketplaceListingsController(port);
    addTearDown(c.dispose);
    await tester.pumpWidget(scopedApp(MarketplaceListingsPage(c), InteractionSuite.standard));
    await tester.pumpAndSettle();
    expect(await c.write('visibility', {'id': port.rows[1]['id'], 'visible': true}), isFalse);
    await tester.pumpAndSettle();

    final notice = find.byType(MarketNotice);
    final retry = find.text('重试挂单');
    expect(c.errorCode, 'marketplace.listing_has_ongoing');
    expect(tester.widget<MarketNotice>(notice).retryLabel, isNull);
    expect(tester.widget<MarketNotice>(notice).retry, isNotNull);
    expect(retry, findsOneWidget);
    expect(find.descendant(of: notice, matching: retry), findsNothing);

    final gate = port.locationGate = Completer<void>();
    final refreshing = c.refresh(section: ListingReadSection.locations);
    await tester.pump();
    final action = find.ancestor(of: retry, matching: find.byType(StarBridgeActionButton));
    expect(tester.widget<StarBridgeActionButton>(action).onActivate, isNull);
    gate.complete();
    await refreshing;
    await tester.pumpAndSettle();

    port.failed.clear();
    port.sectionReads.clear();
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(port.sectionReads, [ListingReadSection.listings]);
    expect(retry, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('standard suite keeps the measured native geometry', (
    tester,
  ) async {
    final (c, _) = await _page(tester, InteractionSuite.standard);
    try {
      expect(
        tester.getRect(_edit(_first)),
        const Rect.fromLTRB(1173, 152, 1221, 200),
      );
      expect(
        tester.getRect(
          find.descendant(of: _edit(_first), matching: find.byType(Icon)),
        ),
        const Rect.fromLTRB(1189, 168, 1205, 184),
      );
      expect(_rowTile(_first).hitTestable(), findsOneWidget);
      await tester.tap(_rowTile(_first));
      await tester.pumpAndSettle();
      expect(tester.widget<StarBridgeCheckboxTile>(_rowTile(_first)).value, isTrue);
      expect(
        tester.getRect(_button('上架')),
        const Rect.fromLTRB(911, 125, 987, 149),
      );
      expect(
        tester.getRect(_button('下架')),
        const Rect.fromLTRB(995, 125, 1071, 149),
      );
      expect(
        tester.getRect(_button('复制为新挂单')),
        const Rect.fromLTRB(1079, 125, 1203, 149),
      );
      expect(tester.getRect(_clear), const Rect.fromLTRB(1203, 113, 1271, 161));
      await tester.tap(find.text('下架'));
      await tester.pumpAndSettle();
      expect(tester.getRect(_close), const Rect.fromLTRB(808, 341, 856, 389));
      expect(
        tester.getRect(
          find.descendant(of: _close, matching: find.byType(Icon)),
        ),
        const Rect.fromLTRB(823, 356, 841, 374),
      );
      expect(tester.getRect(_ok), const Rect.fromLTRB(762, 507, 850, 555));
      await tester.tap(_ok);
      await tester.pumpAndSettle();
      expect(await c.write('create', {'itemId': 23}), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('再查一次'), findsOneWidget);
      expect(find.text('放弃待核对'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      c.dispose();

      final (m, _) = await _page(
        tester,
        InteractionSuite.standard,
        manifests: true,
      );
      expect(
        tester.getRect(
          find.byKey(
            const ValueKey<(String, Object?)>((
              'market-manifest-publish',
              'M1',
            )),
          ),
        ),
        const Rect.fromLTRB(17, 261, 108, 293),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      m.dispose();
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  for (final suite in InteractionSuite.values) {
    testWidgets(
      '${suite.name}: batch result dialog: reader, keyboard and pointer',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (c, port) = await _page(tester, suite);
        try {
          await tester.tap(_rowTile(_first));
          await tester.pumpAndSettle();
          activate(tester, namedButton(tester, '下架'));
          await tester.pumpAndSettle();
          expect(port.calls, ['visibility:$_first']);
          expect(_ok, findsOneWidget);
          // "Got it" is autofocused: Enter closes the result.
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(_ok, findsNothing);
          await _select(tester);
          activate(tester, namedButton(tester, '上架'));
          await tester.pumpAndSettle();
          activate(tester, namedButton(tester, '关闭'));
          await tester.pumpAndSettle();
          expect(_ok, findsNothing);
          await _select(tester);
          await tester.tap(find.text('上架'));
          await tester.pumpAndSettle();
          await tester.tap(_ok);
          await tester.pumpAndSettle();
          expect(_ok, findsNothing);
          await _select(tester);
          activate(tester, namedButton(tester, '取消选择'));
          await tester.pumpAndSettle();
          expect(_clear, findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          c.dispose();
          semantics.dispose();
        }
      },
    );

    testWidgets(
      '${suite.name}: row edit and read-back keep one reader action',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final (c, _) = await _page(tester, suite);
        try {
          expect(await c.write('create', {'itemId': 23}), isFalse);
          await tester.pumpAndSettle();
          final readBack = namedButton(tester, '再查一次');
          expect(
            readBack.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          c.abandonUncertainWrite(c.uncertainWrites.single);
          await tester.pumpAndSettle();
          await tester.tap(_edit(_first));
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          Navigator.of(tester.element(find.byType(Dialog))).pop();
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing);
          c.pending = true;
          c.notifyListeners();
          await tester.pump();
          await tester.tap(_edit(_first), warnIfMissed: false);
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing, reason: 'pending gate');
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          c.dispose();
          semantics.dispose();
        }
      },
    );

    testWidgets('${suite.name}: publish from checklist opens the wizard', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final (c, _) = await _page(tester, suite, manifests: true);
      try {
        activate(tester, namedButton(tester, '用清单发布'));
        await tester.pumpAndSettle();
        final dialog = tester.widget<ListingPublishDialog>(
          find.byType(ListingPublishDialog),
        );
        expect(dialog.initialStep, 2);
        expect(dialog.draft.manifestId, 'M1');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
        semantics.dispose();
      }
    });
  }
}
