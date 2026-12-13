import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import 'home_test_fixture.dart';

/// Context menu batch 3: right-click on a home row's title line offers the
/// "⋯" actions with the same availability; hiding a row (from either) gives
/// an undo prompt (user D113).
void main() {
  testWidgets('right-click a row title: move down, then hide with undo', (
    t,
  ) async {
    final store = MemoryHomeShelfStore();
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    final source = ValueNotifier(
      ManualPresenceSnapshot(scope: (1, 'test', 'test', 'account-a')),
    );
    final presence = ManualPresenceController(source: source);
    addTearDown(source.dispose);
    addTearDown(presence.dispose);
    await t.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          presence: presence,
          scene: const ColoredBox(color: Colors.black),
          additionalShelves: [
            fakeHomeShelf(HomeShelfId.today, count: 0),
            fakeHomeShelf(HomeShelfId.social, count: 0),
          ],
          shelfStore: store,
        ),
        reduceMotion: true,
      ),
    );
    await t.pumpAndSettle();
    await t.tap(homeKey('home-scroll-hint'));
    await t.pumpAndSettle();

    double y(String shelf) => t.getTopLeft(homeKey('home-shelf-$shelf')).dy;
    Finder item(String shelf, String action) =>
        find.byKey(ValueKey('home-shelf-menu-$shelf-$action'));
    bool enabled(String shelf, String action) =>
        t.widget<MenuItemButton>(item(shelf, action)).onPressed != null;
    Future<void> rightClickTitle(String shelf) async {
      final menu = t.getTopLeft(homeKey('home-shelf-menu-$shelf'));
      final gesture = await t.startGesture(
        menu + const Offset(-12, 8),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await gesture.up();
      await t.pumpAndSettle();
    }

    await rightClickTitle('today');
    expect(item('today', 'up'), findsOneWidget);
    expect(enabled('today', 'up'), isFalse, reason: 'first row');
    expect(enabled('today', 'down'), isTrue);
    final entries = t
        .widgetList<StarBridgeMenuAnchor>(find.byType(StarBridgeMenuAnchor))
        .expand((a) => a.entries)
        .where((e) => e.id == 'hide');
    expect(entries.every((e) => e.tone == StarBridgeMenuTone.normal), isTrue);
    await t.tap(item('today', 'down'));
    await t.pumpAndSettle();
    expect(y('tools'), lessThan(y('today')));

    await rightClickTitle('social');
    await t.tap(item('social', 'hide'));
    await t.pumpAndSettle();
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(find.text('已隐藏「好友和房间」'), findsOneWidget);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(homeKey('home-shelf-social'), findsOneWidget);
    expect(homeKey('home-shelves-hidden'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('hiding from the "⋯" also offers undo', (t) async {
    final store = MemoryHomeShelfStore();
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    await t.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          shelfOwner: 'account-a',
          scene: const ColoredBox(color: Colors.black),
          additionalShelves: [fakeHomeShelf(HomeShelfId.social, count: 0)],
          shelfStore: store,
        ),
        reduceMotion: true,
      ),
    );
    await t.pumpAndSettle();
    await t.tap(homeKey('home-scroll-hint'));
    await t.pumpAndSettle();
    await t.tap(homeKey('home-shelf-menu-social'));
    await t.pumpAndSettle();
    await t.tap(find.text('隐藏这一排'));
    await t.pumpAndSettle();
    expect(homeKey('home-shelf-social'), findsNothing);
    await t.tap(find.text('撤销'));
    await t.pumpAndSettle();
    expect(homeKey('home-shelf-social'), findsOneWidget);
  });
}
