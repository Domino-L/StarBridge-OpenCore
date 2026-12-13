// User feedback 11-23 (build111): unfollowing from the hall's 我的关注 strip
// showed no undo, unlike the 关注 tab. The hall heart now shows the same
// "已取消关注「name」· 撤销" and undo puts the card back in its place.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_hall_watch.dart';

import 'marketplace_test.dart' show FixturePort, app;

FixturePort _port(List<int> favorites) => FixturePort()
  ..prefs = {
    'revision': 0,
    'favorites': favorites,
    'recentItems': <int>[],
    'recentSearches': <String>[],
    'watched': [
      for (final id in favorites)
        {'id': id, 'price': '${id}000000', 'count': id, 'at': id},
    ],
  };

Finder _heart(int id) =>
    find.byKey(ValueKey<(String, int)>(('market-watch-favorite', id)));

Future<MarketplaceController> _hall(WidgetTester tester, List<int> favorites) async {
  tester.view.physicalSize = const Size(1440, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c = MarketplaceController(_port(favorites));
  addTearDown(c.dispose);
  await tester.pumpWidget(app(c, AppearanceMode.dark, const Locale('zh', 'CN')));
  await tester.pumpAndSettle();
  expect(find.byType(MarketHallWatch), findsOneWidget);
  return c;
}

void main() {
  testWidgets('the hall heart unfollows with an undo that restores the place', (tester) async {
    final c = await _hall(tester, [3, 1, 2]);
    expect(_heart(1), findsOneWidget);
    // Named 取消关注 (the reader name is checked in marketplace_hall_controls_motion_test).

    await tester.tap(_heart(1));
    await tester.pumpAndSettle();
    expect(c.favorites, [3, 2]);
    expect(_heart(1), findsNothing, reason: 'the card leaves the strip');
    expect(find.textContaining('已取消关注'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(c.favorites, [3, 1, 2], reason: 'undo puts it back in its place, not first');
    expect(c.watchSnapshot(1)!['price'], '1000000', reason: 'the snapshot from when it was followed');
    expect(_heart(1), findsOneWidget, reason: 'the card is back');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the only followed item: the strip empties and the undo still shows', (tester) async {
    // The user's case: one followed item, so the whole strip leaves with it.
    final c = await _hall(tester, [1]);
    await tester.tap(_heart(1));
    await tester.pumpAndSettle();
    expect(c.favorites, isEmpty);
    expect(_heart(1), findsNothing);
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(c.favorites, [1]);
    expect(_heart(1), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('undo restores the place; a plain follow still goes first', () async {
    final c = MarketplaceController(_port([3, 1, 2]));
    addTearDown(c.dispose);
    await c.readPreferences();
    final snapshot = c.watchSnapshot(1);
    await c.toggleFavorite(1);
    expect(c.favorites, [3, 2]);
    await c.toggleFavorite(1, snapshot: snapshot, restoreAt: 1);
    expect(c.favorites, [3, 1, 2]);
    await c.toggleFavorite(1);
    await c.toggleFavorite(1);
    expect(c.favorites, [1, 3, 2], reason: 'following without restoreAt puts it first, as before');
    await c.toggleFavorite(1);
    await c.toggleFavorite(1, restoreAt: 99);
    expect(c.favorites, [3, 2, 1], reason: 'a stale place is clamped to the end');
  });
}
