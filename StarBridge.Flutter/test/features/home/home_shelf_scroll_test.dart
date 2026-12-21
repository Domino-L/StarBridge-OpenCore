import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scroll_cues.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import 'home_test_fixture.dart';

const _carousel = 'home-carousel-organizations';
const _page = 'home-page-scroll';
const _next = 'home-shelf-next';
const _previous = 'home-shelf-previous';

List<HomeShelfData> _rows({VoidCallback? card, VoidCallback? button}) => [
  fakeHomeShelf(HomeShelfId.organizations, onCard: card, onButton: button),
  fakeHomeShelf(HomeShelfId.social, count: 2),
  fakeHomeShelf(HomeShelfId.trade, count: 2),
];

Future<({ScrollPosition page, ScrollPosition shelf})> _mount(
  WidgetTester tester, {
  bool reduceMotion = false,
  ValueNotifier<bool>? game,
  VoidCallback? card,
  VoidCallback? button,
}) async {
  setHomeTestSize(tester, const Size(800, 480));
  final rooms = PartyRoomsModule(TestHomeRooms());
  addTearDown(rooms.dispose);
  await tester.pumpWidget(
    homeTestApp(
      HomePage(
        chrome: InMemoryShellChrome(),
        rooms: rooms,
        scene: const SizedBox(),
        additionalShelves: _rows(card: card, button: button),
        gameInForeground: game,
      ),
      reduceMotion: reduceMotion,
    ),
  );
  await tester.pump();
  final page = homeScroll(tester, _page, Axis.vertical).position;
  page.jumpTo(1);
  await tester.pump();
  await tester.ensureVisible(homeKey(_carousel));
  await tester.pumpAndSettle();
  return (
    page: page,
    shelf: homeScroll(tester, _carousel, Axis.horizontal).position,
  );
}

Finder _inside(String key) =>
    find.descendant(of: homeKey(_carousel), matching: homeKey(key));

Future<void> _wheel(WidgetTester tester, Offset delta) =>
    tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: tester.getCenter(homeKey(_carousel)),
        scrollDelta: delta,
      ),
    );

Future<TestGesture> _mouse(WidgetTester tester, Finder at) =>
    tester.startGesture(tester.getCenter(at), kind: PointerDeviceKind.mouse);

void main() {
  // The scroll hint rests once Home was scrolled in this run (D610).
  setUp(() => homeScrolledThisRun.value = false);

  testWidgets(
    'arrows travel two cards and disappear at their respective ends',
    (tester) async {
      final positions = await _mount(tester);
      final shelf = positions.shelf;
      expect(_inside(_previous), findsNothing);
      expect(_inside(_next), findsOneWidget);
      await tester.tap(_inside(_next));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(shelf.pixels, inExclusiveRange(0, 408));
      await tester.pumpAndSettle();
      expect(shelf.pixels, closeTo(408, .01));
      expect(_inside(_previous), findsOneWidget);
      for (
        var step = 0;
        step < 6 && _inside(_next).evaluate().isNotEmpty;
        step++
      ) {
        await tester.tap(_inside(_next));
        await tester.pumpAndSettle();
      }
      expect(shelf.pixels, shelf.maxScrollExtent);
      expect(_inside(_next), findsNothing);
      await tester.tap(_inside(_previous));
      await tester.pumpAndSettle();
      expect(shelf.pixels, closeTo(shelf.maxScrollExtent - 408, .01));
    },
  );

  testWidgets(
    'vertical wheel scrolls the page and reduced motion arrows jump',
    (tester) async {
      final positions = await _mount(tester, reduceMotion: true);
      final before = positions.page.pixels;
      await _wheel(tester, const Offset(0, 44));
      await tester.pump();
      expect(positions.page.pixels, greaterThan(before));
      expect(positions.shelf.pixels, 0);
      await tester.tap(_inside(_next));
      await tester.pump();
      expect(positions.shelf.pixels, closeTo(408, .01));
      expect(homeKey('home-position-rail'), findsOneWidget);
      expect(homeKey('home-lower-cue'), findsOneWidget);
      positions.page.jumpTo(positions.page.maxScrollExtent);
      await tester.pump();
      expect(homeKey('home-lower-cue'), findsNothing);
      expect(homeKey('home-position-rail'), findsOneWidget);
    },
  );

  testWidgets('Shift wheel and horizontal trackpad use the shelf, with coast', (
    tester,
  ) async {
    final positions = await _mount(tester);
    final vertical = positions.page.pixels;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await _wheel(tester, const Offset(0, 60));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(positions.shelf.pixels, 60);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.pumpAndSettle();
    expect(positions.shelf.pixels, greaterThan(60));
    final afterWheel = positions.shelf.pixels;
    final trackpad = await tester.startGesture(
      tester.getCenter(homeKey(_carousel)),
      kind: PointerDeviceKind.trackpad,
    );
    await trackpad.moveBy(
      const Offset(-26, 0),
      timeStamp: const Duration(milliseconds: 20),
    );
    await trackpad.moveBy(
      const Offset(-36, 0),
      timeStamp: const Duration(milliseconds: 40),
    );
    await trackpad.up(timeStamp: const Duration(milliseconds: 45));
    await tester.pumpAndSettle();
    expect(positions.shelf.pixels, greaterThan(afterWheel + 62));
    expect(positions.page.pixels, vertical);
  });

  testWidgets(
    'three pixels clicks; a drag cancels both cards and inner buttons',
    (tester) async {
      var clicks = 0, buttons = 0;
      final positions = await _mount(
        tester,
        card: () => clicks++,
        button: () => buttons++,
      );
      final card = homeKey('home-shelf-card-organizations-0');
      final button = homeKey('organizations-button-1');
      var mouse = await _mouse(tester, card);
      await mouse.moveBy(const Offset(-3, 0));
      await mouse.up();
      expect(clicks, 1);
      expect(positions.shelf.pixels, 0);
      mouse = await _mouse(tester, button);
      await mouse.moveBy(
        const Offset(-7, 0),
        timeStamp: const Duration(milliseconds: 14),
      );
      await mouse.up(timeStamp: const Duration(milliseconds: 22));
      expect(buttons, 0);
      expect(clicks, 1);
      await tester.pumpAndSettle();
      mouse = await _mouse(tester, homeKey('home-shelf-card-organizations-2'));
      await mouse.moveBy(
        const Offset(-45, 0),
        timeStamp: const Duration(milliseconds: 20),
      );
      await mouse.up(timeStamp: const Duration(milliseconds: 30));
      expect(clicks, 1);
      await tester.pumpAndSettle();
    },
  );

  testWidgets('mouse coast is unsnapped, and the next press interrupts it', (
    tester,
  ) async {
    final positions = await _mount(tester);
    var mouse = await _mouse(
      tester,
      homeKey('home-shelf-card-organizations-1'),
    );
    for (var i = 1; i <= 4; i++) {
      await mouse.moveBy(
        const Offset(-22, 0),
        timeStamp: Duration(milliseconds: i * 16),
      );
    }
    final held = positions.shelf.pixels;
    await mouse.up(timeStamp: const Duration(milliseconds: 68));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final coasting = positions.shelf.pixels;
    expect(coasting, greaterThan(held));
    mouse = await _mouse(tester, homeKey(_carousel));
    await tester.pump(const Duration(milliseconds: 400));
    expect(positions.shelf.pixels, closeTo(coasting, .01));
    await mouse.moveBy(
      const Offset(-20, 0),
      timeStamp: const Duration(milliseconds: 450),
    );
    expect(positions.shelf.pixels, greaterThan(coasting));
    await mouse.up(timeStamp: const Duration(milliseconds: 510));
    await tester.pumpAndSettle();
    expect(positions.shelf.pixels % 204, isNot(closeTo(0, .01)));
  });

  testWidgets('mouse stops at both ends without overshoot or rebound', (
    tester,
  ) async {
    final positions = await _mount(tester);
    for (final forward in [false, true]) {
      final boundary = forward ? positions.shelf.maxScrollExtent : 0.0;
      positions.shelf.jumpTo(forward ? boundary - 18 : 18);
      await tester.pump();
      final mouse = await _mouse(tester, homeKey(_carousel));
      final delta = Offset(forward ? -85 : 85, 0);
      await mouse.moveBy(delta, timeStamp: const Duration(milliseconds: 24));
      await mouse.moveBy(delta, timeStamp: const Duration(milliseconds: 40));
      expect(positions.shelf.pixels, boundary);
      await mouse.up(timeStamp: const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
      expect(positions.shelf.pixels, boundary);
    }
  });

  testWidgets(
    'a new priority card leads at the start and preserves a scrolled card',
    (tester) async {
      setHomeTestSize(tester, const Size(800, 480));
      final rooms = PartyRoomsModule(TestHomeRooms());
      addTearDown(rooms.dispose);
      final source = ValueNotifier<List<HomeShelfData>>(_rows());
      addTearDown(source.dispose);
      await tester.pumpWidget(
        homeTestApp(
          HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            scene: const SizedBox(),
            shelfContributions: source,
          ),
        ),
      );
      await tester.pump();
      final page = homeScroll(tester, _page, Axis.vertical).position;
      page.jumpTo(1);
      await tester.pump();
      await tester.ensureVisible(homeKey(_carousel));
      await tester.pumpAndSettle();
      final shelf = homeScroll(tester, _carousel, Axis.horizontal).position;
      void prepend(String id) {
        final old = source.value.first;
        source.value = [
          HomeShelfData(
            id: old.id,
            cards: [
              HomeShelfCard(id: id, important: true, builder: (_) => Text(id)),
              ...old.cards,
            ],
            onOpenAll: old.onOpenAll,
          ),
          ...source.value.skip(1),
        ];
      }

      prepend('priority-1');
      await tester.pump();
      expect(shelf.pixels, 0);
      final fresh = homeKey('home-shelf-card-priority-1');
      expect(
        find.ancestor(of: fresh, matching: find.byType(Opacity)),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(fresh).dx,
        tester.getTopLeft(homeKey(_carousel)).dx,
      );
      await tester.pumpAndSettle();
      shelf.jumpTo(450);
      await tester.pump();
      final anchor = homeKey('home-shelf-card-organizations-1');
      final left = tester.getTopLeft(anchor).dx;
      prepend('priority-2');
      await tester.pumpAndSettle();
      expect(shelf.pixels, closeTo(654, .01));
      expect(tester.getTopLeft(anchor).dx, closeTo(left, .01));
    },
  );

  for (final reduced in [true, false]) {
    final condition = reduced ? 'reduced motion' : 'game in foreground';
    testWidgets('mouse stops immediately on release with $condition', (
      tester,
    ) async {
      final game = ValueNotifier(!reduced);
      addTearDown(game.dispose);
      final positions = await _mount(tester, reduceMotion: reduced, game: game);
      final mouse = await _mouse(tester, homeKey(_carousel));
      await mouse.moveBy(
        const Offset(-37, 0),
        timeStamp: const Duration(milliseconds: 20),
      );
      await mouse.moveBy(
        const Offset(-37, 0),
        timeStamp: const Duration(milliseconds: 40),
      );
      final offset = positions.shelf.pixels;
      expect(offset, greaterThan(0));
      await mouse.up(timeStamp: const Duration(milliseconds: 44));
      await tester.pump(const Duration(milliseconds: 500));
      expect(positions.shelf.pixels, offset);
      await tester.tap(_inside(_next));
      await tester.pump();
      expect(positions.shelf.pixels, closeTo(offset + 408, .01));
    });
  }

  testWidgets(
    'the hint pulses after two seconds and is still after scrolling',
    (tester) async {
      final rooms = PartyRoomsModule(TestHomeRooms());
      addTearDown(rooms.dispose);
      final game = ValueNotifier(false);
      addTearDown(game.dispose);
      final page = HomePage(
        chrome: InMemoryShellChrome(),
        rooms: rooms,
        scene: const SizedBox(),
        gameInForeground: game,
      );
      final pulse = find.byKey(const ValueKey(('home-hint-pulse', 0.0)));
      await tester.pumpWidget(homeTestApp(page));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1900));
      expect(pulse, findsNothing);
      await tester.pump(const Duration(milliseconds: 200));
      expect(pulse, findsOneWidget);
      game.value = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(pulse, findsNothing);
      game.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2100));
      expect(pulse, findsOneWidget);
      final scroll = homeScroll(tester, _page, Axis.vertical).position;
      scroll.jumpTo(12);
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(pulse, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(homeTestApp(page, reduceMotion: true));
      await tester.pump(const Duration(seconds: 3));
      expect(pulse, findsNothing);
    },
  );

  testWidgets('the hint pulse follows hint-v2: wide V, two Vs 8 px apart', (
    tester,
  ) async {
    await tester.pumpWidget(
      homeTestApp(
        Center(child: HomeScrollHint(still: false, onPressed: () {})),
      ),
    );
    final first = find.byKey(const ValueKey(('home-hint-pulse', 0.0)));
    final second = find.byKey(const ValueKey(('home-hint-pulse', .24)));
    for (var i = 0; i < 21; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(first, findsOneWidget);
    expect(second, findsNothing);
    expect(tester.getSize(first), const Size(25, 9));
    await tester.pump(const Duration(milliseconds: 300));
    expect(second, findsOneWidget);
    expect(
      tester.getTopLeft(second).dy - tester.getTopLeft(first).dy,
      closeTo(8, .01),
    );
    await tester.pump(const Duration(milliseconds: 800));
    expect(first, findsNothing);
    expect(second, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
