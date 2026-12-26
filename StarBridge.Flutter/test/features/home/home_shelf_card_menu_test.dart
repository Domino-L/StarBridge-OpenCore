import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_context_menu.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_shelf_preferences.dart';
import 'package:starbridge_flutter/features/home/home_shelves.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import 'home_test_fixture.dart';

const _hangar = 'executive-hangar';
const _status = 'official-status';
const _news = 'game-news';

Finder _card(String id) => homeKey('home-shelf-card-$id');
Finder _item(String id, String direction) =>
    homeKey('home-card-menu-$id-$direction');

Future<void> _menu(
  WidgetTester tester,
  String id, {
  required bool left,
  required bool right,
}) async {
  final gesture = await tester.startGesture(
    tester.getCenter(_card(id)),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await tester.pumpAndSettle();
  for (final (direction, enabled) in [('left', left), ('right', right)]) {
    final item = _item(id, direction);
    expect(item, findsOneWidget);
    expect(tester.widget<MenuItemButton>(item).onPressed != null, enabled);
  }
}

void main() {
  testWidgets('signed-out Updates moves both ways and restores local order', (
    tester,
  ) async {
    setHomeTestSize(tester, const Size(1500, 900));
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    final store = MemoryHomeShelfStore();
    Future<void> mount() async {
      await tester.pumpWidget(
        homeTestApp(
          HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            scene: const SizedBox(),
            shelfStore: store,
          ),
          reduceMotion: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(homeKey('home-scroll-hint'));
      await tester.pumpAndSettle();
    }

    void expectOrder(String first, String middle, String last) {
      final menus = find.byType(HomeShelfCardMenu);
      expect(tester.widgetList<HomeShelfCardMenu>(menus).map((w) => w.id), [
        first,
        middle,
        last,
      ]);
      expect(
        find.descendant(of: homeKey('home-shelf-today'), matching: menus),
        findsNWidgets(3),
      );
      expect(_card('rally'), findsNothing);
      expect(
        tester.getCenter(_card(first)).dx,
        lessThan(tester.getCenter(_card(last)).dx),
      );
    }

    await mount();
    expectOrder(_hangar, _status, _news);
    await _menu(tester, _hangar, left: false, right: true);
    expect(find.text('左移'), findsOneWidget);
    expect(find.text('右移'), findsOneWidget);
    await tester.tap(_item(_hangar, 'right'));
    await tester.pumpAndSettle();
    expectOrder(_status, _hangar, _news);
    expect(store.writes, 1);
    expect(HomeShelfLayout.decode(store.saved('local')!).cardOrder['today'], [
      _status,
      _hangar,
      _news,
    ]);

    await tester.pumpWidget(const SizedBox.shrink());
    await mount();
    expectOrder(_status, _hangar, _news);
    await _menu(tester, _hangar, left: true, right: true);
    await tester.tap(_item(_hangar, 'left'));
    await tester.pumpAndSettle();
    expectOrder(_hangar, _status, _news);
    expect(store.writes, 2);
    expect(HomeShelfLayout.decode(store.saved('local')!).cardOrder['today'], [
      _hangar,
      _status,
      _news,
    ]);
    await _menu(tester, _news, left: true, right: false);
    await tester.tap(_item(_news, 'left'));
    await tester.pumpAndSettle();
    expectOrder(_hangar, _news, _status);
    await _menu(tester, _news, left: true, right: true);
    await tester.tap(_item(_news, 'right'));
    await tester.pumpAndSettle();
    expectOrder(_hangar, _status, _news);
    expect(tester.takeException(), isNull);
  });

  HomeShelfCard card(String id) =>
      HomeShelfCard(id: id, builder: (_) => Text(id));
  Widget shelves(
    HomeShelfData data,
    MemoryHomeShelfStore store,
    Locale locale,
  ) => homeTestApp(
    HomeShelves(
      owner: 'local',
      store: store,
      shelves: [data, fakeHomeShelf(HomeShelfId.social, count: 1)],
      inset: 20,
      compact: false,
      reduceMotion: true,
    ),
    reduceMotion: true,
    locale: locale,
  );

  testWidgets('a single Updates card keeps both actions disabled', (
    tester,
  ) async {
    setHomeTestSize(tester, const Size(1500, 900));
    final store = MemoryHomeShelfStore();
    await tester.pumpWidget(
      shelves(
        HomeShelfData.today(status: card(_status)),
        store,
        const Locale('zh', 'TW'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(HomeShelfCardMenu), findsOneWidget);
    await _menu(tester, _status, left: false, right: false);
    expect(find.text('左移'), findsOneWidget);
    expect(find.text('右移'), findsOneWidget);
    expect(store.writes, 0);
  });

  testWidgets('middle card swaps only with its neighbor and conflicts reload', (
    tester,
  ) async {
    setHomeTestSize(tester, const Size(1500, 900));
    final store = MemoryHomeShelfStore();
    await tester.pumpWidget(
      shelves(
        HomeShelfData.today(
          hangar: card(_hangar),
          status: card(_status),
          rally: card('rally'),
        ),
        store,
        const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    await _menu(tester, _status, left: true, right: true);
    expect(find.text('Move left'), findsOneWidget);
    expect(find.text('Move right'), findsOneWidget);
    await tester.tap(_item(_status, 'right'));
    await tester.pumpAndSettle();
    expect(HomeShelfLayout.decode(store.saved('local')!).cardOrder['today'], [
      _hangar,
      'rally',
      _status,
    ]);
    await _menu(tester, 'rally', left: true, right: true);
    const theirs = HomeShelfLayout(
      cardOrder: {
        'today': [_status, 'rally', _hangar],
      },
    );
    store.externalWrite('local', theirs);
    await tester.tap(_item('rally', 'left'));
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    expect(store.saved('local'), theirs.encode());
    expect(
      tester.getCenter(_card(_status)).dx,
      lessThan(tester.getCenter(_card('rally')).dx),
    );
    expect(
      tester.getCenter(_card('rally')).dx,
      lessThan(tester.getCenter(_card(_hangar)).dx),
    );
  });
}
