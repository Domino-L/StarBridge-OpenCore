import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// Tests the exact platform contract already supplied by video_player.
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/home/home_scene.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _VideoPlatform platform;
  setUp(() {
    HomeVideoCapability.debugResetPlatformCache();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('starbridge/window-chrome'),
          (call) async => call.method == 'videoPlaybackSupported' ? true : null,
        );
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('starbridge/window-chrome'),
            null,
          );
    });
    final original = VideoPlayerPlatform.instance;
    platform = _VideoPlatform();
    VideoPlayerPlatform.instance = platform;
    addTearDown(() => VideoPlayerPlatform.instance = original);
  });

  if (const bool.fromEnvironment('STARBRIDGE_HOME_POSTER_ONLY')) {
    for (final scene in HomeScenes.values) {
      testWidgets('${scene.id} poster-only mode never initializes video', (
        tester,
      ) async {
        await tester.pumpWidget(_app(HomeSceneVideo(scene: scene)));
        await tester.pumpAndSettle();
        final image =
            tester.widget<Image>(find.byType(Image)).image as AssetImage;
        expect(image.assetName, scene.posterAsset);
        expect(platform.sources, isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
    return;
  }

  for (final usePoster in [false, true]) {
    testWidgets(
      '${usePoster ? 'poster' : 'video'} uses a centered cover crop',
      (tester) async {
        platform.fail = usePoster;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        for (final (viewport, frame) in const [
          (Size(800, 720), Rect.fromLTWH(-240, 0, 1280, 720)),
          (Size(1280, 600), Rect.fromLTWH(0, -60, 1280, 720)),
        ]) {
          tester.view.physicalSize = viewport;
          await tester.pumpWidget(_app(const HomeSceneVideo()));
          await tester.pumpAndSettle();

          final cover = find.descendant(
            of: find.byType(HomeSceneVideo),
            matching: find.byType(FittedBox),
          );
          expect(tester.getSize(cover), viewport);
          expect(
            tester.getRect(
              find.byWidget(tester.widget<FittedBox>(cover).child!),
            ),
            rectMoreOrLessEquals(frame),
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  for (final scene in HomeScenes.values) {
    testWidgets('${scene.id} initializes only its own muted looping video', (
      tester,
    ) async {
      await tester.pumpWidget(_app(HomeSceneVideo(scene: scene)));
      await tester.pumpAndSettle();
      expect(platform.sources.single.asset, scene.videoAsset);
      expect(platform.calls, contains('loop:true'));
      expect(
        platform.calls.lastIndexOf('volume:0.0'),
        lessThan(platform.calls.lastIndexOf('play')),
      );
      expect(find.byKey(const Key('test-video-view')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(
        () => platform.disposed.future.timeout(const Duration(seconds: 2)),
      );
      expect(platform.calls, contains('dispose'));
    });

    testWidgets('${scene.id} failure keeps its own still fallback', (
      tester,
    ) async {
      platform.fail = true;
      await tester.pumpWidget(_app(HomeSceneVideo(scene: scene)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-scene-fallback')), findsOneWidget);
      final image =
          tester.widget<Image>(find.byType(Image)).image as AssetImage;
      expect(image.assetName, scene.posterAsset);
      expect(platform.sources, hasLength(1));
      expect(platform.calls, isNot(contains('play')));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }

  testWidgets('reduced motion pauses and never restarts in background', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const HomeSceneVideo(scene: HomeScenes.area18Dusk), reduced: true),
    );
    await tester.pumpAndSettle();
    expect(platform.calls, isNot(contains('play')));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(platform.calls, isNot(contains('play')));
    expect(platform.calls, contains('pause'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('background pauses; foreground resumes the same single player', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(const HomeSceneVideo(scene: HomeScenes.area18Dusk)),
    );
    await tester.pumpAndSettle();
    platform.calls.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(platform.calls, contains('pause'));
    platform.calls.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(platform.calls, contains('play'));
    expect(platform.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  // 调度 12-05 性能规则：最小化、藏到托盘、被前台窗口挡住、或被别的页面盖住时
  // 停止播放和解码；回到首页并可见时接着播（同一个播放器，不重新加载）。
  for (final state in [
    AppLifecycleState.hidden, // 最小化 / 藏到托盘
    AppLifecycleState.inactive, // 别的窗口到前台挡住
    AppLifecycleState.paused,
  ]) {
    testWidgets('窗口 ${state.name} 时暂停，回到前台接着播', (tester) async {
      await tester.pumpWidget(
        _app(const HomeSceneVideo(scene: HomeScenes.area18Dusk)),
      );
      await tester.pumpAndSettle();
      expect(platform.calls, contains('play'));
      platform.calls.clear();
      if (state != AppLifecycleState.inactive) {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
      }
      if (state == AppLifecycleState.paused) {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      }
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      // video_player also pauses on its own when the app is paused.
      expect(platform.calls, contains('pause'));
      expect(platform.calls, isNot(contains('play')));
      platform.calls.clear();
      for (final back in [
        if (state == AppLifecycleState.paused) AppLifecycleState.hidden,
        if (state != AppLifecycleState.inactive) AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(back);
      }
      await tester.pump();
      expect(platform.calls, contains('play'));
      expect(platform.calls, isNot(contains('pause')));
      expect(platform.sources, hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }

  testWidgets('别的页面盖在首页上时暂停，返回首页接着播', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      _app(
        const HomeSceneVideo(scene: HomeScenes.area18Dusk),
        navigator: navigator,
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.calls, contains('play'));
    platform.calls.clear();
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Text('其他页面')),
      ),
    );
    await tester.pumpAndSettle();
    expect(platform.calls, ['pause']);
    platform.calls.clear();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(platform.calls, ['play']);
    expect(platform.sources, hasLength(1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('切页过程中（TickerMode 关）暂停，重新可见接着播', (tester) async {
    final enabled = ValueNotifier(true);
    addTearDown(enabled.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (_, on, child) => TickerMode(enabled: on, child: child!),
          child: const HomeSceneVideo(scene: HomeScenes.area18Dusk),
        ),
      ),
    );
    await tester.pumpAndSettle();
    platform.calls.clear();
    enabled.value = false;
    await tester.pump();
    expect(platform.calls, ['pause']);
    platform.calls.clear();
    enabled.value = true;
    await tester.pump();
    expect(platform.calls, ['play']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('藏在托盘里启动时不播放，窗口出现才开始', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
    await tester.pumpWidget(
      _app(const HomeSceneVideo(scene: HomeScenes.area18Dusk)),
    );
    await tester.pumpAndSettle();
    expect(platform.calls, isNot(contains('play')));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(platform.calls.last, 'play');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'missing video and still retain a neutral surface without retrying another scene',
    (tester) async {
      platform.fail = true;
      await tester.pumpWidget(
        _app(
          const HomeSceneVideo(
            scene: HomeScene(
              id: 'synthetic-unavailable',
              videoAsset: 'assets/home-scenes/missing.mp4',
              posterAsset: 'assets/home-scenes/missing.jpg',
              locationKey: 'home.scene.area18',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-scene-fallback')), findsOneWidget);
      expect(platform.sources, hasLength(1));
      expect(find.byType(DecoratedBox), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}

Widget _app(
  Widget scene, {
  bool reduced = false,
  GlobalKey<NavigatorState>? navigator,
}) {
  final tokens = StyleRegistry()
      .resolve('future-restraint-a', AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    navigatorKey: navigator,
    theme: buildStarBridgeTheme(tokens, const Locale('en')),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduced),
      child: SizedBox(width: 800, height: 300, child: scene),
    ),
  );
}

class _VideoPlatform extends VideoPlayerPlatform {
  final sources = <DataSource>[];
  final calls = <String>[];
  final events = <int, StreamController<VideoEvent>>{};
  final disposed = Completer<void>();
  bool fail = false;

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    final id = sources.length;
    sources.add(options.dataSource);
    final stream = events[id] = StreamController<VideoEvent>();
    if (fail) {
      stream.addError(
        PlatformException(
          code: 'fixture-unavailable',
          message: 'Synthetic unavailable video',
        ),
      );
    } else {
      stream.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 11),
          size: const Size(2560, 1440),
        ),
      );
    }
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => events[playerId]!.stream;
  @override
  Future<void> dispose(int playerId) async {
    calls.add('dispose');
    if (!disposed.isCompleted) disposed.complete();
    await events[playerId]!.close();
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async =>
      calls.add('loop:$looping');
  @override
  Future<void> setVolume(int playerId, double volume) async =>
      calls.add('volume:$volume');
  @override
  Future<void> play(int playerId) async => calls.add('play');
  @override
  Future<void> pause(int playerId) async => calls.add('pause');
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> seekTo(int playerId, Duration position) async {}
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(key: Key('test-video-view'), color: Colors.black);
}
