// Board video frames for the moving skins (星云, 极光): another person's
// bubble (mirrored, weaker, flowing too) and your own bubble moving through one
// five-second flow cycle. Writes numbered PNGs only when
// STARBRIDGE_TEST_VISUAL_DIR is set; ffmpeg joins them into a video.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sides.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

const _skins = [('bubble.nebula', '星云'), ('bubble.aurora', '极光')];
const _frames = 60;
const _viewport = Size(720, 300);
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

class _Frame extends CustomPainter {
  _Frame(this.skin, this.phase, this.mine);
  final ChatBubbleSkin skin;
  final double? phase;
  final bool mine;

  @override
  void paint(Canvas canvas, Size size) {
    final decoration = skin.decoration(mine: mine, first: true);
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
  bool shouldRepaint(_Frame old) => true;
}

Widget _bubble(
  ChatBubbleSkin skin,
  String text, {
  double? phase,
  bool mine = true,
}) => SizedBox(
  width: 240,
  height: 64,
  child: DecoratedBox(
    decoration: skin.decoration(mine: mine, first: true),
    child: CustomPaint(
      foregroundPainter: _Frame(skin, phase, mine),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Text(text),
      ),
    ),
  ),
);

void main() {
  testWidgets('moving bubble video frames', (tester) async {
    await loadFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _viewport;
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
              return ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (id, label) in _skins) ...[
                        Text('$label · 左：别人（镜像、弱一档，流动）  右：自己（流动）'),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _bubble(
                              resolveChatBubbleSkin(id, context)!.forOther(),
                              '北门集合。',
                              // User 11-30: others' moving skins flow too.
                              phase: phase,
                              mine: false,
                            ),
                            _bubble(
                              resolveChatBubbleSkin(id, context)!,
                              '收到，出发。',
                              phase: phase,
                            ),
                          ],
                        ),
                        const SizedBox(height: 22),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        AppearanceMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    if (_dir.isEmpty) return;
    for (var i = 0; i < _frames; i++) {
      refresh(() => phase = i / _frames);
      await tester.pump();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            '$_dir/video/frame_${i.toString().padLeft(3, '0')}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
  });
}
