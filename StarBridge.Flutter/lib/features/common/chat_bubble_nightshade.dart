import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../design_system/appearance/holiday_decoration_limits.dart';
import '../../design_system/styles/chat_bubble_palette.dart';
import 'chat_reply_widgets.dart';
import 'chat_bubble_skin.dart';

double _unit(double x) => x.clamp(0.0, 1.0);
double _ease(double x) => 1 - math.pow(1 - _unit(x), 3).toDouble();
double _pulse(double x) => x <= 0 || x >= 1 ? 0 : math.sin(math.pi * x);
const _red = ChatBubblePalette.nightshadeRed, _white = Colors.white;
Paint _ink(Color color, double a, [double width = 0, double blur = 0]) {
  final p = Paint()..color = color.withValues(alpha: _unit(a));
  if (width > 0) {
    p
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
  }
  if (blur > 0) p.maskFilter = HolidayDecorationLimits.mask(blur, 1);
  return p;
}

Path _diamond(Offset p, double r) => Path()
  ..moveTo(p.dx, p.dy - r)
  ..lineTo(p.dx + r, p.dy)
  ..lineTo(p.dx, p.dy + r)
  ..lineTo(p.dx - r, p.dy)
  ..close();

// D1332：用户反馈「这不是更一般了，而且动态效果很重要」后，选定丙·血刃残影。
class NightshadeLayers implements ChatBubbleLayers {
  const NightshadeLayers();
  // Short incoming replies can be only as wide as the clock. Keep the
  // solid slash tips within the nine-pixel footer on these plates.
  static Offset slashTip(Size size, bool incoming, int i) {
    final rise = 6.5 + 1.6 * i;
    return Offset(
      11.5 + 6 * i,
      size.height - (incoming && size.width < 100 ? math.min(7.5, rise) : rise),
    );
  }

  static const duration = Duration(milliseconds: 750);
  @override
  ({CustomPainter back, CustomPainter surface, CustomPainter front}) plate(
    ChatBubbleSkin skin,
    bool incoming,
    bool first,
    bool dark,
    Animation<double>? entry,
    ValueListenable<double?>? phase,
  ) {
    final cache = _PlateCache(skin, incoming, first, dark);
    return (
      back: _Back(cache, entry, phase),
      surface: _Surface(cache),
      front: _Front(cache, entry, phase),
    );
  }

  // Only known plain message structures may be mounted more than once.
  // Reject rich spans, attachments, unknown builders and keys at every depth.
  bool _plain(Widget widget) {
    if (widget.key is GlobalKey) return false;
    if (widget.runtimeType == Column) {
      final children = (widget as Column).children;
      return children.length == 1 && _plain(children.single);
    }
    if (widget.runtimeType == ChatHoverActions) {
      return _plain((widget as ChatHoverActions).child);
    }
    if (widget.runtimeType == ChatMentionText) {
      final message = widget as ChatMentionText;
      return message.mentions.isEmpty && _plainText(message.text);
    }
    return widget.runtimeType == Text && _plainText((widget as Text).data);
  }

  bool _plainText(String? text) =>
      text != null &&
      !RegExp(r'@|://|www\.', caseSensitive: false).hasMatch(text);
  @override
  Widget body(Widget child, bool other, double progress) {
    final ms = progress * duration.inMilliseconds;
    final u = _unit((ms - 250) / 500);
    if (u >= 1 || !_plain(child)) {
      return Opacity(opacity: _unit(u * 3), child: child);
    }
    return Opacity(
      opacity: _unit(u * 3),
      child: CustomPaint(
        foregroundPainter: _Incision(u),
        child: Stack(
          children: [
            for (int i = 0; i < 3; i++)
              ClipRect(
                clipper: _Band(i),
                child: Transform.translate(
                  offset: Offset(
                    (other ? -1 : 1) * [8.0, -4.0, 0.0][i] * (1 - _ease(u)),
                    0,
                  ),
                  child: i == 0
                      ? child
                      : ExcludeSemantics(
                          child: IgnorePointer(
                            child: TickerMode(
                              enabled: false,
                              child: ExcludeFocus(child: child),
                            ),
                          ),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// One cache per set of delegates. A new skin, contour, side or theme
// creates a new set. A resize replaces just its single geometry entry.
class _PlateCache {
  _PlateCache(this.skin, this.other, this.first, this.dark);
  final ChatBubbleSkin skin;
  final bool other, first, dark;
  _Geometry? _last;
  _Geometry resolve(Size size) {
    if (_last?.size != size) {
      _last = _Geometry(size, skin, other, first, dark);
    }
    return _last!;
  }

  bool differs(_PlateCache old) =>
      skin != old.skin ||
      other != old.other ||
      first != old.first ||
      dark != old.dark;
}

abstract class _Layer extends CustomPainter {
  _Layer(this.cache, {super.repaint});
  final _PlateCache cache;
  @override
  bool shouldRepaint(_Layer old) => cache.differs(old.cache);
  @override
  void paint(Canvas c, Size size) {
    if (size.shortestSide < 20) return;
    c.save();
    if (cache.other) {
      c
        ..translate(size.width, 0)
        ..scale(-1, 1);
    }
    draw(c, cache.resolve(size));
    c.restore();
  }

  void draw(Canvas c, _Geometry g);
}

class _Surface extends _Layer {
  _Surface(super.cache);
  @override
  void draw(Canvas c, _Geometry g) => g.surface(c);
}

// The rear strokes and shadow change only during the split (8% of a
// cycle). Also invalidate on return to zero, including a lost flow slot.
class _Split extends ChangeNotifier {
  _Split(this.entry, this.flow);
  final Animation<double>? entry;
  final ValueListenable<double?>? flow;
  double get value =>
      (entry?.value ?? 1) < 1 ? 0 : _pulse(((flow?.value ?? 0) - .36) / .08);
  double _last = 0;
  void _enter() {
    _last = value;
    notifyListeners();
  }

  void _tick() {
    final next = value;
    if (next == _last) return;
    _last = next;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    if (!hasListeners) {
      _last = value;
      entry?.addListener(_enter);
      flow?.addListener(_tick);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) {
      entry?.removeListener(_enter);
      flow?.removeListener(_tick);
    }
  }
}

class _Back extends _Layer {
  _Back(
    _PlateCache cache,
    Animation<double>? entry,
    ValueListenable<double?>? flow,
  ) : this._(cache, _Split(entry, flow));
  _Back._(super.cache, this.split) : super(repaint: split);
  final _Split split;
  @override
  bool shouldRepaint(covariant _Back old) =>
      super.shouldRepaint(old) ||
      split.entry != old.split.entry ||
      split.flow != old.split.flow;
  @override
  void draw(Canvas c, _Geometry g) => g.back(
    c,
    (split.entry?.value ?? 1) * NightshadeLayers.duration.inMilliseconds,
    split.value,
  );
}

class _Front extends _Layer {
  _Front(super.cache, this.entry, this.flow)
    : super(repaint: Listenable.merge([entry, flow]));
  final Animation<double>? entry;
  final ValueListenable<double?>? flow;
  @override
  bool shouldRepaint(covariant _Front old) =>
      super.shouldRepaint(old) || entry != old.entry || flow != old.flow;
  @override
  void draw(Canvas c, _Geometry g) {
    final progress = entry?.value ?? 1;
    g.front(
      c,
      progress * NightshadeLayers.duration.inMilliseconds,
      progress < 1 ? null : flow?.value,
    );
  }
}

class _Geometry {
  _Geometry(this.size, this.skin, this.other, this.first, this.dark);
  final Size size;
  final ChatBubbleSkin skin;
  final bool other, first, dark;
  late final d = skin.decoration(mine: !other, first: first);
  late final r = Offset.zero & size;
  late final o = (d.borderRadius! as BorderRadius).toRRect(r);
  late final w = size.width, h = size.height;
  // Mirror the resolved path back into local drawing coordinates.
  Path shape(double inset) {
    final p = skin.shape!(o.deflate(inset));
    if (!other) return p;
    return p.transform(
      (Matrix4.identity()
            ..setEntry(0, 0, -1)
            ..setEntry(0, 3, w))
          .storage,
    );
  }

  late final path = shape(.5), rim = shape(1);
  late final cut =
      math.min(13.0, (size.shortestSide - 2) / 3) +
      (other ? o.trRadiusX : o.tlRadiusX);
  late final k = other ? 0.56 : 1.0;
  late final shadow = d.boxShadow!.first;

  late final fillPath = skin.shape!(o.deflate(.5));
  late final shadowPath = shape(.5 - shadow.spreadRadius);
  late final track = shape(1.5).computeMetrics().first;
  late final inks = List.generate(
    9,
    (i) => _ink(skin.motion!.flowColor!, k * .47 * (1 - i / 9), 1.7),
  );
  late final echoes = [
    path.shift(const Offset(-3, 2)),
    path.shift(const Offset(-6, 4)),
  ];
  late final echoInk = [_ink(_red, .35 * k, 1), _ink(_red, .15 * k, 1)];
  late final shade = _ink(shadow.color, shadow.color.a, 0, shadow.blurSigma);
  late final glow = _ink(_red, .24 * k, 5, 6);
  late final blade = Path()
    ..moveTo(1, 1 + cut)
    ..lineTo(1 + cut, 1)
    ..lineTo(w * .31 + cut * .69, 1);

  void back(Canvas c, double ms, double split) {
    final breath = 1 + split * .4;
    for (int i = 0; i < 2; i++) {
      final dx = 3.0 * (i + 1);
      c.drawPath(
        split == 0
            ? echoes[i]
            : path.shift(
                Offset(
                  -dx - (8 - dx) * split,
                  dx * 2 / 3 + (5 - dx * 2 / 3) * split,
                ),
              ),
        echoInk[i],
      );
    }
    if (ms < 350) {
      for (int i = 0; i < 3; i++) {
        final u = _unit((ms - 35 * i) / (350 - 35 * i));
        if (u == 0) continue;
        final ghost = path.shift(Offset(-(40.0 - 14 * i) * (1 - u), 0));
        c.drawPath(ghost, _ink(_red, .65 * k * _pulse(u), 4, 3));
        c.drawPath(ghost, _ink(_red, (.5 + .24 * i) * k * _pulse(u), 1.6));
      }
    }
    c.drawPath(
      shadowPath,
      shade
        ..color = shadow.color.withValues(
          alpha: _unit(shadow.color.a * breath),
        ),
    );
    c.drawPath(rim, glow..color = _red.withValues(alpha: .24 * k * breath));
  }

  // Fixed ornaments are retained in the surface boundary's display list.
  late final fill = Paint()..shader = d.gradient!.createShader(r.deflate(.5));
  late final hatch = _ink(_red, 1, 1)
    ..shader = ui.Gradient.linear(Offset.zero, Offset(w * .22, h * .24), [
      _red.withValues(alpha: .10 * k),
      _red.withValues(alpha: 0),
    ]);

  late final edge = ui.Gradient.linear(
    Offset.zero,
    Offset(w, h),
    [
      _red,
      ChatBubblePalette.nightshadeBladeMid,
      ChatBubblePalette.nightshadeBladeDark,
      _red,
    ],
    [0, .28, .76, 1],
  );

  late final inner = shape(3.6);
  late final stripes = List.generate(8, (i) {
    final lines = Path();
    for (double x = i * 5; x < w * .3 + h * .3; x += 40) {
      lines
        ..moveTo(x, 0)
        ..lineTo(x - h, h);
    }
    return lines;
  });
  late final serrations = List.generate(5, (index) {
    final i = index + 1;
    final teeth = Path();
    final n = i == 5 ? 6.0 : 3.0;
    for (double x = cut + 4 * i; x < w - 4; x += 20) {
      teeth
        ..moveTo(x, 2)
        ..lineTo(x - n * .50, 2 + n * .866);
    }
    return teeth;
  });
  late final pivot = Offset(w - 9, h - 9);
  late final rivet = [
    for (final radius in [4.0, 3.8, 2.5, 1.2]) _diamond(pivot, radius),
  ];

  void surface(Canvas c) {
    c.save();
    c.clipPath(path);
    if (other) {
      c
        ..translate(w, 0)
        ..scale(-1, 1);
    }
    c.drawPath(fillPath, fill);
    c.restore();
    c.save();
    c.clipPath(path);
    // Keep the original red corners, deepen the reading area.
    c.drawRect(r, _ink(dark ? Colors.black : Colors.white, dark ? 0.32 : .46));

    c.save();
    c.clipRect(Rect.fromLTWH(0, 0, w * .3, h * .3));
    for (final lines in stripes) {
      c.drawPath(lines, hatch);
    }
    c.restore();
    c.restore();

    c.drawPath(rim, _ink(_red, 1, 3.4, 2.1)..shader = edge);
    c.drawPath(rim, _ink(_red, 1, 1.45)..shader = edge);
    c.drawPath(inner, _ink(_red, .43 * k, .85));

    c.drawPath(blade, _ink(_red, .85 * k, 5, 3));
    c.drawPath(blade, _ink(_red, k, 2));
    c.drawPath(blade, _ink(ChatBubblePalette.nightshadeBladeGlint, .8 * k, .8));
    for (int i = 1; i <= 5; i++) {
      c.drawPath(
        serrations[i - 1],
        _ink(_red, (i == 5 ? 0.9 : .35) * k, i == 5 ? 1.25 : .85),
      );
    }
    for (int i = 0; i < 3; i++) {
      final x = 9.0 + i * 5;
      final a = Offset(x, h - 3), b = NightshadeLayers.slashTip(size, other, i);
      final opacity = [.9, .6, .35][i] * k;
      c.drawLine(a, b, _ink(_red, opacity * .65, 3, 1.8));
      c.drawLine(a, b, _ink(_red, opacity, 2));
      c.drawLine(a, b, _ink(_white, .32 * opacity, .45));
    }
    for (final x in [w - 19, w - 24]) {
      c.drawLine(
        Offset(x, h - 1),
        Offset(x + 3, h - 5),
        _ink(_red, .68 * k, 1.4),
      );
    }

    c.drawCircle(pivot, 4, _ink(_red, .9 * k, 0, 3));
    c.drawPath(rivet[0], _ink(ChatBubblePalette.nightshadeRivet, 1));
    c.drawPath(rivet[1], _ink(_red, k, .7));
    c.drawPath(rivet[2], _ink(_red, k));
    c.drawPath(rivet[3], _ink(_white, .8 * k));
  }

  void front(Canvas c, double ms, double? phase) {
    if (ms >= 200 && ms < 450) {
      final flash = .9 * k * (450 - ms) / 250;
      c.drawPath(blade, _ink(_red, flash, 9, 5));
      c.drawPath(blade, _ink(_white, flash, 3));
    }
    if (phase != null) {
      final step = track.length * .009;
      for (int i = 0; i < 9; i++) {
        final start = (phase * track.length - (i + 1) * step) % track.length;
        final end = start + step + .3;
        final paint = inks[i];
        c.drawPath(track.extractPath(start, end), paint);
        if (end > track.length) {
          c.drawPath(track.extractPath(0, end - track.length), paint);
        }
      }
    }
  }
}

class _Band extends CustomClipper<Rect> {
  const _Band(this.i);
  final int i;
  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -9,
    (size.height * i / 3).roundToDouble(),
    size.width + 9,
    (size.height * (i + 1) / 3).roundToDouble(),
  );
  @override
  bool shouldReclip(_Band old) => i != old.i;
}

class _Incision extends CustomPainter {
  const _Incision(this.u);
  final double u;
  @override
  void paint(Canvas c, Size s) {
    for (int i = 1; i <= 2; i++) {
      final y = s.height * i / 3;
      c.drawLine(Offset(0, y), Offset(s.width, y), _ink(_red, 1 - u, 1));
    }
  }

  @override
  bool shouldRepaint(_Incision old) => old.u != u;
}
