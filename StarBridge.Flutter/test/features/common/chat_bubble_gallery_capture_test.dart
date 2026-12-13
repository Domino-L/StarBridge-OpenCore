// Board previews for the chat bubble skins: every skin on the left (another
// person) and on the right (you), in the dark and light themes. Writes PNGs
// only when STARBRIDGE_TEST_VISUAL_DIR is set; otherwise it just renders.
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
  (null, '标准'),
  ('bubble.nightshade', '夜影'),
  ('bubble.verdict', '裁决'),
  ('bubble.nightfall-signal', '夜幕信号'),
  ('bubble.nebula', '星云 · 动态'),
  ('bubble.aurora', '极光 · 动态'),
  ('bubble.contour', '等高线 · 黑金'),
  ('bubble.contour-jade', '等高线 · 黑翡翠'),
  ('bubble.contour-titanium', '等高线 · 黑钛'),
  ('bubble.carbon', '碳纤维'),
];
const _viewport = Size(1000, 1270);
final _capture =
    (Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty;

Widget _row(BuildContext context, String? id, String label) {
  final skin = id == null ? null : resolveChatBubbleSkin(id, context);
  final time = DateTime.utc(2026, 11, 28, 20, 14);
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 110,
          child: Padding(
            padding: const EdgeInsets.only(top: 34),
            child: Text(label, style: Theme.of(context).textTheme.titleSmall),
          ),
        ),
        Expanded(
          child: ChatMessageBubble(
            incoming: true,
            sender: '远航者',
            time: '20:14',
            sentAt: time,
            skin: skin,
            child: const Text('北门集合，带上航线笔记。'),
          ),
        ),
        const SizedBox(width: 24),
        Expanded(
          child: ChatMessageBubble(
            incoming: false,
            sender: '我',
            time: '20:15',
            sentAt: time,
            privateConversation: true,
            skin: skin,
            child: const Text('收到，五分钟后出发。'),
          ),
        ),
      ],
    ),
  );
}

void main() {
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('bubble gallery ${mode.name}', (tester) async {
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
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      for (final (id, label) in _skins)
                        _row(context, id, label),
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
      expect(find.byType(ChatMessageBubble), findsNWidgets(_skins.length * 2));
      if (!_capture) return;
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = chatVisualFile('bubble-gallery-${mode.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    });
  }
}
