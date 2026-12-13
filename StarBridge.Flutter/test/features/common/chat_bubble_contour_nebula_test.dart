import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/chat_bubble_palette.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_contour_field.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins_074.dart';

const _frameWidth = 240;
const _frameHeight = 64;

void main() {
  test('contour lines never cross and fill every length (D452)', () {
    for (final size in const [
      ui.Size(30, 32),
      ui.Size(96, 44),
      ui.Size(300, 44),
      ui.Size(900, 44),
      ui.Size(420, 150),
    ]) {
      for (final seed in const [0, 1, 7, 42, 2026]) {
        final map = contourMap(ui.Offset.zero & size, seed: seed);
        final levels = map.levels.where((l) => l.segments.isNotEmpty).toList();
        // Lines of different heights never cross (one field, iso-lines).
        // Segments only meet inside one grid cell: compare by 8 px bucket.
        final buckets = <(int, int), List<(int, ui.Offset, ui.Offset)>>{};
        for (final (index, level) in levels.indexed) {
          for (final (a, b) in level.segments) {
            final mid = (a + b) / 2;
            (buckets[((mid.dx / 8).floor(), (mid.dy / 8).floor())] ??= []).add((
              index,
              a,
              b,
            ));
          }
        }
        for (final MapEntry(key: (bx, by), value: here) in buckets.entries) {
          for (var nx = bx - 1; nx <= bx + 1; nx++) {
            for (var ny = by - 1; ny <= by + 1; ny++) {
              for (final (i, a1, a2) in here) {
                for (final (j, b1, b2)
                    in buckets[(nx, ny)] ??
                        const <(int, ui.Offset, ui.Offset)>[]) {
                  if (i < j && _segmentsIntersect(a1, a2, b1, b2)) {
                    fail('$size seed $seed: level $i crosses level $j at $a1');
                  }
                }
              }
            }
          }
        }
        if (size.width < 90) continue;
        final total = levels.fold(0, (sum, l) => sum + l.segments.length);
        expect(total, greaterThan(20), reason: '$size has terrain');
        // The "empty middle" check is about long bubbles.
        if (size.width < 250) continue;
        // No empty middle: every fifth of the length has lines in it.
        for (var part = 0; part < 5; part++) {
          final from = size.width * part / 5, to = size.width * (part + 1) / 5;
          final count = levels
              .expand((l) => l.segments)
              .where((s) => s.$1.dx >= from && s.$1.dx < to)
              .length;
          expect(
            count,
            greaterThan(4),
            reason: '$size seed $seed: part $part is empty',
          );
        }
      }
    }
  });

  test('nebula translates right at every step and through the seam', () async {
    final start = await _nebulaFrame(0);
    var previous = start;
    for (var step = 1; step <= 8; step++) {
      final next = await _nebulaFrame(step / 8);
      final stillError = _pixelDifference(previous, next, 0);
      final translatedError = _pixelDifference(previous, next, 30);
      expect(stillError, greaterThan(0), reason: 'step $step is visible');
      expect(translatedError, lessThan(stillError * .1), reason: 'step $step');
      previous = next;
    }
    expect(previous, orderedEquals(start));
  });
}

bool _segmentsIntersect(ui.Offset a, ui.Offset b, ui.Offset c, ui.Offset d) {
  if (math.max(a.dx, b.dx) < math.min(c.dx, d.dx) ||
      math.max(c.dx, d.dx) < math.min(a.dx, b.dx) ||
      math.max(a.dy, b.dy) < math.min(c.dy, d.dy) ||
      math.max(c.dy, d.dy) < math.min(a.dy, b.dy)) {
    return false;
  }

  double side(ui.Offset start, ui.Offset end, ui.Offset point) {
    final edge = end - start;
    final offset = point - start;
    return edge.dx * offset.dy - edge.dy * offset.dx;
  }

  return side(a, b, c) * side(a, b, d) <= 0 &&
      side(c, d, a) * side(c, d, b) <= 0;
}

Future<Uint8List> _nebulaFrame(double phase) async {
  final recorder = ui.PictureRecorder();
  const rect = ui.Rect.fromLTWH(0, 0, _frameWidth * 1.0, _frameHeight * 1.0);
  paintNebulaFlow(
    ui.Canvas(recorder),
    ui.RRect.fromRectAndRadius(rect, const ui.Radius.circular(16)),
    phase,
    ChatBubblePalette.nebulaDark,
  );
  final picture = recorder.endRecording();
  try {
    final image = await picture.toImage(_frameWidth, _frameHeight);
    try {
      final data = (await image.toByteData())!;
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } finally {
      image.dispose();
    }
  } finally {
    picture.dispose();
  }
}

int _pixelDifference(Uint8List before, Uint8List after, int shift) {
  var difference = 0;
  // Both samples stay inside the rounded rectangle after translation.
  for (var y = 12; y < 52; y++) {
    for (var x = 50; x < 216; x++) {
      final source = (y * _frameWidth + x - shift) * 4;
      final target = (y * _frameWidth + x) * 4;
      for (var channel = 0; channel < 4; channel++) {
        difference += (before[source + channel] - after[target + channel])
            .abs();
      }
    }
  }
  return difference;
}
