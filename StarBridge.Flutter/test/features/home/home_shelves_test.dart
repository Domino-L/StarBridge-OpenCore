import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/home/home_shelf_preferences.dart';
import 'package:starbridge_flutter/features/home/home_shelf_section.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import 'home_test_fixture.dart';

void main() {
  testWidgets('move, hide, restore and remember each account separately', (
    tester,
  ) async {
    final store = MemoryHomeShelfStore();
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    ManualPresenceSnapshot session(String account, [int generation = 1]) =>
        ManualPresenceSnapshot(scope: (generation, 'test', 'test', account));
    final source = ValueNotifier(session('account-a'));
    final presence = ManualPresenceController(source: source);
    addTearDown(source.dispose);
    addTearDown(presence.dispose);
    final chrome = InMemoryShellChrome();
    final shelves = [
      fakeHomeShelf(HomeShelfId.today, count: 0),
      fakeHomeShelf(HomeShelfId.social, count: 0),
    ];
    Widget app() => homeTestApp(
      HomePage(
        chrome: chrome,
        rooms: rooms,
        presence: presence,
        scene: const ColoredBox(color: Colors.black),
        additionalShelves: shelves,
        shelfStore: store,
      ),
      reduceMotion: true,
    );
    Future<void> enterShelves() async {
      await tester.tap(homeKey('home-scroll-hint'));
      await tester.pumpAndSettle();
    }

    Future<void> menu(String shelf) async {
      await tester.tap(homeKey('home-shelf-menu-$shelf'));
      await tester.pumpAndSettle();
    }

    bool enabled(HomeShelfAction action) => tester
        .widgetList<PopupMenuItem<HomeShelfAction>>(
          find.byType(PopupMenuItem<HomeShelfAction>),
        )
        .singleWhere((item) => item.value == action)
        .enabled;
    Future<void> choose(String label) async {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    double y(String shelf) =>
        tester.getTopLeft(homeKey('home-shelf-$shelf')).dy;

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await enterShelves();
    expect(y('today'), lessThan(y('tools')));
    await menu('today');
    expect(enabled(HomeShelfAction.up), isFalse);
    await choose('下移一排');
    expect(y('tools'), lessThan(y('today')));
    await menu('social');
    expect(enabled(HomeShelfAction.down), isFalse);
    await choose('上移一排');
    expect(y('social'), lessThan(y('today')));
    await menu('social');
    await choose('隐藏这一排');
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(
      tester.getTopLeft(homeKey('home-shelves-hidden')).dy,
      greaterThan(y('today')),
    );

    source.value = session('account-b');
    await tester.pumpAndSettle();
    expect(homeKey('home-shelves-hidden'), findsNothing);
    expect(y('today'), lessThan(y('tools')));
    expect(y('tools'), lessThan(y('social')));
    await menu('tools');
    await choose('隐藏这一排');
    source.value = session('account-a', 3);
    await tester.pumpAndSettle();
    expect(homeKey('home-shelf-tools'), findsOneWidget);
    expect(homeKey('home-shelf-social'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await enterShelves();
    expect(y('tools'), lessThan(y('today')));
    expect(homeKey('home-shelf-social'), findsNothing);
    await choose('显示');
    expect(y('tools'), lessThan(y('social')));
    expect(y('social'), lessThan(y('today')));
    expect(homeKey('home-shelves-hidden'), findsNothing);
  });

  testWidgets('a saved layout that cannot be read is never overwritten', (
    tester,
  ) async {
    final store = MemoryHomeShelfStore();
    const saved = HomeShelfLayout(hidden: {HomeShelfId.social});
    store.seed('account-a', saved);
    final before = store.saved('account-a');
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    final chrome = InMemoryShellChrome();
    Widget app() => homeTestApp(
      HomePage(
        chrome: chrome,
        rooms: rooms,
        shelfOwner: 'account-a',
        scene: const ColoredBox(color: Colors.black),
        additionalShelves: [fakeHomeShelf(HomeShelfId.social, count: 0)],
        shelfStore: store,
      ),
      reduceMotion: true,
    );

    store.readError = const FileSystemException('locked');
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    // Defaults are shown, the notice explains why, and nothing can be arranged.
    expect(homeKey('home-shelf-social'), findsOneWidget);
    expect(homeKey('home-shelves-layout-notice'), findsOneWidget);
    await tester.tap(homeKey('home-shelf-menu-social'));
    await tester.pumpAndSettle();
    final items = tester.widgetList<PopupMenuItem<HomeShelfAction>>(
      find.byType(PopupMenuItem<HomeShelfAction>),
    );
    expect(items.every((item) => !item.enabled), isTrue);
    await tester.tap(find.text('隐藏这一排'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(store.writes, 0);
    expect(store.saved('account-a'), before);

    // Once the file reads again, the saved layout comes back untouched.
    store.readError = null;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(homeKey('home-shelves-layout-notice'), findsNothing);
  });

  testWidgets('a damaged layout file starts over and can be arranged', (
    tester,
  ) async {
    final store = MemoryHomeShelfStore()
      ..readError = const FormatException('damaged');
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    await tester.pumpWidget(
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
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    expect(homeKey('home-shelves-layout-notice'), findsNothing);
    await tester.tap(homeKey('home-shelf-menu-social'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏这一排'));
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    expect(homeKey('home-shelf-social'), findsNothing);
  });

  testWidgets('a file that becomes whole before the first change is kept', (
    tester,
  ) async {
    final store = MemoryHomeShelfStore()
      ..readError = const FormatException('half written');
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          shelfOwner: 'account-a',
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
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();

    // Meanwhile the file is completed with a custom order and a hidden row.
    final restored = const HomeShelfLayout()
        .swap(HomeShelfId.today, HomeShelfId.social)
        .hide(HomeShelfId.tools);
    store
      ..readError = null
      ..seed('account-a', restored);
    final before = store.saved('account-a');
    await tester.tap(homeKey('home-shelf-menu-today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏这一排'));
    await tester.pumpAndSettle();

    expect(store.writes, 0);
    expect(store.saved('account-a'), before);
    expect(homeKey('home-shelf-tools'), findsNothing);
    expect(homeKey('home-shelf-today'), findsOneWidget);
    expect(
      tester.getTopLeft(homeKey('home-shelf-social')).dy,
      lessThan(tester.getTopLeft(homeKey('home-shelf-today')).dy),
    );
  });

  testWidgets('a layout saved elsewhere meanwhile is kept, not overwritten', (
    tester,
  ) async {
    final store = MemoryHomeShelfStore()
      ..seed('account-a', const HomeShelfLayout());
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          shelfOwner: 'account-a',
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
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();

    const theirs = HomeShelfLayout(hidden: {HomeShelfId.social});
    store.externalWrite('account-a', theirs);
    await tester.tap(homeKey('home-shelf-menu-today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏这一排'));
    await tester.pumpAndSettle();

    expect(store.writes, 0);
    expect(store.saved('account-a'), theirs.encode());
    expect(homeKey('home-shelf-today'), findsOneWidget);
    expect(homeKey('home-shelf-social'), findsNothing);
    expect(homeKey('home-shelves-layout-notice'), findsNothing);

    // After that re-read, the next change is saved normally.
    await tester.tap(homeKey('home-shelf-menu-today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏这一排'));
    await tester.pumpAndSettle();
    expect(store.writes, 1);
    expect(homeKey('home-shelf-today'), findsNothing);
  });

  test('show keeps rows a provider left out hidden', () {
    const layout = HomeShelfLayout(
      hidden: {HomeShelfId.tools, HomeShelfId.signs},
    );
    expect(layout.show([HomeShelfId.tools]).hidden, {HomeShelfId.signs});
  });

  testWidgets('caps cards and borders, counts all, and displays empty rows', (
    tester,
  ) async {
    var all = 0;
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          scene: const SizedBox(),
          additionalShelves: [
            fakeHomeShelf(
              HomeShelfId.organizations,
              count: 15,
              important: 5,
              onAll: () => all++,
            ),
            fakeHomeShelf(HomeShelfId.social, count: 0),
          ],
        ),
        reduceMotion: true,
      ),
    );
    await tester.pump();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    final org = homeKey('home-shelf-organizations');
    expect(
      find.descendant(
        of: org,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Material &&
              (widget.key?.toString().contains(
                    'home-shelf-card-organizations-',
                  ) ??
                  false),
        ),
      ),
      findsNWidgets(12),
    );
    expect(homeKey('home-shelf-highlight'), findsNWidgets(3));
    expect(find.text('5 件有事'), findsOneWidget);
    expect(find.textContaining('一共 15 件'), findsOneWidget);
    expect(homeKey('home-shelf-card-organizations-10'), findsOneWidget);
    expect(homeKey('home-shelf-card-organizations-9'), findsNothing);
    final empty = find.text('好友都不在线');
    expect(empty, findsOneWidget);
    expect(tester.widget<Text>(empty).maxLines, 1);
    expect(homeKey('home-carousel-social'), findsNothing);
    await tester.tap(find.descendant(of: org, matching: find.text('全部 ›')));
    expect(all, 1);
  });

  test('Updates defaults to hangar, status, then an active rally', () {
    HomeShelfCard card(String id) => HomeShelfCard(
      id: id,
      builder: (_) => const SizedBox(),
      important: id == 'rally',
    );
    final status = card('official-status');
    final rally = card('rally'), hangar = card('executive-hangar');
    HomeShelfData today([HomeShelfCard? call]) => HomeShelfData.today(
      status: status,
      rally: call,
      hangar: hangar,
      onOpenAll: () {},
    );
    expect(today(rally).previewCards, [hangar, status, rally]);
    expect(today().previewCards, [hangar, status]);
  });

  testWidgets('eight tool cards open the existing destinations and room form', (
    tester,
  ) async {
    final port = TestHomeRooms();
    final rooms = PartyRoomsModule(port);
    addTearDown(rooms.dispose);
    final paths = <String>[];
    await tester.pumpWidget(
      homeTestApp(
        HomePage(
          chrome: InMemoryShellChrome(),
          rooms: rooms,
          scene: const SizedBox(),
        ),
        reduceMotion: true,
        onOpen: paths.add,
      ),
    );
    await tester.pump();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    expect(port.reads, 0);
    const destinations = [
      ('hangar', '/tools/exec-hangar'),
      ('missions', '/tools/missions'),
      ('blueprints', '/tools/blueprints'),
      ('keyBindings', '/tools/key-bindings'),
      ('marketplace', '/marketplace'),
      ('room', null),
      ('overlay', '/overlay'),
      ('records', '/settings/account'),
    ];
    final cards = find.descendant(
      of: homeKey('home-carousel-tools'),
      matching: find.byWidgetPredicate(
        (widget) => widget is Material && widget.key is ValueKey<String>,
      ),
    );
    expect(
      tester.widgetList(cards).map((w) => (w.key! as ValueKey<String>).value),
      destinations.map((item) => 'home-shelf-card-${item.$1}'),
    );
    final scroll = homeScroll(tester, 'home-carousel-tools', Axis.horizontal);
    for (var i = 0; i < destinations.length; i++) {
      final (id, route) = destinations[i];
      scroll.position.jumpTo(
        (i * 204.0 - 50).clamp(0, scroll.position.maxScrollExtent),
      );
      await tester.pumpAndSettle();
      await tester.tap(homeKey('home-shelf-card-$id'));
      await tester.pumpAndSettle();
      if (route == null) {
        expect(homeKey('room-choose-tags'), findsOneWidget);
        expect(port.reads, 1);
        Navigator.of(tester.element(homeKey('room-choose-tags'))).pop();
        await tester.pumpAndSettle();
      } else {
        expect(paths.last, route);
      }
    }
    await tester.tap(find.text('工具页 ›'));
    expect(paths.last, '/tools');
  });
}
