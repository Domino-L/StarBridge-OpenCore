import 'dart:math' as math;
import 'dart:ui';

/// D452 (user 11-30: "消息一长中间不就空了"): the 等高线 skin's terrain.
///
/// One smooth height field made of several hills spread along the bubble's
/// length (and its height for multi-line bubbles), drawn as iso-lines with
/// marching squares. Iso-lines of a single continuous field never cross, so
/// neighbouring hills' lines bend around each other like a real map, and the
/// terrain fills short, long and tall bubbles alike.
///
/// D452 r2 (user: "太有规律了"): each message has its own seed, so spacing,
/// heights, shapes and orientations vary like real land: one main peak,
/// lesser hills and knolls, and the saddles that form between them. The same
/// message (same seed) always draws the same map.
final class ContourMap {
  const ContourMap(this.peaks, this.levels);

  /// Hill tops (inside the bounds) for the small accent dots.
  final List<Offset> peaks;

  /// One entry per contour level, low to high: its relative height (0–1) and
  /// the line segments at that height.
  final List<({double height, List<(Offset, Offset)> segments})> levels;
}

// The top three are reached only near the main peak.
// Contour count; the levels are spread between this map's own lowest and
// highest ground, so neither lowland nor a merged high plateau is blank.
const _levelCount = 9;

ContourMap contourMap(Rect bounds, {int seed = 0}) {
  if (bounds.width < 4 || bounds.height < 4) return const ContourMap([], []);
  final hills = _hills(bounds, seed);
  double height(double x, double y) {
    var sum = 0.0;
    for (final h in hills) {
      final ox = x - h.x, oy = y - h.y;
      final u = (ox * h.cos + oy * h.sin) / h.rx;
      final v = (oy * h.cos - ox * h.sin) / h.ry;
      sum += h.a * math.exp(-(u * u + v * v));
    }
    // A gentle, low swell keeps the land between hills from being flat.
    return sum +
        .1 *
            (1 + math.sin(x * .029 + y * .017) * math.cos(y * .041 - x * .011));
  }

  // Grid: about 3 px cells, capped for very long bubbles.
  final cell = math.max(3.0, bounds.width / 260);
  final cols = (bounds.width / cell).ceil() + 1;
  final rows = (bounds.height / cell).ceil() + 1;
  final dx = bounds.width / (cols - 1), dy = bounds.height / (rows - 1);
  final grid = List.generate(
    rows,
    (j) => List.generate(
      cols,
      (i) => height(bounds.left + i * dx, bounds.top + j * dy),
      growable: false,
    ),
    growable: false,
  );
  var low = double.infinity, high = double.negativeInfinity;
  for (final row in grid) {
    for (final value in row) {
      low = math.min(low, value);
      high = math.max(high, value);
    }
  }
  final levels = <({double height, List<(Offset, Offset)> segments})>[];
  for (var k = 1; k <= _levelCount; k++) {
    final relative = k / (_levelCount + 1);
    final level = low + (high - low) * relative;
    final segments = <(Offset, Offset)>[];
    for (var j = 0; j < rows - 1; j++) {
      for (var i = 0; i < cols - 1; i++) {
        _cell(
          grid[j][i],
          grid[j][i + 1],
          grid[j + 1][i + 1],
          grid[j + 1][i],
          level,
          Offset(bounds.left + i * dx, bounds.top + j * dy),
          dx,
          dy,
          segments,
        );
      }
    }
    levels.add((height: relative, segments: segments));
  }
  // Two summit dots at most, toward the top-right and bottom-left corners as
  // in the original design, so they stay clear of the text's middle.
  final inside = [
    for (final h in hills)
      if (bounds.deflate(5).contains(Offset(h.x, h.y))) Offset(h.x, h.y),
  ];
  final peaks = <Offset>[];
  Offset? pick(Offset corner, bool Function(Offset) side) {
    final pool = inside.where(side).toList();
    if (pool.isEmpty) return null;
    return pool.reduce(
      (a, b) =>
          (a - corner).distanceSquared <= (b - corner).distanceSquared ? a : b,
    );
  }

  // Only where text rarely is: the far top-right corner, and the lower left
  // (text starts top left; the time sits bottom right). Else no dot.
  final topRight = pick(
    bounds.topRight,
    (p) =>
        p.dx > bounds.left + bounds.width * .86 &&
        p.dy < bounds.top + bounds.height * .2,
  );
  final bottomLeft = pick(
    bounds.bottomLeft,
    (p) =>
        p.dx < bounds.left + bounds.width * .6 &&
        p.dy > bounds.top + bounds.height * .74,
  );
  peaks.addAll([?topRight, ?bottomLeft]);
  return ContourMap(peaks, levels);
}

typedef _Hill = ({
  double x,
  double y,
  double rx,
  double ry,
  double cos,
  double sin,
  double a,
});

/// Uneven terrain from the message's seed. Hills are laid along the length
/// in strides of varying width (so a long bubble never has an empty middle),
/// each tilted and stretched its own way at its own height; one of them is
/// the main peak, and small knolls sit in between.
List<_Hill> _hills(Rect b, int seed) {
  final random = math.Random(seed & 0x7fffffff);
  double between(double low, double high) =>
      low + (high - low) * random.nextDouble();

  const lineHeight = 44.0;
  final rows = math.max(1, (b.height / (lineHeight * 1.7)).round());
  final rowH = b.height / rows;
  final base = math.max(70.0, math.min(rowH, lineHeight * 1.8) * 1.7);
  final hills = <_Hill>[];
  _Hill hill(double x, double y, double size, double height) {
    final angle = between(-.9, .9);
    final stretch = between(.75, 1.6);
    return (
      x: x,
      y: y,
      rx: size * stretch,
      ry: size / stretch * .7 + rowH * .2,
      cos: math.cos(angle),
      sin: math.sin(angle),
      a: height,
    );
  }

  for (var row = 0; row < rows; row++) {
    var x = b.left - base * between(.1, .45);
    while (x < b.right + base * .3) {
      final stride = base * between(.6, 1.1);
      final y = b.top + rowH * (row + between(.12, .88));
      hills.add(hill(x, y, stride * between(.55, .78), between(.55, 1.0)));
      // A knoll now and then, between the larger hills.
      if (random.nextDouble() < .35) {
        hills.add(
          hill(
            x + stride * between(.35, .65),
            b.top + rowH * (row + between(.1, .9)),
            stride * between(.22, .32),
            between(.38, .6),
          ),
        );
      }
      x += stride;
    }
  }
  // The main peak: the tallest and broadest, somewhere along the length.
  final main = random.nextInt(hills.length);
  final peak = hills[main];
  hills[main] = (
    x: peak.x,
    y: peak.y,
    rx: peak.rx * 1.25,
    ry: peak.ry * 1.15,
    cos: peak.cos,
    sin: peak.sin,
    a: 1.25,
  );
  return hills;
}

/// Marching squares for one cell (corners clockwise from top-left).
void _cell(
  double tl,
  double tr,
  double br,
  double bl,
  double level,
  Offset origin,
  double w,
  double h,
  List<(Offset, Offset)> out,
) {
  final code =
      (tl > level ? 8 : 0) |
      (tr > level ? 4 : 0) |
      (br > level ? 2 : 0) |
      (bl > level ? 1 : 0);
  if (code == 0 || code == 15) return;
  double lerp(double a, double b) => (level - a) / (b - a);
  final top = origin + Offset(w * lerp(tl, tr), 0);
  final right = origin + Offset(w, h * lerp(tr, br));
  final bottom = origin + Offset(w * lerp(bl, br), h);
  final left = origin + Offset(0, h * lerp(tl, bl));
  final centre = (tl + tr + br + bl) / 4 > level;
  switch (code) {
    case 1 || 14:
      out.add((left, bottom));
    case 2 || 13:
      out.add((bottom, right));
    case 3 || 12:
      out.add((left, right));
    case 4 || 11:
      out.add((top, right));
    case 6 || 9:
      out.add((top, bottom));
    case 7 || 8:
      out.add((left, top));
    case 5:
      // Saddle: the cell centre decides which corners connect.
      if (centre) {
        out
          ..add((left, top))
          ..add((bottom, right));
      } else {
        out
          ..add((left, bottom))
          ..add((top, right));
      }
    case 10:
      if (centre) {
        out
          ..add((left, bottom))
          ..add((top, right));
      } else {
        out
          ..add((left, top))
          ..add((bottom, right));
      }
  }
}
