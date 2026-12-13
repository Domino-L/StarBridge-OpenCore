import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'boundary_test.dart' show palette;

// 12-03 feedback 7: in the scan suite the dialog's opening centre line stayed
// fully lit over the content until the last frame. It must be lit while the
// line forms, fade gradually while the surface opens, and keep a translucent
// toast tone translucent. Same for the menu's reveal line at the bottom edge.
void main() {
  /// Alpha of each row in the centre column of the transition's line layer.
  Future<List<int>> column(
    WidgetTester t,
    double value,
    SurfaceKind kind, {
    Color? tone,
  }) async {
    await t.pumpWidget(
      InteractionScope(
        data: InteractionData(suite: InteractionSuite.scan, palette: palette),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SuiteSurfaceTransition(
              animation: AlwaysStoppedAnimation(value),
              kind: kind,
              tone: tone,
              child: const SizedBox(width: 100, height: 80),
            ),
          ),
        ),
      ),
    );
    final painter = t
        .widget<CustomPaint>(
          find.descendant(
            of: find.byType(IgnorePointer),
            matching: find.byWidgetPredicate(
              (w) => w is CustomPaint && w.painter != null,
            ),
          ),
        )
        .painter!;
    late List<int> alphas;
    await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(100, 80));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 80);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      alphas = [
        for (var y = 0; y < 80; y++) bytes!.getUint8((y * 100 + 50) * 4 + 3),
      ];
      image.dispose();
      picture.dispose();
    });
    return alphas;
  }

  int centre(List<int> alphas) =>
      alphas[39] > alphas[40] ? alphas[39] : alphas[40];
  int brightest(List<int> alphas) => alphas.reduce((a, b) => a > b ? a : b);

  /// [frames] are 0.01 apart in t; null marks a frame left out (band edges
  /// near the centre), so the drop limit only compares adjacent frames.
  void fadesGradually(List<int?> frames, String what) {
    final samples = frames.whereType<int>().toList();
    for (var i = 1; i < frames.length; i++) {
      final before = frames[i - 1], now = frames[i];
      if (before == null || now == null) continue;
      // Review round 3: no hard cut either; the real fade drops at most about
      // 40 per step.
      expect(
        before - now,
        lessThanOrEqualTo(70),
        reason: '$what dropped at once: $frames',
      );
    }
    for (var i = 1; i < samples.length; i++) {
      expect(
        samples[i],
        lessThanOrEqualTo(samples[i - 1] + 2),
        reason: '$what brightened: $samples',
      );
    }
    expect(
      samples.any((a) => a > 20 && a < 235),
      isTrue,
      reason: '$what has no partial frame (vanishes at once): $samples',
    );
    expect(
      samples.last,
      lessThan(10),
      reason: '$what is still lit at the end: $samples',
    );
  }

  testWidgets('scan dialog centre line is lit while it forms', (t) async {
    expect(centre(await column(t, 0.3, SurfaceKind.dialog)), greaterThan(200));
  });

  testWidgets('scan dialog centre line fades gradually as the surface opens', (
    t,
  ) async {
    // Only frames whose band edges are at least 5 rows from the centre count,
    // so the edges sweeping past cannot stand in for the line (review round 2).
    final samples = <int?>[];
    for (var v = 0.30; v <= 1.0; v += 0.01) {
      final rows = await column(t, v.clamp(0.0, 0.999), SurfaceKind.dialog);
      final edgesNear = [for (var y = 34; y <= 45; y++) y]
          .where((y) => y != 39 && y != 40)
          .any((y) => rows[y] > 0);
      samples.add(edgesNear ? null : centre(rows));
    }
    expect(samples.whereType<int>().length, greaterThan(10));
    fadesGradually(samples, 'dialog centre line');
  });

  testWidgets('a translucent toast tone stays translucent on its corners', (
    t,
  ) async {
    // Review round 2: the corner brackets also replaced the tone's opacity.
    const tone = Color(0x404CB2F5);
    await t.pumpWidget(
      InteractionScope(
        data: InteractionData(suite: InteractionSuite.scan, palette: palette),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SuiteSurfaceTransition(
              animation: const AlwaysStoppedAnimation(1),
              kind: SurfaceKind.toast,
              tone: tone,
              child: const SizedBox(width: 100, height: 80),
            ),
          ),
        ),
      ),
    );
    final painter = t
        .widget<CustomPaint>(
          find.byWidgetPredicate(
            (w) => w is CustomPaint && w.foregroundPainter != null,
          ),
        )
        .foregroundPainter!;
    late int brightest;
    await t.runAsync(() async {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), const Size(100, 80));
      final picture = recorder.endRecording();
      final image = await picture.toImage(100, 80);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      brightest = 0;
      for (var i = 3; i < bytes!.lengthInBytes; i += 4) {
        if (bytes.getUint8(i) > brightest) brightest = bytes.getUint8(i);
      }
      image.dispose();
      picture.dispose();
    });
    expect(brightest, greaterThan(0), reason: 'the corners are drawn');
    // Two 25% strokes meet at a corner (about 44%); a replaced opacity is 255.
    expect(brightest, lessThan(130));
  });

  testWidgets('a translucent toast tone stays translucent on the line', (
    t,
  ) async {
    const tone = Color(0x404CB2F5);
    final a = centre(await column(t, 0.3, SurfaceKind.toast, tone: tone));
    expect(a, greaterThan(0));
    expect(a, lessThanOrEqualTo(0x40 + 2));
  });

  testWidgets('scan menu reveal line fades gradually at the bottom', (t) async {
    expect(brightest(await column(t, 0.4, SurfaceKind.menu)), greaterThan(200));
    final samples = <int>[];
    for (var v = 0.20; v <= 0.995; v += 0.01) {
      samples.add(brightest(await column(t, v, SurfaceKind.menu)));
    }
    fadesGradually(samples, 'menu reveal line');
  });
}
