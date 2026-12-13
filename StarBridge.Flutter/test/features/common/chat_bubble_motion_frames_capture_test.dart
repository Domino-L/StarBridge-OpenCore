// Board frames for the D399 moving skins: the still bubble (history, older
// messages, background windows) and four moments of its slow movement.
// Writes PNGs only when STARBRIDGE_TEST_VISUAL_DIR is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../friends/social_layout_test.dart' show app, chatVisualFile, loadFonts;

const _skins = [('bubble.nebula', '星云 · 动态'), ('bubble.aurora', '极光 · 动态（大改）')];
const _phases = <double?>[null, 0, .25, .5, .75];
const _viewport = Size(1080, 230);
final _capture =
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;

class _Frame extends CustomPainter {
  _Frame(this.skin, this.phase);
  final ChatBubbleSkin skin;
  final double? phase;

  @override
  void paint(Canvas canvas, Size size) {
    final decoration = skin.decoration(mine: true, first: true);
    final outline = (decoration.borderRadius! as BorderRadius).toRRect(
      Offset.zero & size,
    );
    skin.paintAccent?.call(canvas, outline, 1);
    final flow = skin.motion?.flowPaint;
    if (phase case final value? when flow != null) {
      flow(canvas, outline, value);
    }
  }

  @override
  bool shouldRepaint(_Frame old) => old.skin != skin || old.phase != phase;
}

Widget _cell(BuildContext context, String id, double? phase) {
  final skin = resolveChatBubbleSkin(id, context)!;
  return SizedBox(
    width: 160,
    height: 58,
    child: DecoratedBox(
      decoration: skin.decoration(mine: true, first: true),
      child: CustomPaint(
        foregroundPainter: _Frame(skin, phase),
        child: const Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Text('收到，出发。'),
        ),
      ),
    ),
  );
}

void main() {
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('moving bubble frames ${mode.name}', (tester) async {
      await loadFonts();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = _viewport;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: key,
            child: Builder(
              builder: (context) => ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const SizedBox(width: 150),
                          for (final phase in _phases)
                            SizedBox(
                              width: 170,
                              child: Text(
                                phase == null
                                    ? '静止（历史 / 后台）'
                                    : '流动 ${(phase * 5).toStringAsFixed(2)} 秒',
                              ),
                            ),
                        ],
                      ),
                      for (final (id, label) in _skins)
                        Padding(
                          padding: const EdgeInsets.only(top: 18),
                          child: Row(
                            children: [
                              SizedBox(width: 150, child: Text(label)),
                              for (final phase in _phases)
                                Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: _cell(context, id, phase),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          mode,
        ),
      );
      await tester.pumpAndSettle();
      if (!_capture) return;
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = chatVisualFile('bubble-motion-frames-${mode.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    });
  }
}
