import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/game_telemetry_route.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_copy.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/home/home_feature.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import '../home/home_test_fixture.dart';

class _Port implements GameTelemetryPort {
  @override
  final readings = ValueNotifier<GameTelemetryReadings?>(null);
  @override
  final trend = TelemetryTrend();
  @override
  Future<void> setReadingsVisible(bool value) async {}

  final notifier = ValueNotifier<GameTelemetryState>(const GameTelemetryState());
  int dismissals = 0;

  @override
  ValueListenable<GameTelemetryState> get state => notifier;

  @override
  Future<void> dismissHomeNotice() async {
    dismissals++;
  }

  @override
  Future<void> setAchievementsByTelemetry(bool value) => throw UnsupportedError('unexpected');

  @override
  Future<void> setInGameHint(bool value) => throw UnsupportedError('unexpected');
}

void main() {
  const visible = GameTelemetryState(showHomeNotice: true);
  final notice = homeKey('home-telemetry-notice');
  late _Port port;

  setUp(() {
    port = _Port();
    addTearDown(port.notifier.dispose);
    HomeVideoCapability.debugResetPlatformCache();
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'videoPlaybackSupported' ? false : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(HomeVideoCapability.debugResetPlatformCache);
  });

  Future<void> openHome(
    WidgetTester tester,
    GameTelemetryPort? telemetry, {
    Locale locale = const Locale('zh', 'CN'),
    ValueChanged<String>? onOpen,
    bool navigation = true,
  }) async {
    setHomeTestSize(tester, const Size(1600, 900));
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    final feature = createHomeFeature(
      rooms,
      InMemoryShellChrome(),
      telemetry: telemetry,
    );
    final app = homeTestApp(
      Builder(builder: feature.buildDestination),
      reduceMotion: true,
      locale: locale,
      onOpen: onOpen,
    ) as MaterialApp;
    await tester.pumpWidget(
      navigation
          ? app
          : MaterialApp(
              theme: app.theme,
              locale: app.locale,
              supportedLocales: app.supportedLocales,
              localizationsDelegates: app.localizationsDelegates,
              home: Scaffold(
                body: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(1600, 900),
                    disableAnimations: true,
                  ),
                  child: Builder(builder: feature.buildDestination),
                ),
              ),
            ),
    );
    await tester.pumpAndSettle();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
  }

  testWidgets('no port leaves the slot empty', (tester) async {
    await openHome(tester, null);
    expect(tester.widget<HomePage>(find.byType(HomePage)).notice, isNull);
    expect(notice, findsNothing);
  });

  testWidgets('no destination action leaves the slot empty', (tester) async {
    port.notifier.value = visible;
    await openHome(tester, port, navigation: false);
    expect(tester.widget<HomePage>(find.byType(HomePage)).notice, isNull);
    expect(notice, findsNothing);
  });

  testWidgets('only Host state hides the notice after dismissal', (tester) async {
    final routes = <String>[];
    await openHome(tester, port, onOpen: routes.add);
    expect(notice, findsNothing);
    port.notifier.value = visible;
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
    await tester.tap(find.text('查看开启方法'));
    await tester.pumpAndSettle();
    expect(routes, [gameTelemetrySettingsRoute]);
    await tester.tap(find.bySemanticsLabel('关闭，不再提示'));
    await tester.pumpAndSettle();
    expect(port.dismissals, 1);
    expect(notice, findsOneWidget);
    port.notifier.value = const GameTelemetryState();
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(tester.widget<HomePage>(find.byType(HomePage)).notice, isNull);
  });

  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en', 'US'),
  ]) {
    testWidgets('home notice copy and close label in $locale', (tester) async {
      port.notifier.value = visible;
      await openHome(tester, port, locale: locale, onOpen: (_) {});
      final copy = GameTelemetryCopy.of(locale);
      expect(notice, findsOneWidget);
      expect(find.text(copy.homeTitle), findsOneWidget);
      expect(find.text(copy.homeBody), findsOneWidget);
      expect(find.text(copy.showHow), findsOneWidget);
      expect(find.bySemanticsLabel(copy.close), findsOneWidget);
    });
  }
}
