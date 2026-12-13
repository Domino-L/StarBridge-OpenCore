import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scroll_cues.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

// D610: the hint pulses only while Home is in front and has not been scrolled
// down yet in this run.
void main() {
  setUp(() => homeScrolledThisRun.value = false);

  final pulsing = find.byKey(const ValueKey(('home-hint-pulse', 0.0)));

  // Steps through [span] and counts how many pulses started.
  Future<int> pulses(WidgetTester tester, [int seconds = 10]) async {
    var count = 0;
    var showing = false;
    for (var step = 0; step < seconds * 20; step++) {
      await tester.pump(const Duration(milliseconds: 50));
      final now = pulsing.evaluate().isNotEmpty;
      if (now && !showing) count++;
      showing = now;
    }
    return count;
  }

  Widget app(Widget home) => MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(
      StyleRegistry().resolve('future-restraint-a', AppearanceMode.dark).tokens,
      const Locale('zh', 'CN'),
    ),
    home: Scaffold(body: home),
  );

  Widget page(PartyRoomsModule rooms) => app(
    HomePage(
      chrome: InMemoryShellChrome(),
      rooms: rooms,
      scene: const ColoredBox(color: Colors.black),
    ),
  );

  PartyRoomsModule createRooms() {
    final rooms = PartyRoomsModule(_NoRooms());
    addTearDown(rooms.dispose);
    return rooms;
  }

  testWidgets('rests in the background and pulses again in front', (
    tester,
  ) async {
    final rooms = createRooms();
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pumpWidget(page(rooms));
    expect(await pulses(tester), 3);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(await pulses(tester), 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(await pulses(tester), 3);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rests under another page', (tester) async {
    await tester.pumpWidget(page(createRooms()));
    await tester.pump();
    Navigator.of(tester.element(find.byType(HomePage))).push(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(await pulses(tester), 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('rests under a root dialog above the shell navigator', (
    tester,
  ) async {
    final rooms = createRooms();
    await tester.pumpWidget(
      app(
        Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => HomePage(
              chrome: InMemoryShellChrome(),
              rooms: rooms,
              scene: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Open it in the middle of a pulse.
    await tester.pump(const Duration(milliseconds: 2200));
    expect(pulsing, findsOneWidget);
    showDialog<void>(
      context: tester.element(find.byType(HomePage)),
      builder: (_) => const SizedBox.expand(),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(pulsing, findsNothing);
    expect(await pulses(tester), 0);
    Navigator.of(
      tester.element(find.byType(HomePage)),
      rootNavigator: true,
    ).pop();
    await tester.pump(const Duration(seconds: 1));
    expect(await pulses(tester), greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after one scroll down it stays put, also on a new Home', (
    tester,
  ) async {
    final rooms = createRooms();
    await tester.pumpWidget(page(rooms));
    await tester.pump();
    await tester.drag(
      find.byKey(const Key('home-page-scroll')),
      const Offset(0, -80),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.drag(
      find.byKey(const Key('home-page-scroll')),
      const Offset(0, 400),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(await pulses(tester), 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(rooms));
    expect(await pulses(tester), 0);
    await tester.pumpWidget(const SizedBox());
  });
}

final class _NoRooms implements PartyRoomsPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<RoomReadResult> read() async => RoomReadResult(
    RoomReadState.ready,
    directory: RoomDirectory(rooms: const [], serverTime: DateTime.utc(2026)),
  );

  @override
  Future<void> close() async {}
}
