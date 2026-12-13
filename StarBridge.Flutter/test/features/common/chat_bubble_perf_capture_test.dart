// D392 performance check: three moving bubbles plus a screen of still ones.
// Measures, per animation frame, the build/layout/paint time in the test
// binding, and separately with a software rasterization of the frame
// (an upper bound; the real app rasterizes on the GPU). Writes a JSON report
// only when STARBRIDGE_TEST_VISUAL_DIR is set.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

const _still = [
  'bubble.nightshade',
  'bubble.verdict',
  'bubble.nightfall-signal',
  'bubble.contour',
  'bubble.carbon',
];
const _moving = ['bubble.nebula', 'bubble.aurora', 'bubble.nebula'];
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

class _Paint extends CustomPainter {
  _Paint(this.skin, this.phase);
  final ChatBubbleSkin skin;
  final double? phase;

  @override
  void paint(Canvas canvas, Size size) {
    final outline =
        (skin.decoration(mine: true, first: true).borderRadius! as BorderRadius)
            .toRRect(Offset.zero & size);
    canvas.save();
    canvas.clipRRect(outline);
    skin.paintPlate?.call(canvas, outline, 1);
    canvas.restore();
    skin.paintAccent?.call(canvas, outline, 1);
    final flow = skin.motion?.flowPaint;
    if (phase case final value? when flow != null) flow(canvas, outline, value);
  }

  @override
  bool shouldRepaint(_Paint old) => old.phase != phase;
}

Widget _bubble(ChatBubbleSkin skin, double? phase) => RepaintBoundary(
  child: SizedBox(
    width: 300,
    height: 54,
    child: DecoratedBox(
      decoration: skin.decoration(mine: true, first: true),
      child: CustomPaint(
        foregroundPainter: _Paint(skin, phase),
        child: const Padding(
          padding: EdgeInsets.fromLTRB(14, 10, 14, 8),
          child: Text('收到，五分钟后出发。'),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('three moving bubbles over a screen of still ones', (
    tester,
  ) async {
    await loadFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 760);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    var phase = 0.0;
    late StateSetter refresh;
    await tester.pumpWidget(
      app(
        RepaintBoundary(
          key: key,
          child: StatefulBuilder(
            builder: (context, setState) {
              refresh = setState;
              return Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < 24; i++)
                    _bubble(
                      resolveChatBubbleSkin(
                        i < 3 ? _moving[i] : _still[i % _still.length],
                        context,
                      )!,
                      i < 3 ? phase : null,
                    ),
                ],
              );
            },
          ),
        ),
        AppearanceMode.dark,
      ),
    );
    await tester.pump();
    final record = <double>[], raster = <double>[];
    for (var i = 0; i < 60; i++) {
      final watch = Stopwatch()..start();
      refresh(() => phase = i / 60);
      await tester.pump();
      record.add(watch.elapsedMicroseconds / 1000);
      if (_dir.isNotEmpty && i % 6 == 0) {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final rasterWatch = Stopwatch()..start();
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          image.dispose();
        });
        raster.add(rasterWatch.elapsedMicroseconds / 1000);
      }
    }
    Map<String, double> stats(List<double> values) {
      final sorted = [...values]..sort();
      return {
        'avgMs': sorted.reduce((a, b) => a + b) / sorted.length,
        'p95Ms':
            sorted[(sorted.length * .95).floor().clamp(0, sorted.length - 1)],
        'maxMs': sorted.last,
      };
    }

    expect(record, hasLength(60));
    if (_dir.isEmpty) return;
    final report = {
      'scene': '24 bubbles on screen: 3 moving (星云, 极光, 星云) + 21 still skins, 1000x760',
      'buildLayoutPaint': stats(record),
      'withSoftwareRaster': raster.isEmpty ? null : stats(raster),
    };
    // Real file IO only completes outside the test's fake clock.
    await tester.runAsync(() async {
      final file = File('$_dir/bubble-perf.json');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        const JsonEncoder.withIndent(' ').convert(report),
      );
    });
  });
}
