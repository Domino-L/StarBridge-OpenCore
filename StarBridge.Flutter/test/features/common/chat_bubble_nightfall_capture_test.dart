// 夜幕之声 bubble redesign (user 11-30), board previews of two directions:
// your own and another person's bubble, dark and light, short and long text,
// plus motion frames of the moving version. PNGs only when
// STARBRIDGE_TEST_VISUAL_DIR is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/chat_bubble_palette.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_flow.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_visibility.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_nightfall.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sides.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show app, chatVisualFile, loadFonts;

typedef _Paint = void Function(Canvas, RRect, double, ChatBubbleColors);

const _directions = <(String, String, _Paint, _Paint)>[
  ('r6', '夜幕之声 r6 · 2077 设计语言', paintNightfallSignal, paintNightfallSignalFlow),
];
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

// D473: the previews render the shop skin itself, as it ships.
ChatBubbleSkin _skin(BuildContext context, _Paint paint, _Paint flow) =>
    resolveChatBubbleSkin('bubble.nightfall-signal', context)!;

Widget _gallery(_Paint paint, _Paint flow, String title) => Builder(
  builder: (context) {
    final skin = _skin(context, paint, flow);
    final time = DateTime.utc(2026, 11, 30, 21, 4);
    Widget bubble(bool incoming, String text) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: ChatMessageBubble(
        incoming: incoming,
        sender: incoming ? '夜航者' : '我',
        time: '21:04',
        sentAt: time,
        privateConversation: !incoming,
        skin: skin,
        child: Text(text),
      ),
    );
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleSmall),
            bubble(true, '到了。'),
            bubble(true, '今晚八点奥里森集合，带上货船和两架护航，先在外围等信号再进。'),
            bubble(false, '收到。'),
            bubble(false, '收到，五分钟后出发，我带补给，到了先在空间站外围待命。'),
          ],
        ),
      ),
    );
  },
);

Future<void> _shoot(WidgetTester tester, GlobalKey key, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  if (_dir.isEmpty) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = chatVisualFile(name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

class _Frame extends CustomPainter {
  _Frame(this.skin, this.phase, this.mine);
  final ChatBubbleSkin skin;
  final double phase;
  final bool mine;

  @override
  void paint(Canvas canvas, Size size) {
    final outline = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(3),
    );
    skin.paintAccent?.call(canvas, outline, 1);
    skin.motion?.flowPaint?.call(canvas, outline, phase);
  }

  @override
  bool shouldRepaint(_Frame old) => true;
}

void main() {
  for (final (key, title, paint, flow) in _directions) {
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      testWidgets('nightfall $key ${mode.name}', (tester) async {
        await loadFonts();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(720, 460);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final boundary = GlobalKey();
        await tester.pumpWidget(
          app(
            RepaintBoundary(
              key: boundary,
              child: _gallery(paint, flow, '$title · ${mode.name}'),
            ),
            mode,
          ),
        );
        await tester.pumpAndSettle();
        await _shoot(tester, boundary, 'nightfall-$key-${mode.name}.png');
      });
    }

    testWidgets('nightfall $key motion frames', (tester) async {
      await loadFonts();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 200);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      var phase = 0.0;
      late StateSetter refresh;
      await tester.pumpWidget(
        app(
          RepaintBoundary(
            key: boundary,
            child: StatefulBuilder(
              builder: (context, setState) {
                refresh = setState;
                final skin = _skin(context, paint, flow);
                Widget box(ChatBubbleSkin s, bool mine, String text) =>
                    SizedBox(
                      width: 280,
                      height: 64,
                      child: DecoratedBox(
                        decoration: s.decoration(mine: mine, first: true),
                        child: CustomPaint(
                          foregroundPainter: _Frame(s, phase, mine),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                            child: Text(text),
                          ),
                        ),
                      ),
                    );
                return ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        box(skin.forOther(), false, '今晚八点集合。'),
                        box(skin, true, '收到，出发。'),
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
      expect(tester.takeException(), isNull);
      if (_dir.isEmpty) return;
      for (var i = 0; i < 60; i++) {
        refresh(() => phase = i / 60);
        await tester.pump();
        await tester.runAsync(() async {
          final image =
              await (boundary.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage(pixelRatio: 2);
          try {
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File(
              '$_dir/nightfall-$key-video/frame_${i.toString().padLeft(3, '0')}.png',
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

  // r5 hard rule: hovering never triggers the glitch. A real bubble on the
  // shared flow clock, recorded for 10 s; the mouse hovers over it from 4.4 s
  // to 6.4 s (between two scheduled bursts) and nothing extra happens.
  testWidgets('nightfall r6 hover recording', (tester) async {
    await loadFonts();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 220);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    final clock = ChatBubbleFlowClock();
    final cursor = ValueNotifier<Offset?>(null);
    addTearDown(cursor.dispose);
    await tester.pumpWidget(
      app(
        RepaintBoundary(
          key: boundary,
          child: Builder(
            builder: (context) => ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: ChatBubbleFlowScope(
                clock: clock,
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 48, 24, 0),
                      child: ChatMessageBubble(
                        incoming: false,
                        sender: '我',
                        time: '21:04',
                        sentAt: DateTime.now().subtract(
                          const Duration(hours: 1),
                        ),
                        privateConversation: true,
                        skin: _skin(
                          context,
                          paintNightfallSignal,
                          paintNightfallSignalFlow,
                        ),
                        child: const Text('收到，五分钟后出发，到了先在外围待命。'),
                      ),
                    ),
                    ValueListenableBuilder<Offset?>(
                      valueListenable: cursor,
                      builder: (context, at, _) => at == null
                          ? const Positioned(
                              left: 24,
                              top: 14,
                              child: Text('固定节拍：约 1.7 秒、4.2 秒、6.7 秒、9.2 秒各一次'),
                            )
                          : Positioned(
                              left: at.dx - 2,
                              top: at.dy - 2,
                              child: const Text('▲ 悬停中'),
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
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (final v in tester.widgetList<ChatBubbleVisibility>(
      find.byType(ChatBubbleVisibility),
    )) {
      v.onChanged(true);
    }
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(2, 2));
    final target = tester.getCenter(find.byType(ChatMessageBubble));
    for (var i = 0; i < 120; i++) {
      final seconds = i / 12;
      final hovering = seconds >= 4.4 && seconds < 6.4;
      await mouse.moveTo(hovering ? target : const Offset(2, 2));
      cursor.value = hovering ? target : null;
      await tester.pump(const Duration(microseconds: 83333));
      expect(tester.takeException(), isNull);
      if (_dir.isEmpty) continue;
      await tester.runAsync(() async {
        final image =
            await (boundary.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File(
            '$_dir/nightfall-r6-hover/frame_${i.toString().padLeft(3, '0')}.png',
          );
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
        } finally {
          image.dispose();
        }
      });
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
