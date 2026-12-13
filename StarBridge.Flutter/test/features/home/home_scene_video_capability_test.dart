import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/home/home_scene.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';

Widget _app(HomeSceneVideo video) => MaterialApp(
  theme: buildStarBridgeTheme(
    StyleRegistry().resolve('future-restraint-a', AppearanceMode.dark).tokens,
    const Locale('en'),
  ),
  home: SizedBox.expand(child: video),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HomeVideoCapability.debugResetPlatformCache();
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'videoPlaybackSupported' ? false : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  test('reset lets the platform query again after a cached denial', () async {
    expect(await HomeVideoCapability.platform.supported, isFalse);
    var queries = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('starbridge/window-chrome'),
          (call) async {
            expect(call.method, 'videoPlaybackSupported');
            queries++;
            return true;
          },
        );
    expect(await HomeVideoCapability.platform.supported, isFalse);
    expect(queries, 0);
    HomeVideoCapability.debugResetPlatformCache();
    expect(await HomeVideoCapability.platform.supported, isTrue);
    expect(await HomeVideoCapability.platform.supported, isTrue);
    expect(queries, 1);
  });
  for (final entry in <String, Future<Object?> Function()>{
    'false': () async => false,
    'null': () async => null,
    'non bool': () async => 'true',
    'exception': () => throw StateError('fixture'),
    'PlatformException': () => throw PlatformException(code: 'fixture'),
    'MissingPlugin': () => throw MissingPluginException(),
    'timeout': () => Completer<Object?>().future,
  }.entries) {
    testWidgets('${entry.key} keeps poster and never creates controller', (
      tester,
    ) async {
      var creations = 0;
      await tester.pumpWidget(
        _app(
          HomeSceneVideo(
            capability: HomeVideoCapability(entry.value),
            controllerFactory: (asset) {
              creations++;
              throw StateError('must never construct a player');
            },
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(creations, 0);
      expect(find.byType(VideoPlayer), findsNothing);
      expect(find.byKey(const Key('home-scene-fallback')), findsOneWidget);
      final image = tester.widget<Image>(find.byType(Image));
      expect(
        (image.image as AssetImage).assetName,
        HomeScenes.orisonNight.posterAsset,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('timeout stays denied even after a late true', (tester) async {
    final answer = Completer<Object?>();
    final capability = HomeVideoCapability(
      () => answer.future,
      timeout: const Duration(seconds: 2),
    );
    var creations = 0;
    await tester.pumpWidget(
      _app(
        HomeSceneVideo(
          capability: capability,
          controllerFactory: (_) {
            creations++;
            throw StateError('unexpected player');
          },
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    answer.complete(true);
    await tester.pumpAndSettle();
    expect(await capability.supported, isFalse);
    expect(creations, 0);
  });

  testWidgets('the platform gate leaves no timer behind', (tester) async {
    HomeVideoCapability.debugResetPlatformCache();
    addTearDown(HomeVideoCapability.debugResetPlatformCache);
    expect(HomeVideoCapability.platform.timeout, isNull);
    // A shell test that never answers must not end with a pending timer.
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) => Completer<Object?>().future,
    );
    await tester.pumpWidget(_app(const HomeSceneVideo()));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('supported gate creates the original asset controller', (
    tester,
  ) async {
    var creations = 0;
    // Stay uninitialized to avoid any native platform work in this seam test.
    final controller = _Controller();
    await tester.pumpWidget(
      _app(
        HomeSceneVideo(
          capability: HomeVideoCapability(() async => true),
          controllerFactory: (asset) {
            creations++;
            expect(asset, HomeScenes.orisonNight.videoAsset);
            return controller;
          },
        ),
      ),
    );
    await tester.pump();
    expect(creations, 1);
    expect(controller.initializations, 1);
    await tester.pumpWidget(const SizedBox());
  });

  for (final answer in [false, true]) {
    testWidgets('queries only once across home entries: $answer', (
      tester,
    ) async {
      var queries = 0;
      final capability = HomeVideoCapability(() async {
        queries++;
        return answer;
      });
      for (var visit = 0; visit < 3; visit++) {
        await tester.pumpWidget(
          _app(
            HomeSceneVideo(
              capability: capability,
              controllerFactory: (_) => _Controller(),
            ),
          ),
        );
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
      }
      expect(queries, 1);
    });
  }

  testWidgets('default platform channel is cached across home entries', (
    tester,
  ) async {
    var queries = 0;
    const channel = MethodChannel('starbridge/window-chrome');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'videoPlaybackSupported');
      queries++;
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (var visit = 0; visit < 3; visit++) {
      await tester.pumpWidget(_app(const HomeSceneVideo()));
      await tester.pumpAndSettle();
      expect(find.byType(VideoPlayer), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    expect(queries, 1);
  });

  testWidgets('unsupported scene poster golden', (tester) async {
    await tester.pumpWidget(
      _app(HomeSceneVideo(capability: HomeVideoCapability(() async => false))),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byKey(const Key('home-scene-fallback')),
      matchesGoldenFile('../../../_cx/vg-fallback.png'),
    );
  }, skip: !autoUpdateGoldenFiles);
}

class _Controller extends VideoPlayerController {
  _Controller() : super.asset(HomeScenes.orisonNight.videoAsset);

  int initializations = 0;

  @override
  Future<void> initialize() {
    initializations++;
    return Completer<void>().future;
  }
}
