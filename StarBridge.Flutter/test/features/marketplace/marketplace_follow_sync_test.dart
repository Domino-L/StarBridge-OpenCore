// User feedback 11-23 (build111): "关注只有点进关注页才会反应". Following or
// unfollowing in one place must show at once in every other place: the hall
// (我的关注 strip and listing hearts), the market list (card drawer), the item
// page and the 关注 tab. Each pair is covered in both directions below.
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_cards.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_test.dart' show FixturePort, app;

final _drawer = find.byKey(const ValueKey('market-drawer'));

/// The market list (tab 1) reads its own catalog operation; the plain fixture
/// answers it empty, so give it the same twenty items.
class _MarketPort extends FixturePort {
  @override
  Future<MarketRead> read(String operation, {int id = 0, String keyword = '',
      int category = 0, int side = 1, int page = 1, String language = 'CN',
      Map<String, String> options = const {}}) async {
    if (operation == 'marketItems') {
      return MarketRead({
        'rows': [for (var i = 1; i <= 20; i++) {...FixturePort.item(i), 'sellOrderCount': 3, 'buyOrderCount': 1}],
        'total': 20,
      }, DateTime.utc(2026, 10, 15));
    }
    return super.read(operation, id: id, keyword: keyword, category: category,
        side: side, page: page, language: language, options: options);
  }
}

/// The Host's one preferences file, shared by the main window and the in-game
/// menu; a saved write sends the change signal unless [silent] (a hidden menu).
class _HostPreferences {
  MarketRow prefs = {
    'revision': 0,
    'favorites': <int>[],
    'recentItems': <int>[],
    'recentSearches': <String>[],
  };
  bool silent = false;
  final changes = StreamController<void>.broadcast();
}

class _WindowPort extends FixturePort implements MarketplacePreferenceEvents {
  _WindowPort(this.host);
  final _HostPreferences host;

  /// Holds the answer to an accepted write (the Host saved; the reply is late).
  Completer<void>? answerGate;

  @override
  Future<MarketRow> preferences([MarketRow? value]) async {
    if (value != null) {
      if (value['revision'] != host.prefs['revision']) throw StateError('Revision conflict');
      host.prefs = {...value, 'revision': (host.prefs['revision'] as int) + 1};
      final written = host.prefs;
      if (!host.silent) host.changes.add(null);
      await answerGate?.future;
      return written;
    }
    return host.prefs;
  }

  @override
  Stream<void> get preferenceChanges => host.changes.stream;
}

class _Places {
  _Places(this.tester, this.c, this.mouse);
  final WidgetTester tester;
  final MarketplaceController c;
  final TestGesture mouse;

  Future<void> _settle() async {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  }

  Future<void> hall() async {
    c.tab(0);
    await _settle();
  }

  Future<void> market() async {
    c.tab(1);
    await _settle();
  }

  Future<void> watch() async {
    c.tab(5);
    await _settle();
  }

  Future<void> item(int id) async {
    await c.openItem(id);
    await _settle();
  }

  Future<void> _away() async {
    await mouse.moveTo(const Offset(1430, 5));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();
  }

  /// Hovers the first card of [type] showing item [id] until its drawer hangs.
  Future<void> _openDrawer(Type type, int id) async {
    await _away();
    final card = find.ancestor(of: find.text('测试物品 $id'), matching: find.byType(type)).first;
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await mouse.moveTo(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(_drawer, findsOneWidget, reason: 'drawer for item $id');
  }

  Finder _drawerButton(String label) => find.descendant(of: _drawer, matching: find.text(label));

  /// The market list card drawer's follow label for [id] (tab 1 must be open).
  Future<bool> marketFollowing(int id) async {
    await _openDrawer(MarketCatalogCard, id);
    final following = _drawerButton('取消关注').evaluate().isNotEmpty;
    expect(_drawerButton(following ? '取消关注' : '关注'), findsOneWidget);
    await _away();
    return following;
  }

  Future<void> marketToggle(int id) async {
    await _openDrawer(MarketCatalogCard, id);
    final button = _drawerButton('取消关注').evaluate().isNotEmpty ? '取消关注' : '关注';
    await tester.tap(_drawerButton(button));
    await _settle();
    await _away();
  }

  /// The hall's trending card drawer follows (tab 0 must be open).
  Future<void> hallDrawerFollow(int id) async {
    await _openDrawer(MarketCard, id);
    await tester.tap(_drawerButton('关注'));
    await _settle();
    await _away();
  }

  Future<void> hallStripUnfollow(int id) async {
    await tester.tap(find.byKey(ValueKey<(String, int)>(('market-watch-favorite', id))));
    await _settle();
  }

  /// The hall shows [id] in 我的关注 and marks its listing card with a heart.
  bool hallFollowing(int id) {
    final strip = find.byKey(ValueKey<(String, int)>(('market-watch-row', id))).evaluate().isNotEmpty;
    final hearts = find.ancestor(of: find.text('测试物品 $id'), matching: find.byType(MarketCard))
        .evaluate()
        .any((card) => find.descendant(
              of: find.byElementPredicate((e) => e == card),
              matching: find.byKey(const Key('market-card-watched')),
            ).evaluate().isNotEmpty);
    expect(strip, hearts, reason: 'strip and listing heart agree for item $id');
    return strip;
  }

  bool itemFollowing() {
    final button = find.byKey(const Key('market-item-follow'));
    expect(button, findsOneWidget);
    return find.descendant(of: button, matching: find.text('取消关注')).evaluate().isNotEmpty;
  }

  Future<void> itemToggle() async {
    await tester.tap(find.byKey(const Key('market-item-follow')));
    await _settle();
  }

  bool watchFollowing(int id) =>
      find.byKey(ValueKey<(String, int)>(('market-watch-entry', id))).evaluate().isNotEmpty;

  Future<void> watchUnfollow(int id) async {
    await tester.tap(find.byKey(ValueKey<(String, int)>(('market-watch-unfollow', id))));
    await _settle();
  }

  /// Every place agrees that [id] is (or is not) followed.
  Future<void> expectEverywhere(int id, bool following, String after) async {
    expect(c.favorites.contains(id), following, reason: '$after: controller');
    await hall();
    expect(hallFollowing(id), following, reason: '$after: hall');
    await market();
    expect(await marketFollowing(id), following, reason: '$after: market list');
    await item(id);
    expect(itemFollowing(), following, reason: '$after: item page');
    await watch();
    expect(watchFollowing(id), following, reason: '$after: 关注 tab');
  }
}

void main() {
  testWidgets('a follow made in one place shows at once in every other place', (tester) async {
    tester.view.physicalSize = const Size(1440, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final c = MarketplaceController(_MarketPort());
    addTearDown(c.dispose);
    await tester.pumpWidget(app(c, AppearanceMode.dark, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(1430, 5));
    addTearDown(mouse.removePointer);
    final p = _Places(tester, c, mouse);

    // Market list → hall, item page, 关注 tab.
    await p.market();
    await p.marketToggle(2);
    await p.expectEverywhere(2, true, 'market list follow');
    // Item page → hall, market list, 关注 tab.
    await p.item(2);
    await p.itemToggle();
    await p.expectEverywhere(2, false, 'item page unfollow');
    // Hall (card drawer) → market list, item page, 关注 tab.
    await p.hall();
    await p.hallDrawerFollow(3);
    await p.expectEverywhere(3, true, 'hall drawer follow');
    // 关注 tab → hall, market list, item page.
    await p.watch();
    await p.watchUnfollow(3);
    await p.expectEverywhere(3, false, '关注 tab unfollow');
    // Item page follow, then the hall's 我的关注 heart unfollows.
    await p.item(4);
    await p.itemToggle();
    await p.expectEverywhere(4, true, 'item page follow');
    await p.hall();
    await p.hallStripUnfollow(4);
    await p.expectEverywhere(4, false, 'hall strip unfollow');
    // Market list unfollow after a 关注-tab-visible follow.
    await p.item(5);
    await p.itemToggle();
    await p.market();
    await p.marketToggle(5);
    await p.expectEverywhere(5, false, 'market list unfollow');

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('two windows: a follow in one shows in the other; a save after the other never fails', () async {
    final host = _HostPreferences();
    addTearDown(host.changes.close);
    final main = MarketplaceController(_WindowPort(host));
    final menu = MarketplaceController(_WindowPort(host));
    addTearDown(main.dispose);
    addTearDown(menu.dispose);
    await main.readPreferences();
    await menu.readPreferences();

    await main.toggleFavorite(7);
    await pumpEventQueue();
    expect(menu.favorites, [7], reason: 'the menu rereads on the Host signal');
    await menu.toggleFavorite(7);
    await pumpEventQueue();
    expect(main.favorites, isEmpty, reason: 'and the other way round');

    // A hidden menu hears nothing: its next save still lands on the latest copy.
    host.silent = true;
    await main.toggleFavorite(8);
    await menu.toggleFavorite(9);
    expect(menu.preferencesFailed, isFalse, reason: 'a revision conflict rereads once and retries');
    expect(menu.favorites.toSet(), {8, 9});
    expect((host.prefs['favorites'] as List).toSet(), {8, 9}, reason: "the main window's follow is kept");
  });

  test('a conflict retry at the 100 limit drops no older follow and says so', () async {
    final host = _HostPreferences()
      ..prefs = {
        'revision': 0,
        'favorites': [for (var i = 1; i <= 99; i++) i],
        'recentItems': <int>[],
        'recentSearches': <String>[],
      };
    addTearDown(host.changes.close);
    final main = MarketplaceController(_WindowPort(host));
    final menu = MarketplaceController(_WindowPort(host));
    addTearDown(main.dispose);
    addTearDown(menu.dispose);
    await main.readPreferences();
    await menu.readPreferences();
    host.silent = true; // the menu has not heard that the list filled up
    await main.toggleFavorite(500);
    await menu.toggleFavorite(600);
    final saved = (host.prefs['favorites'] as List).cast<int>();
    expect(saved.length, 100);
    expect(saved, containsAll([500, 1, 99]), reason: 'every earlier follow is kept');
    expect(saved, isNot(contains(600)));
    expect(menu.favoriteLimitReached, isTrue, reason: 'the menu says the list is full');
    expect(menu.preferencesFailed, isFalse);
    expect(menu.favorites, saved, reason: 'the menu now shows the latest list');
  });

  test('a signal heard while saving is answered after the save', () async {
    final host = _HostPreferences();
    addTearDown(host.changes.close);
    final port = _WindowPort(host);
    final menu = MarketplaceController(port);
    addTearDown(menu.dispose);
    await menu.readPreferences();
    final gate = port.answerGate = Completer<void>();
    final saving = menu.toggleFavorite(7);
    await pumpEventQueue();
    expect(menu.savingPreferences, isTrue, reason: 'the Host saved; the reply is still on its way');
    // The main window saves meanwhile; its signal reaches the menu mid-save.
    host.prefs = {...host.prefs, 'revision': (host.prefs['revision'] as int) + 1, 'favorites': [8, 7]};
    host.changes.add(null);
    await pumpEventQueue();
    port.answerGate = null;
    gate.complete();
    await saving;
    await pumpEventQueue();
    expect(menu.favorites, [8, 7], reason: 'the signal heard while saving was answered with a reread');
  });
}
