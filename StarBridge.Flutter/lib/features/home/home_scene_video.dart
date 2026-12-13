import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../design_system/styles/home_scene_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_scene.dart';

/// A process-cached, fail-closed gate, injectable without creating a player.
class HomeVideoCapability {
  HomeVideoCapability(this.query, {this.timeout});

  final Future<Object?> Function() query;

  /// Optional bound for injected queries. The platform query has none: the
  /// engine always answers a channel call (a missing handler fails at once),
  /// and a pending timer would outlive every widget test that builds home.
  final Duration? timeout;
  Future<bool>? _cached;
  static final platform = HomeVideoCapability(
    () =>
        const MethodChannel('starbridge/window-chrome')
            .invokeMethod<Object?>('videoPlaybackSupported'),
  );

  @visibleForTesting
  static void debugResetPlatformCache() {
    platform._cached = null;
  }

  Future<bool> get supported => _cached ??= _read();

  Future<bool> _read() async {
    try {
      final pending = Future<Object?>.sync(query);
      final limit = timeout;
      final result = limit == null
          ? await pending
          : await pending.timeout(limit);
      return result is bool && result;
    } on Object {
      return false;
    }
  }
}

class HomeSceneVideo extends StatefulWidget {
  const HomeSceneVideo({
    this.scene = HomeScenes.orisonNight,
    this.capability,
    this.controllerFactory,
    super.key,
  });

  final HomeScene scene;
  final HomeVideoCapability? capability;
  final VideoPlayerController Function(String asset)? controllerFactory;

  @override
  State<HomeSceneVideo> createState() => _HomeSceneVideoState();
}

class _HomeSceneVideoState extends State<HomeSceneVideo>
    with WidgetsBindingObserver {
  // Local diagnostic build only: isolate native video from ordinary images.
  static const _posterOnly = bool.fromEnvironment(
    'STARBRIDGE_HOME_POSTER_ONLY',
  );
  VideoPlayerController? _controller;
  bool _failed = false;
  bool _reduceMotion = false;
  bool _foreground = true;
  bool _onScreen = true;
  bool? _playing;

  /// Performance rule (调度 12-05): the scene plays and decodes only while
  /// the home page is on screen and the window is in front. Minimized, hidden
  /// to the tray, behind the window that took the foreground (the window is
  /// then inactive), or under another page, it pauses; back on home and in
  /// front, it carries on from where it stopped.
  bool get _shouldPlay => !_reduceMotion && _foreground && _onScreen;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    // Started hidden in the tray: wait for the window before playing.
    _foreground = state == null || state == AppLifecycleState.resumed;
    if (!_posterOnly) unawaited(_initialize());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        context.tokens.motion.surfaceEnter == Duration.zero;
    // Another page pushed over home, or home leaving in a page switch.
    _onScreen =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    _apply();
  }

  void _apply() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final play = _shouldPlay;
    if (_playing == play) return;
    _playing = play;
    unawaited(play ? controller.play() : controller.pause());
  }

  Future<void> _initialize() async {
    final supported =
        await (widget.capability ?? HomeVideoCapability.platform).supported;
    if (!mounted) return;
    if (!supported) {
      setState(() => _failed = true);
      return;
    }
    final controller =
        widget.controllerFactory?.call(widget.scene.videoAsset) ??
        VideoPlayerController.asset(widget.scene.videoAsset);
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted) return;
      await controller.setLooping(true);
      if (!mounted) return;
      await controller.setVolume(0);
      if (!mounted) return;
      _apply();
      if (mounted) setState(() {});
    } on Object {
      if (!mounted) return;
      await controller.dispose();
      if (identical(_controller, controller)) _controller = null;
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _apply();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_controller?.dispose());
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_posterOnly ||
        _failed ||
        controller == null ||
        !controller.value.isInitialized) {
      return _HomeSceneFallback(scene: widget.scene);
    }
    return ColoredBox(
      color: HomeScenePalette.base,
      child: SizedBox.expand(
        child: _HomeSceneCover(child: VideoPlayer(controller)),
      ),
    );
  }
}

class _HomeSceneCover extends StatelessWidget {
  const _HomeSceneCover({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.cover,
    clipBehavior: Clip.hardEdge,
    child: SizedBox(width: 2560, height: 1440, child: child),
  );
}

class _HomeSceneFallback extends StatelessWidget {
  const _HomeSceneFallback({required this.scene});

  final HomeScene scene;

  @override
  Widget build(BuildContext context) => Stack(
    key: const Key('home-scene-fallback'),
    fit: StackFit.expand,
    children: [
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              HomeScenePalette.fallbackStart,
              HomeScenePalette.base,
              HomeScenePalette.fallbackEnd,
            ],
            stops: [0, .58, 1],
          ),
        ),
      ),
      _HomeSceneCover(
        child: Image.asset(
          scene.posterAsset,
          fit: BoxFit.fill,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    ],
  );
}
