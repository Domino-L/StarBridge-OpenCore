import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design_system/styles/organization_activity_palette.dart';
import '../../design_system/surfaces/light_visual_text.dart';
import '../../shared/remote_image.dart';
import '../../shared/remote_image_disk_cache.dart';
import '../../shared/remote_image_loader.dart';
import 'organization_holo_art.dart';
import 'organization_activity_artwork.dart';

class OrganizationActivityFrost extends StatefulWidget {
  const OrganizationActivityFrost({
    required this.art,
    required this.clearStage,
    this.halfStage = false,
    required this.stageClip,
    this.stackedStageEnd,
    this.verticalShadesOnly = false,
    super.key,
  }) : _preloadedChild = null;

  /// On the existing organization backdrop, start derivation as soon as its
  /// image becomes available, even when the activity section is closed.
  const OrganizationActivityFrost.preload({
    required this.art,
    required Widget child,
    super.key,
  }) : clearStage = false,
       halfStage = false,
       stageClip = null,
       stackedStageEnd = null,
       verticalShadesOnly = false,
       _preloadedChild = child;

  final Widget? _preloadedChild;
  final OrganizationHoloArt? art;
  final bool clearStage, halfStage;
  bool get usesFullStageFrost => !clearStage && !halfStage;
  final CustomClipper<Path>? stageClip;
  final double? stackedStageEnd;
  final bool verticalShadesOnly;

  @override
  State<OrganizationActivityFrost> createState() => _FrostState();
}

class _FrostState extends State<OrganizationActivityFrost> {
  RemoteImageLoader? _loader;
  Uint8List? _source;
  (Uint8List, Uint8List)? _frost;
  int _imageEpoch = 0, _readEpoch = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = RemoteImageScope.of(context);
    if (next == _loader && _readEpoch != 0) return;
    _source = null;
    _frost = null;
    _imageEpoch++;
    _loader?.rereads.removeListener(_reread);
    _loader?.removeListener(_read);
    _loader = next;
    next?.rereads.addListener(_reread);
    next?.addListener(_read);
    _read();
  }

  void _reread() {
    final url = widget.art?.sourceUrl;
    if (url != null &&
        _loader?.rereadDue(url, kind: RemoteImageResourceKind.organization) ==
            true) {
      _read();
    }
  }

  @override
  void didUpdateWidget(OrganizationActivityFrost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.art != widget.art) {
      _source = null;
      _frost = null;
      _imageEpoch++;
      _read();
    }
  }

  void _read() {
    final epoch = ++_readEpoch;
    final art = widget.art;
    final url = art?.sourceUrl;
    if (url == null) {
      _accept(art?.sourceBytes);
    } else {
      final loader = _loader;
      _accept(loader?.cached(url, kind: RemoteImageResourceKind.organization));
      if (loader != null) {
        unawaited(
          loader.load(url, kind: RemoteImageResourceKind.organization).then((
            bytes,
          ) {
            if (mounted && epoch == _readEpoch) _accept(bytes);
          }),
        );
      }
    }
  }

  void _accept(Uint8List? bytes) {
    if (identical(bytes, _source)) return;
    final epoch = ++_imageEpoch;
    _source = bytes;
    _frost = null;
    final visible = widget._preloadedChild == null;
    if (visible) setState(() {});
    if (bytes == null) return;
    final prepared = prepareOrganizationActivityFrost(
      bytes,
      _loader?.diskCache,
    );
    if (visible) {
      unawaited(
        prepared.then((images) {
          if (mounted && epoch == _imageEpoch) setState(() => _frost = images);
        }),
      );
    }
  }

  @override
  void dispose() {
    _loader?.rereads.removeListener(_reread);
    _loader?.removeListener(_read);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget._preloadedChild case final child?) return child;
    final source = _source;
    final light =
        context.dependOnInheritedWidgetOfExactType<LightVisualsFlag>()?.light ==
        true;
    final frost = _frost;
    Widget picture(Uint8List bytes) => ActivityWindowArtwork(
      child: Image.memory(
        bytes,
        fit: BoxFit.fill,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const SizedBox.expand(),
      ),
    );
    Widget layer(Uint8List? blurred, {bool clear = false}) => Stack(
      fit: StackFit.expand,
      children: [
        if (source != null) picture(source),
        // D501: the clear stage stays a little less see-through than the
        // glass on the right, so its text holds over a bright picture.
        if (source != null && clear)
          ColoredBox(
            key: const ValueKey('activity-dim-clear'),
            color: Colors.black.withValues(alpha: light ? .34 : .28),
          ),
        if (source != null && !clear) ...[
          ColoredBox(
            key: ValueKey(
              light ? 'activity-dim-light' : 'activity-dim-standard',
            ),
            color: Colors.black.withValues(alpha: light ? .62 : .55),
          ),
          if (blurred != null)
            TweenAnimationBuilder<double>(
              key: ObjectKey(blurred),
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 160),
              builder: (_, opacity, child) =>
                  Opacity(opacity: opacity, child: child),
              child: picture(blurred),
            ),
        ],
      ],
    );
    Widget stage() {
      if (widget.clearStage) return layer(null, clear: true);
      if (widget.usesFullStageFrost) {
        return KeyedSubtree(
          key: const Key('activity-stage-frost-full'),
          child: layer(frost?.$1),
        );
      }
      return KeyedSubtree(
        key: const Key('activity-stage-frost-half'),
        child: layer(frost?.$2),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: OrganizationActivityPalette.neutral,
          ),
        ),
        layer(frost?.$1),
        if (widget.stageClip != null)
          ClipPath(clipper: widget.stageClip, child: stage())
        else if (widget.stackedStageEnd case final end?)
          ClipRect(clipper: _StackedStageClip(end), child: stage()),
        for (final gradient in activityFrostShades.skip(
          widget.verticalShadesOnly ? 1 : 0,
        ))
          DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
      ],
    );
  }
}

const _shadeRgb = OrganizationActivityPalette.frostShade;
final activityFrostShades = List<LinearGradient>.unmodifiable([
  LinearGradient(
    colors: [
      _shadeRgb.withValues(alpha: .66),
      _shadeRgb.withValues(alpha: .22),
      _shadeRgb.withValues(alpha: 0),
    ],
    stops: const [0, 460 / 1786, 760 / 1786],
  ),
  LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [_shadeRgb.withValues(alpha: .82), _shadeRgb.withValues(alpha: 0)],
    stops: const [0, 150 / 955],
  ),
  LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      _shadeRgb.withValues(alpha: 0),
      _shadeRgb.withValues(alpha: .55),
      _shadeRgb.withValues(alpha: .9),
    ],
    stops: const [700 / 955, 868 / 955, 880 / 955],
  ),
]);

class _StackedStageClip extends CustomClipper<Rect> {
  const _StackedStageClip(this.end);
  final double end;
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width, end);
  @override
  bool shouldReclip(_StackedStageClip oldClipper) => oldClipper.end != end;
}

typedef OrganizationActivityFrostImages = (Uint8List, Uint8List);

final _digests = Expando<Future<String>>();
final _preparations =
    <
      (RemoteImageDiskCache?, String),
      Future<OrganizationActivityFrostImages?>
    >{};
final _localFrost = Expando<Future<OrganizationActivityFrostImages?>>();

Future<OrganizationActivityFrostImages?> prepareOrganizationActivityFrost(
  Uint8List bytes,
  RemoteImageDiskCache? cache,
) async {
  // The in-flight key also merges separately read byte arrays for the same
  // image. Without a disk cache, the bytes own their result for their lifetime.
  final previous = cache == null ? _localFrost[bytes] : null;
  if (previous != null) return previous;
  final digest = await (_digests[bytes] ??= compute(_sourceDigest, bytes));
  final key = (cache, digest);
  final result = _preparations.putIfAbsent(
    key,
    // whenComplete needs a block body: returning the removed entry (this very
    // future) would make it wait for itself, so preparation would never finish.
    () => _cachedFrost(bytes, cache, digest).whenComplete(() {
      _preparations.remove(key);
    }),
  );
  if (cache == null) _localFrost[bytes] = result;
  return result;
}

Future<OrganizationActivityFrostImages?> _cachedFrost(
  Uint8List bytes,
  RemoteImageDiskCache? cache,
  String digest,
) async {
  const kind = RemoteImageResourceKind.organization;
  try {
    final leases = await Future.wait([
      for (final version in ['full', 'half'])
        cache?.open(
              'activity-frost-v1:$version:$digest',
              maxBytes: 4 * 1024 * 1024,
              followRedirects: false,
              kind: kind,
            ) ??
            Future.value(null),
    ]);
    try {
      final full = leases[0]?.snapshot?.bytes,
          half = leases[1]?.snapshot?.bytes;
      if (full != null && half != null) return (full, half);
      final result = await _generateFrost(bytes);
      final now = DateTime.now().toUtc();
      await Future.wait([
        for (final (index, image) in [result.$1, result.$2].indexed)
          if (leases[index] case final lease?)
            lease.store(
              RemoteImageDiskSnapshot(
                bytes: image,
                storedAt: now,
                freshUntil: now.add(const Duration(minutes: 5)),
                maxAgeSeconds: 300,
                noCache: false,
                mustRevalidate: false,
              ),
            ),
      ]);
      return result;
    } finally {
      await Future.wait([
        for (final lease in leases)
          if (lease != null) lease.close(),
      ]);
    }
  } on Object {
    return null;
  }
}

String _sourceDigest(Uint8List bytes) => sha256.convert(bytes).toString();

(Uint8List, Uint8List) _blurVariants((Uint8List, int, int) image) => (
  _blur(image.$1, image.$2, image.$3, 30, .46),
  _blur(image.$1, image.$2, image.$3, 9, .70),
);

Future<(Uint8List, Uint8List)> _generateFrost(Uint8List source) async {
  // The engine decodes and encodes asynchronously. Pixel processing runs
  // separately so changing organization artwork cannot stall Flutter frames.
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(source),
    getTargetSize: (width, height) {
      final scale = math.min(1.0, 600 / math.max(width, height));
      return ui.TargetImageSize(
        width: math.max(1, (width * scale).round()),
        height: math.max(1, (height * scale).round()),
      );
    },
  );
  final image = (await codec.getNextFrame()).image;
  codec.dispose();
  try {
    final width = image.width, height = image.height;
    final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    final variants = await compute(_blurVariants, (pixels, width, height));
    final encoded = await Future.wait([
      _encode(variants.$1, width, height),
      _encode(variants.$2, width, height),
    ]);
    return (encoded[0], encoded[1]);
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _encode(Uint8List bytes, int width, int height) async {
  final ready = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    bytes,
    width,
    height,
    ui.PixelFormat.rgba8888,
    ready.complete,
  );
  final image = await ready.future;
  try {
    return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
        .asUint8List();
  } finally {
    image.dispose();
  }
}

Uint8List _blur(
  Uint8List source,
  int width,
  int height,
  int sigma,
  double brightness,
) {
  final radius = math.max(1, (sigma * width / 1826).round());
  final span = radius * 2 + 1;
  var pixels = source;
  for (var pass = 0; pass < 3; pass++) {
    for (final horizontal in [true, false]) {
      final output = Uint8List(source.length);
      final lines = horizontal ? height : width;
      final length = horizontal ? width : height;
      final stride = horizontal ? 4 : width * 4;
      for (var line = 0; line < lines; line++) {
        final base = horizontal ? line * width * 4 : line * 4;
        for (var channel = 0; channel < 4; channel++) {
          int index(int offset) =>
              base + channel + offset.clamp(0, length - 1) * stride;
          var sum = 0;
          for (var sample = -radius; sample <= radius; sample++) {
            sum += pixels[index(sample)];
          }
          for (var column = 0; column < length; column++) {
            output[index(column)] = sum ~/ span;
            sum +=
                pixels[index(column + radius + 1)] -
                pixels[index(column - radius)];
          }
        }
      }
      pixels = output;
    }
  }
  for (var i = 0; i < pixels.length; i++) {
    if (i % 4 != 3) pixels[i] = (pixels[i] * brightness).round();
  }
  return pixels;
}
