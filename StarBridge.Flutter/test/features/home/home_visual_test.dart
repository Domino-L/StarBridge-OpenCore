import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scene.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../../_support/visual_output_dir.dart';
import '../friends/social_layout_test.dart' show loadFonts;
import 'home_test_fixture.dart';

const _variant = menuOverlayEnabled ? 'menu' : 'default';
const _sizes = [
  (window: Size(2000, 1088), shellWidth: 175.0, inset: 70.0),
  (window: Size(1280, 720), shellWidth: 175.0, inset: 48.0),
  (window: Size(1024, 640), shellWidth: 76.0, inset: 28.0),
];

Image _poster() => Image.asset(
  HomeScenes.orisonNight.posterAsset,
  fit: BoxFit.cover,
  errorBuilder: (_, _, _) => const SizedBox.expand(),
);

bool get _captureRequested =>
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR']?.isNotEmpty ?? false) ||
    const String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR') != '';

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  final directory = Directory(visualOutputDir('home-h1'));
  await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      await directory.create(recursive: true);
      await File('${directory.path}/$name.png').writeAsBytes(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() {
    HomeVideoCapability.debugResetPlatformCache();
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // Production-shell captures use the still fallback; goldens supply their
    // own static scene and never depend on native video playback.
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'videoPlaybackSupported' ? false : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });
  for (final size in _sizes) {
    final window = size.window;
    final label = '${window.width.toInt()}x${window.height.toInt()}';
    final frame = Size(window.width - size.shellWidth, window.height - 50);

    testWidgets('home layout at $label uses viewport and compact shelf rules', (
      tester,
    ) async {
      setHomeTestSize(tester, window);
      final rooms = PartyRoomsModule(TestHomeRooms());
      addTearDown(rooms.dispose);
      await tester.pumpWidget(
        homeTestApp(
          HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            scene: const SizedBox(),
          ),
          frame: frame,
          reduceMotion: true,
        ),
      );
      await tester.pump();
      final hero = homeKey('home-hero');
      expect(tester.getSize(hero), frame);
      final greeting = homeKey('home-greeting');
      expect(
        tester.getTopLeft(greeting).dx - tester.getTopLeft(hero).dx,
        size.inset,
      );
      if (frame.width < 1300) {
        expect(
          tester.widget<Text>(greeting).style!.fontSize,
          frame.width < 1000 ? 26 : 30,
        );
      }
      await tester.tap(homeKey('home-scroll-hint'));
      await tester.pumpAndSettle();
      final tool = homeKey('home-shelf-card-hangar');
      expect(tester.getSize(tool).width, frame.width < 1300 ? 187 : 220);
      final status = homeKey('home-shelf-card-official-status');
      final scale = frame.width < 1300 ? .85 : 1.0;
      expect(tester.getSize(status), Size(300 * scale, 252 * scale));
      expect(tester.getTopLeft(status).dy, lessThan(tester.getTopLeft(tool).dy));
      expect(tester.getTopLeft(tool).dy,
          tester.getTopLeft(homeKey('home-shelf-card-keyBindings')).dy);
      expect(tester.takeException(), isNull);
    });

    for (final section in ['hero', 'tools']) {
      testWidgets('$_variant $label $section golden', (tester) async {
        setHomeTestSize(tester, window);
        final rooms = PartyRoomsModule(TestHomeRooms());
        addTearDown(rooms.dispose);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          homeTestApp(
            RepaintBoundary(
              key: boundary,
              child: HomePage(
                chrome: InMemoryShellChrome(),
                rooms: rooms,
                now: DateTime(2026, 7, 1, 20),
                backdrop: HomeScenes.orisonNight,
                scene: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF132D3B), Color(0xFF27414F)],
                    ),
                  ),
                ),
              ),
            ),
            frame: frame,
            reduceMotion: true,
          ),
        );
        await tester.pump();
        if (section == 'tools') {
          await tester.tap(homeKey('home-scroll-hint'));
        }
        await tester.pumpAndSettle();
        await expectLater(
          find.byKey(boundary),
          matchesGoldenFile('goldens/$_variant/home-$label-$section.png'),
        );
        // The home goldens show private scene artwork and are not exported to
        // the public repository, like the other screenshot baselines.
      }, skip: const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE'));
    }

    testWidgets('capture the production shell and the home shelf at $label', (
      tester,
    ) async {
      setHomeTestSize(tester, window);
      final boundary = GlobalKey();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        preferences: InMemoryAppPreferences(
          initial: AppPreferences.defaults.copyWith(
            motionPreference: MotionPreference.reduce,
          ),
        ),
      );
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: StarBridgeApp(
            composition: composition,
            now: () => DateTime(2026, 7, 1),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(homeKey('home-scroll-hint'), findsOneWidget);
      if (_captureRequested) {
        await _capture(tester, boundary, 'home-$_variant-$label-hero');
      }
      await tester.tap(homeKey('home-scroll-hint'));
      await tester.pumpAndSettle();
      expect(homeKey('home-shelf-tools').hitTestable(), findsOneWidget);
      if (_captureRequested) {
        await _capture(tester, boundary, 'home-$_variant-$label-tools');
      }
    });
  }

  testWidgets('busy lower rows for visual review', (tester) async {
    setHomeTestSize(tester, const Size(1024, 640));
    final rooms = PartyRoomsModule(TestHomeRooms());
    addTearDown(rooms.dispose);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      homeTestApp(
        RepaintBoundary(
          key: boundary,
          child: HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            now: DateTime(2026, 7, 1, 20),
            scene: _poster(),
            additionalShelves: [
              fakeHomeShelf(HomeShelfId.organizations, count: 15, important: 5),
              fakeHomeShelf(HomeShelfId.signs, count: 12),
            ],
          ),
        ),
        reduceMotion: true,
      ),
    );
    await tester.pump();
    await tester.tap(homeKey('home-scroll-hint'));
    await tester.pumpAndSettle();
    expect(homeKey('home-lower-cue'), findsOneWidget);
    if (_captureRequested) {
      await _capture(tester, boundary, 'home-$_variant-1024x640-busy');
    }
  });
}
