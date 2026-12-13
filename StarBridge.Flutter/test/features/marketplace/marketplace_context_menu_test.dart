import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_cards.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_context_menus.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_details.dart'
    show marketMyOrders;
import 'package:starbridge_flutter/features/marketplace/marketplace_dialog_scope.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trades_page.dart';

import 'marketplace_slice4_test.dart' show ListingsFixture;
import 'marketplace_test.dart' show FixturePort;
import 'marketplace_trades_test.dart' show TradesPort;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

/// Context menu step 4: the trading hall's right-click menus offer the same
/// actions as the row's "⋯" or hover drawer; the hall inside the in-game
/// menu overlay (a panel) gets none (plan 3.5).
const _a = '科力晶（单个矿块）';

void main() {
  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  group('我的挂单 rows', () {
    testWidgets('right-click: edit, hide, copy name, red delete last', (
      t,
    ) async {
      final (c, port) = await _listings(t);
      try {
        final ids = [for (final e in _menuOf(t, _a)) e.id];
        expect(ids.first, 'edit');
        expect(ids, containsAllInOrder(['visibility', 'copy-name', 'delete']));
        expect(ids.last, 'delete');
        final delete = _menuOf(t, _a).last;
        expect(delete.tone, StarBridgeMenuTone.danger);
        expect(delete.onActivate, isNotNull);
        expect(
          t.widget<StarBridgeContextMenu>(_menuFinder(_a)).mergeSemantics,
          isFalse,
          reason: 'buttons in the row stay separate reader nodes',
        );

        final row = t.getRect(_menuFinder(_a));
        await _rightClick(t, row.centerLeft + const Offset(40, 0));
        expect(find.text('编辑'), findsOneWidget);
        expect(find.text('删除…'), findsOneWidget);
        double top(String s) => t.getRect(find.text(s).last).top;
        expect(top('复制物品名'), lessThan(top('删除…')));
        await t.tap(find.text('复制物品名'));
        await t.pumpAndSettle();
        expect(clipboard, [_a]);

        await _rightClick(t, row.centerLeft + const Offset(40, 0));
        await t.tap(find.text('下架').last);
        await t.pumpAndSettle();
        expect(port.calls, ['visibility:$_a']);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    });

    testWidgets('delete is greyed with its reason while a trade is ongoing', (
      t,
    ) async {
      final (c, _) = await _listings(
        t,
        edit: (p) => p.rows.first['hasOngoingTransactions'] = true,
      );
      try {
        final delete = _menuOf(t, _a).last;
        expect(delete.id, 'delete');
        expect(delete.onActivate, isNull);
        expect(delete.disabledReason, '有进行中的交易');
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        c.dispose();
      }
    });
  });

  testWidgets('我的交易 row: open the trade, copy its number; no message '
      'item without a counterparty chat', (t) async {
    size(t, const Size(1280, 900));
    final c = MarketplaceController(TradesPort());
    addTearDown(c.dispose);
    await c.trades.refresh();
    await t.pumpWidget(
      scopedApp(MarketplaceTradesPage(c), InteractionSuite.standard),
    );
    await t.pumpAndSettle();
    final row = find.byType(TradeRow).first;
    final menu = t.widget<TradeRow>(row).menu;
    expect([for (final e in menu) e.id], ['open-trade', 'copy-trade-no']);
    await _rightClick(t, t.getCenter(row));
    expect(find.text('打开交易单'), findsOneWidget);
    await t.tap(find.text('复制交易号'));
    await t.pumpAndSettle();
    expect(clipboard, ['T1']);
    expect(t.takeException(), isNull);
  });

  group('hall cards', () {
    testWidgets('a listing card: open, trade, follow, copy', (t) async {
      final c = MarketplaceController(TradesPort());
      addTearDown(c.dispose);
      late List<StarBridgeMenuEntry> sell, buy, barter, item;
      await _host(t, (context) {
        sell = marketListingMenu(context, c, _row('sell'));
        buy = marketListingMenu(context, c, _row('buy'));
        barter = marketListingMenu(context, c, _row('barter'));
        item = marketItemMenu(context, c, _row('sell'), 7);
        return MarketCard(
          _row('sell'),
          key: const Key('card'),
          open: () {},
          menu: sell,
        );
      });
      expect(
        [for (final e in sell) e.id],
        ['open', 'trade', 'follow', 'copy-name'],
      );
      expect(sell[1].label, '购买…');
      expect(buy[1].label, '出售给他…');
      expect(
        [for (final e in barter) e.id],
        ['open', 'copy-name'],
        reason: 'barter has no direct trade and no single item to follow',
      );
      expect([for (final e in item) e.id], ['open', 'follow', 'copy-name']);

      await _rightClick(t, t.getCenter(find.byKey(const Key('card'))));
      await t.tap(find.text('复制物品名'));
      await t.pumpAndSettle();
      expect(clipboard, ['科力晶']);
      expect(t.takeException(), isNull);
    });

    testWidgets('SCM orders: item from items[0], checklist, my own order', (
      t,
    ) async {
      final c = MarketplaceController(TradesPort());
      addTearDown(c.dispose);
      addTearDown(() => marketMyOrders.remove('O-mine'));
      marketMyOrders.add('O-mine');
      late List<StarBridgeMenuEntry> nested, checklist, mine;
      await _host(t, (context) {
        nested = marketListingMenu(context, c, {
          'itemName': '科力晶',
          'creatorType': 1,
          'items': [
            {'itemId': 7},
          ],
        });
        checklist = marketListingMenu(context, c, {
          'itemName': '采矿套装',
          'creatorType': 1,
          'displayType': 2,
          'items': [
            {'itemId': 7},
            {'itemId': 8},
          ],
        });
        mine = marketListingMenu(context, c, {
          ..._row('sell'),
          'orderNumber': 'O-mine',
        });
        return const SizedBox();
      });
      expect(
        [for (final e in nested) e.id],
        ['open', 'trade', 'follow', 'copy-name'],
      );
      expect([for (final e in checklist) e.id], ['open', 'trade', 'copy-name']);
      expect(checklist.first.label, '看清单');
      expect(
        [for (final e in mine) e.id],
        ['open', 'follow', 'copy-name'],
        reason: 'no trade with my own order',
      );
    });

    testWidgets('no trade item when the port cannot trade', (t) async {
      final c = MarketplaceController(FixturePort());
      addTearDown(c.dispose);
      late List<StarBridgeMenuEntry> sell;
      await _host(t, (context) {
        sell = marketListingMenu(context, c, _row('sell'));
        return const SizedBox();
      });
      expect([for (final e in sell) e.id], ['open', 'follow', 'copy-name']);
    });

    testWidgets('a watched item: 取消关注 is last, plain and undoable', (t) async {
      final c = MarketplaceController(FixturePort());
      addTearDown(c.dispose);
      final log = <String>[];
      late List<StarBridgeMenuEntry> watch, waiting;
      await _host(t, (context) {
        watch = marketWatchMenu(
          context,
          c,
          7,
          name: '科力晶',
          unfollow: () => log.add('unfollow'),
        );
        waiting = marketWatchMenu(context, c, 7, name: ' ', unfollow: null);
        return const SizedBox();
      });
      expect([for (final e in watch) e.id], ['open', 'copy-name', 'unfollow']);
      expect(watch.last.tone, StarBridgeMenuTone.normal);
      expect([for (final e in waiting) e.id], ['open', 'unfollow']);
      expect(waiting.last.onActivate, isNull);

      // Greyed while preferences save or failed, like the heart (R1 P1-1).
      for (final state in ['saving', 'failed']) {
        c.savingPreferences = state == 'saving';
        c.preferencesFailed = state == 'failed';
        late List<StarBridgeMenuEntry> busy;
        await _host(t, (context) {
          busy = marketWatchMenu(
            context,
            c,
            7,
            name: '科力晶',
            unfollow: () => log.add('unfollow'),
          );
          return const SizedBox();
        });
        expect(busy.last.onActivate, isNull, reason: state);
      }
      c
        ..savingPreferences = false
        ..preferencesFailed = false;
    });
  });

  testWidgets('the hall hosted in a panel gets no right-click menus', (
    t,
  ) async {
    final c = MarketplaceController(TradesPort());
    addTearDown(c.dispose);
    final lists = <List<StarBridgeMenuEntry>>[];
    await _host(t, (context) {
      lists
        ..add(marketListingMenu(context, c, _row('sell')))
        ..add(marketItemMenu(context, c, _row('sell'), 7))
        ..add(marketMineMenu(context, c, _mine()))
        ..add(marketWatchMenu(context, c, 7, name: 'x', unfollow: () {}))
        ..add(marketTradeMenu(context, c, {'transactionNumber': 'T1'}))
        ..add(
          marketMyListingMenu(
            context,
            _row('sell'),
            busy: false,
            edit: () {},
            toggleVisible: () {},
            delete: () {},
          ),
        );
      return MarketCard(
        _row('sell'),
        key: const Key('card'),
        open: () {},
        menu: lists.first,
      );
    }, panel: true);
    expect(lists, hasLength(6));
    expect(lists.every((l) => l.isEmpty), isTrue);
    expect(
      find.descendant(
        of: find.byKey(const Key('card')),
        matching: find.byType(StarBridgeMenuAnchor),
      ),
      findsNothing,
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('card'))));
    expect(find.text('复制物品名'), findsNothing);
  });
}

/// A hall order as SCM sends it (the cards read side, item and name this way).
MarketRow _row(String side) => {
  'id': 7,
  'itemName': '科力晶',
  'creatorType': side == 'buy' ? 0 : 1,
  if (side == 'barter') 'displayType': 3,
  'unitPrice': 1200000,
  'quantity': 1,
};

/// A 我的挂单 row in the client's own shape.
MarketRow _mine() => {
  'id': 1,
  'itemId': 7,
  'name': '科力晶',
  'side': 'sell',
  'visible': true,
};

Future<(MarketplaceListingsController, ListingsFixture)> _listings(
  WidgetTester t, {
  void Function(ListingsFixture)? edit,
}) async {
  size(t, const Size(1280, 900));
  final port = ListingsFixture();
  edit?.call(port);
  final c = MarketplaceListingsController(port);
  await t.pumpWidget(
    scopedApp(MarketplaceListingsPage(c), InteractionSuite.standard),
  );
  await t.pumpAndSettle();
  return (c, port);
}

/// The row's right-click menu: the StarBridgeContextMenu around [name].
Finder _menuFinder(String name) => find
    .ancestor(
      of: find.text(name).first,
      matching: find.byType(StarBridgeContextMenu),
    )
    .first;

List<StarBridgeMenuEntry> _menuOf(WidgetTester t, String name) =>
    t.widget<StarBridgeContextMenu>(_menuFinder(name)).entries;

Future<void> _host(
  WidgetTester t,
  Widget Function(BuildContext) build, {
  bool panel = false,
}) async {
  size(t, const Size(1280, 900));
  Widget child = Center(
    child: SizedBox(width: 320, height: 360, child: Builder(builder: build)),
  );
  if (panel) child = MarketplaceDialogScope(child: child);
  await t.pumpWidget(scopedApp(child, InteractionSuite.standard));
  await t.pumpAndSettle();
}

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}
