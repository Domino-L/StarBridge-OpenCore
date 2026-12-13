// D452 board preview: the 等高线 skin (three colours) on a short, a medium, a
// long one-line and a multi-line message, so the terrain is seen filling every
// length. Writes a PNG only when STARBRIDGE_TEST_VISUAL_DIR is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show app, chatVisualFile, loadFonts;

const _skins = [
  ('bubble.contour', '黑金'),
  ('bubble.contour-jade', '黑翡翠'),
  ('bubble.contour-titanium', '黑钛'),
];
const _texts = [
  ('短', '收到。'),
  ('中', '收到，五分钟后在北门集合出发。'),
  ('长', '收到，五分钟后在北门集合出发，记得带上航线笔记和备用燃料，到了先在空间站外围等我。'),
  (
    '多行',
    '收到，五分钟后在北门集合出发。\n路线：先去 Area18 补给，再跳到 Yela 附近的小行星带。\n'
        '我开货船，你们两个护航，到了先在外围待命，等我信号再进去。',
  ),
];
final _capture =
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;

void main() {
  testWidgets('contour bubbles at every length', (tester) async {
    await loadFonts();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 1500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    final time = DateTime.utc(2026, 11, 30, 20, 15);
    await tester.pumpWidget(
      app(
        RepaintBoundary(
          key: key,
          child: Builder(
            builder: (context) => ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (id, label) in _skins)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '等高线 · $label',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            for (final (length, text) in _texts)
                              for (var copy = 0; copy < 2; copy++)
                                Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: ChatMessageBubble(
                                    incoming: false,
                                    sender: '我',
                                    time: '20:15',
                                    sentAt: time,
                                    // Different messages, different terrain.
                                    motionId: ('preview', id, length, copy),
                                    privateConversation: true,
                                    skin: resolveChatBubbleSkin(id, context),
                                    child: Text(text),
                                  ),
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
        AppearanceMode.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byType(ChatMessageBubble),
      findsNWidgets(_skins.length * _texts.length * 2),
    );
    if (!_capture) return;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = chatVisualFile('bubble-contour-lengths.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  });
}
