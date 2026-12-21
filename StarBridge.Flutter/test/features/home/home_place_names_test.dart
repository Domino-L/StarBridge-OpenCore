import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scene.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
// The video fails on purpose so the still path is what the tests see.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HomeVideoCapability.debugResetPlatformCache();
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // Reach the deliberately failing player before showing the still image.
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'videoPlaybackSupported' ? true : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });
  testWidgets('home background has no place layer and keeps its location', (
    tester,
  ) async {
    final rooms = PartyRoomsModule(_RoomPort());
    addTearDown(rooms.dispose);
    final original = VideoPlayerPlatform.instance;
    VideoPlayerPlatform.instance = _FailingVideo();
    addTearDown(() => VideoPlayerPlatform.instance = original);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(2560, 1440);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const scene = HomeScene(
      id: 'test-scene',
      videoAsset: 'assets/home-scenes/test-missing.mp4',
      posterAsset: 'assets/home-scenes/test-poster.png',
      locationKey: 'home.scene.area18',
    );
    final poster = await _png(tester);
    await tester.pumpWidget(
      _app(
        DefaultAssetBundle(
          bundle: _PosterBundle(scene.posterAsset, Future.value(poster)),
          child: HomePage(
            chrome: InMemoryShellChrome(),
            rooms: rooms,
            scene: const HomeSceneVideo(scene: scene),
          ),
        ),
      ),
    );
    await _settleAsync(tester);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('home-scene-fallback')), findsOneWidget);
    final image = tester.widget<RawImage>(
      find.descendant(
        of: find.byType(HomeSceneVideo),
        matching: find.byType(RawImage),
      ),
    );
    expect(image.image?.width, 16);

    final counts = {
      for (final key in [
        'home-place-word',
        'home-place-line',
        'home-place-foreground',
        'home-hero-location',
      ])
        key: find.byKey(Key(key)).evaluate().length,
    };
    expect(counts, {
      'home-place-word': 0,
      'home-place-line': 0,
      'home-place-foreground': 0,
      'home-hero-location': 1,
    });
    // The status line keeps the app font and its CJK fallback (a replacing
    // DefaultTextStyle dropped them: system font live, tofu in renders).
    final line = tester.element(
      find.descendant(
        of: find.byKey(const Key('home-hero-location')),
        matching: find.byType(RichText),
      ),
    );
    final body = Theme.of(line).textTheme.bodyMedium!;
    final style = DefaultTextStyle.of(line).style;
    expect(style.fontFamily, body.fontFamily);
    expect(style.fontFamilyFallback, body.fontFamilyFallback);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

Widget _app(Widget home) {
  final tokens = StyleRegistry()
      .resolve('future-restraint-a', AppearanceMode.dark)
      .tokens;
  const locale = Locale('zh', 'CN');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: home),
  );
}

final class _RoomPort implements PartyRoomsPort {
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

/// Lets real async work (asset futures, image decoding) finish between frames.
Future<void> _settleAsync(WidgetTester tester) async {
  for (var frame = 0; frame < 6; frame++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

Future<ByteData> _png(WidgetTester tester) async {
  late ByteData png;
  await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 16, 9),
      Paint()..color = Colors.blueGrey,
    );
    final image = await recorder.endRecording().toImage(16, 9);
    png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
  });
  return png;
}

/// Serves one synthetic still; everything else (the asset manifest) as usual.
final class _PosterBundle extends CachingAssetBundle {
  _PosterBundle(this.poster, this.bytes);
  final String poster;
  final Future<ByteData> bytes;
  @override
  Future<ByteData> load(String key) =>
      key == poster ? bytes : rootBundle.load(key);
}

/// A player that never opens, so the scene stays on its still.
final class _FailingVideo extends VideoPlayerPlatform {
  final _events = <int, StreamController<VideoEvent>>{};
  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = _events.length;
    _events[id] = StreamController<VideoEvent>()
      ..addError(
        PlatformException(
          code: 'fixture-unavailable',
          message: 'Synthetic unavailable video',
        ),
      );
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => _events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async => _events[playerId]!.close();
}
