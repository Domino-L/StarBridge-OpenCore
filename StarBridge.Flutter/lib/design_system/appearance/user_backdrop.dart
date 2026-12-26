import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../tokens/color_tokens.dart';
import '../tokens/starbridge_tokens.dart';
import 'appearance_scope.dart';
import 'shell_frame_backdrop.dart';
import 'shell_frame_fireworks.dart';
import 'shell_frame_snow.dart';
import 'shell_frame_spring.dart';
import 'user_background.dart';
import 'user_backdrop_tone.dart';

/// 整个窗口的用户背景：只在外壳 Stack 底层挂一次。
///
/// 图片解码后按两档模糊各画成一张图（换图或改模糊时才重画，和窗口大小无关），
/// 之后每帧只贴图、盖一层压暗色。无动画、无定时器，窗口隐藏时没有开销。
/// 节日生效时只把装饰叠在外框上，节日的底色不盖用户的图。
class UserBackdropLayer extends StatefulWidget {
  const UserBackdropLayer({
    required this.image,
    required this.topBarHeight,
    required this.navigationWidth,
    required this.quiet,
    super.key,
  });

  final UserBackgroundImage image;
  final double topBarHeight;
  final double navigationWidth;

  /// 设置这类表单页：内容区几乎全压住。
  final bool quiet;

  @override
  State<UserBackdropLayer> createState() => _UserBackdropLayerState();
}

class _Baked {
  _Baked(this.frame, this.core, this.tone);
  final ui.Image frame, core;
  final UserBackdropTone tone;

  void dispose() {
    frame.dispose();
    core.dispose();
  }
}

class _UserBackdropLayerState extends State<UserBackdropLayer> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  _Baked? _baked;
  int _generation = 0;

  final int _seed = math.Random().nextInt(0x7fffffff);
  final _decorationCache = ShellFrameFireworksCache();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(UserBackdropLayer old) {
    super.didUpdateWidget(old);
    final a = old.image, b = widget.image;
    if (a.path != b.path) {
      // 换了一张图：旧图不再显示。
      _baked?.dispose();
      _baked = null;
      _load();
    } else if (a.frameBlur != b.frameBlur || a.coreBlur != b.coreBlur) {
      _load();
    }
  }

  void _stopListening() {
    final listener = _listener;
    if (listener != null) _stream?.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _load() {
    _stopListening();
    final generation = ++_generation;
    final image = widget.image;
    // 大图不原样解码。
    final provider = ResizeImage(
      FileImage(File(image.path)),
      width: 1920,
      height: 1920,
      policy: ResizeImagePolicy.fit,
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (info, _) {
        _stopListening();
        // 烤好的两张图自己留着；解码出来的原图不留在图片缓存里。
        unawaited(provider.evict());
        _bake(info, image, generation);
      },
      // 图片不见了或打不开：保持平时的底色。
      onError: (_, _) => _stopListening(),
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  Future<void> _bake(
    ImageInfo info,
    UserBackgroundImage image,
    int generation,
  ) async {
    final source = info.image;
    final frame = _blurred(source, image.frameBlur);
    // 两档一样（默认都是 0）时共用一张，不多占一份内存。
    final core = image.coreBlur == image.frameBlur
        ? frame.clone()
        : _blurred(source, image.coreBlur);
    info.dispose();
    // 从模糊得少的那张取明暗，偏保守。
    final sample = _scaled(
      image.frameBlur < image.coreBlur ? frame : core,
      160,
      0,
    );
    final bytes = await sample.toByteData();
    sample.dispose();
    if (!mounted || generation != _generation || bytes == null) {
      frame.dispose();
      core.dispose();
      return;
    }
    setState(() {
      _baked?.dispose();
      _baked = _Baked(frame, core, UserBackdropTone.fromRgba(bytes));
    });
  }

  static ui.Image _blurred(ui.Image source, double blur) {
    final width = math.min(source.width, blur > 0 ? 1280 : 1920);
    return _scaled(source, width, blur * width / 1280);
  }

  static ui.Image _scaled(ui.Image source, int width, double sigma) {
    final height = math.max(1, (source.height * width / source.width).round());
    final recorder = ui.PictureRecorder();
    final paint = Paint()..filterQuality = FilterQuality.medium;
    if (sigma > 0) {
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: sigma,
        sigmaY: sigma,
        tileMode: TileMode.clamp,
      );
    }
    Canvas(recorder).drawImageRect(
      source,
      Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
      Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
      paint,
    );
    final picture = recorder.endRecording();
    final result = picture.toImageSync(width, height);
    picture.dispose();
    return result;
  }

  @override
  void dispose() {
    _generation++;
    _stopListening();
    _baked?.dispose();
    _decorationCache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final dark = tokens.appearanceMode == AppearanceMode.dark;
    // 底色用平时的那套：节日的底色不和用户的图混在一起。
    final base =
        HolidayExemptThemeScope.maybeOf(context)
            ?.extension<StarBridgeTokens>() ??
        tokens;
    // 外框在导航底色里掺一点主色，和内容区分得开。
    final frameUnder = Color.lerp(
      base.surfaces.navigation.fill,
      base.colors.accent,
      dark ? .10 : .08,
    )!;
    final coreUnder = base.surfaces.ground.fill;
    final baked = _baked;
    double dim(Color under, double floor) => math.min(
      .98,
      requiredBackdropDim(
            under: under,
            extreme: dark ? baked!.tone.brightest : baked!.tone.darkest,
            primary: tokens.colors.textPrimary,
            secondary: tokens.colors.textSecondary,
            secondaryTarget: dark ? 4.5 : 3.5,
            floor: floor,
          ) +
          widget.image.extraDim,
    );
    final picture = CustomPaint(
      key: Key(baked == null ? 'user-backdrop-empty' : 'user-backdrop'),
      painter: UserBackdropPainter(
        frame: baked?.frame,
        core: baked?.core,
        alignment: widget.image.alignment,
        frameUnder: frameUnder,
        coreUnder: coreUnder,
        frameDim: baked == null ? 1 : dim(frameUnder, .60),
        coreDim: baked == null
            ? 1
            : widget.quiet
            ? .94
            : dim(coreUnder, .45),
        coreOrigin: Offset(widget.navigationWidth, widget.topBarHeight),
      ),
    );
    final holiday = AppearanceScope.of(context).decorations;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(child: picture),
          if (holiday != null) _decorations(context, holiday, dark),
        ],
      ),
    );
  }

  Widget _decorations(
    BuildContext context,
    ShellFrameBackdrop holiday,
    bool dark,
  ) {
    final config = ShellFrameFireworksConfig.maybeOf(context);
    if (!(config?.enabled ?? true)) return const SizedBox.shrink();
    final seed = config?.seed ?? _seed;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return RepaintBoundary(
      key: const Key('user-backdrop-decorations'),
      child: ClipPath(
        clipper: _FrameClip(widget.navigationWidth, widget.topBarHeight),
        child: CustomPaint(
          painter: _QuietBehindText(
            holiday.randomSnow
                ? ShellFrameSnowPainter(
                    seed: seed,
                    dark: dark,
                    cache: _decorationCache,
                    devicePixelRatio: ratio,
                    decorationsOnly: true,
                  )
                : holiday.springFestival
                ? ShellFrameSpringPainter(
                    dark: dark,
                    collapsed:
                        widget.navigationWidth <
                        ShellFrameSpringPainter.collapsedBelowWidth,
                    cache: _decorationCache,
                    devicePixelRatio: ratio,
                  )
                : ShellFrameFireworksPainter(
                    seed: seed,
                    dark: dark,
                    collapsed:
                        widget.navigationWidth <
                        ShellFrameFireworksPainter.collapsedBelowWidth,
                    cache: _decorationCache,
                    devicePixelRatio: ratio,
                  ),
          ),
        ),
      ),
    );
  }
}

class UserBackdropPainter extends CustomPainter {
  const UserBackdropPainter({
    required this.frame,
    required this.core,
    required this.alignment,
    required this.frameUnder,
    required this.coreUnder,
    required this.frameDim,
    required this.coreDim,
    required this.coreOrigin,
  });

  final ui.Image? frame, core;
  final Alignment alignment;
  final Color frameUnder, coreUnder;
  final double frameDim, coreDim;

  /// 内容区左上角（侧栏宽度、顶栏高度）。
  final Offset coreOrigin;

  @override
  void paint(Canvas canvas, Size size) {
    final window = Offset.zero & size;
    canvas.save();
    canvas.clipRect(window);
    void layer(ui.Image? image, Color under, double dim) {
      if (image != null) {
        paintImage(
          canvas: canvas,
          rect: window,
          image: image,
          fit: BoxFit.cover,
          alignment: alignment,
          filterQuality: FilterQuality.medium,
        );
      }
      canvas.drawRect(window, Paint()..color = under.withValues(alpha: dim));
    }

    layer(frame, frameUnder, frameDim);
    canvas.clipRect(
      Rect.fromLTRB(coreOrigin.dx, coreOrigin.dy, size.width, size.height),
    );
    // 内容区重新画一遍，盖掉外框那层。
    canvas.drawRect(window, Paint()..color = coreUnder);
    layer(core, coreUnder, coreDim);
    canvas.restore();
  }

  @override
  bool shouldRepaint(UserBackdropPainter old) =>
      old.frame != frame ||
      old.core != core ||
      old.alignment != alignment ||
      old.frameUnder != frameUnder ||
      old.coreUnder != coreUnder ||
      old.frameDim != frameDim ||
      old.coreDim != coreDim ||
      old.coreOrigin != coreOrigin;
}

class _FrameClip extends CustomClipper<Path> {
  const _FrameClip(this.left, this.top);
  final double left, top;

  @override
  Path getClip(Size size) => Path()
    ..addRect(Rect.fromLTRB(0, 0, size.width, top))
    ..addRect(Rect.fromLTRB(0, top, left, size.height));

  @override
  bool shouldReclip(_FrameClip old) => left != old.left || top != old.top;
}

/// 装饰画完后，把落在文字区里的部分擦到很淡：叠在用户的图上不能挡字。
class _QuietBehindText extends CustomPainter {
  const _QuietBehindText(this.decoration);
  final CustomPainter decoration;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.saveLayer(Offset.zero & size, Paint());
    decoration.paint(canvas, size);
    final k = math.max(size.width / 1280, size.height / 720);
    final erase = Paint()
      ..blendMode = BlendMode.dstOut
      ..color = Colors.black.withValues(alpha: .93)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
    for (final z in shellFrameTextZones) {
      canvas.drawRect(
        Rect.fromLTRB(
          z.left * k,
          z.top * k,
          z.right * k,
          z.bottom * k,
        ).inflate(6),
        erase,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_QuietBehindText old) =>
      old.decoration.runtimeType != decoration.runtimeType ||
      decoration.shouldRepaint(old.decoration);
}

/// 有用户背景时，页面区的底色透明、卡片半透明，让背景透出来。
/// 一直包着这一层（没有背景时原样传下去），换背景不会让页面重建。
class UserBackdropContentTheme extends StatelessWidget {
  const UserBackdropContentTheme({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (AppearanceScope.of(context).userBackground == null) {
      return Theme(data: theme, child: child);
    }
    final tokens = context.tokens;
    final alpha = tokens.appearanceMode == AppearanceMode.dark ? .74 : .82;
    SurfaceLevelTokens fade(SurfaceLevelTokens s) => SurfaceLevelTokens(
      fill: s.fill.withValues(alpha: alpha),
      border: s.border,
      shadows: s.shadows,
    );
    final s = tokens.surfaces;
    return Theme(
      data: theme.copyWith(
        scaffoldBackgroundColor: Colors.transparent,
        extensions: [
          ...theme.extensions.values.where((e) => e is! StarBridgeTokens),
          tokens.copyWith(
            surfaces: SurfaceTokens(
              windowFrame: s.windowFrame,
              ground: s.ground,
              navigation: s.navigation,
              chrome: s.chrome,
              status: s.status,
              panel: fade(s.panel),
              raised: fade(s.raised),
              floating: s.floating,
              selected: s.selected,
            ),
          ),
        ],
      ),
      child: child,
    );
  }
}
