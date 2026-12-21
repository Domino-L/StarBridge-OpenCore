// 天色 (D957/D963) board captures from the product painter
// (lib/features/common/chat_bubble_sky.dart): sender local time, seven parts
// of the day, two time zones in one chat, motion frames of the strip. PNGs only when
// STARBRIDGE_TEST_VISUAL_DIR is set.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sky.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';


const segName = {
  SkySegment.dawn: '清晨',
  SkySegment.morning: '上午',
  SkySegment.noon: '正午',
  SkySegment.afternoon: '午后',
  SkySegment.dusk: '黄昏',
  SkySegment.evening: '入夜',
  SkySegment.night: '深夜',
};

/// The product skin with its strip drawn at [phase] on the plate, still:
/// captures need no flow clock.
ChatBubbleSkin skyBubble(DateTime utc, Duration offset, bool dark, {double phase = .1, required bool incoming}) {
  final base = skyBubbleSkin(
    dark: dark,
    sentAt: utc,
    offset: offset,
    incoming: incoming,
    timeColor: dark ? const Color(0xFFA9B4CF) : const Color(0xFF66708E),
  );
  final plate = base.paintPlate!;
  final strip = base.motion!.flowPaint!;
  return ChatBubbleSkin(
    ownFill: base.ownFill,
    ownBorder: base.ownBorder,
    otherFill: base.otherFill,
    otherBorder: base.otherBorder,
    timeColor: base.timeColor,
    radius: base.radius,
    tailRadius: base.tailRadius,
    continuedRadius: base.continuedRadius,
    padding: base.padding,
    plateGradient: base.plateGradient,
    paintPlate: (canvas, outline, t) {
      plate(canvas, outline, t);
      strip(canvas, outline, phase);
    },
  );
}

DateTime senderClock(DateTime utc, Duration offset) => skySenderClock(utc, offset);
Seg segAt(DateTime clock) => skySegmentAt(clock);
typedef Seg = SkySegment;

// ------------------------------------------------------------------ capture

Future<void> _shoot(WidgetTester tester, GlobalKey key, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  if (_dir.isEmpty) return;
  await tester.runAsync(() async {
    final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_dir/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

String hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// The reader sits in UTC+8 (the times in the list are the reader's own, as today).
const reader = Duration(hours: 8);

Widget bubble(bool dark, DateTime utc, Duration senderOffset, bool incoming, String text,
    {double phase = .1, bool hint = false}) {
  final local = senderClock(utc, reader);
  final there = senderClock(utc, senderOffset);
  final skin = skyBubble(utc, senderOffset, dark, phase: phase, incoming: incoming);
  final b = ChatMessageBubble(
    incoming: incoming,
    sender: incoming ? '北境' : '我',
    time: hhmm(local),
    sentAt: utc,
    skin: skin,
    child: Text(text),
  );
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: !hint
        ? b
        : Stack(clipBehavior: Clip.none, children: [
            b,
            // hover on the time: the sender's own clock, in plain words
            Positioned(
              left: 64,
              bottom: -30,
              child: Builder(builder: (context) => DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF2A3340) : const Color(0xFF3A4452),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text('对方当地 ${hhmm(there)}（${segName[segAt(there)]}）',
                      style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              )),
            ),
          ]),
  );
}

Widget page(String title, List<Widget> rows) => Builder(
  builder: (context) => ColoredBox(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [Text(title, style: Theme.of(context).textTheme.titleSmall), ...rows],
      ),
    ),
  ),
);

Future<void> shootPage(WidgetTester tester, String name, Size size, AppearanceMode mode, Widget child) async {
  await loadFonts();
  debugDisableShadows = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(app(RepaintBoundary(key: key, child: child), mode));
  await tester.pumpAndSettle();
  await _shoot(tester, key, name);
  debugDisableShadows = true;
}

// One evening chat between the reader (UTC+8, late night) and 北境 in
// Saskatchewan (UTC-6, morning): the same instants, two skies.
final _t0 = DateTime.utc(2026, 12, 13, 15, 38); // 23:38 for the reader, 09:38 for 北境
const north = Duration(hours: -6);

List<Widget> conversation(bool dark, {double phase = .1, bool hint = true}) => [
  bubble(dark, _t0, north, true, '早！刚起来，今天下午有空一起跑货吗？', phase: phase, hint: hint),
  const SizedBox(height: 26),
  bubble(dark, _t0.add(const Duration(minutes: 1)), reader, false, '我这边快半夜了，明晚可以。', phase: phase),
  bubble(dark, _t0.add(const Duration(minutes: 2)), north, true, '好，那我先把船修好。', phase: phase),
  bubble(dark, _t0.add(const Duration(minutes: 3)), reader, false, '今晚双子座流星雨，我出去看一眼就睡了。', phase: phase),
];

void main() {
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final dark = mode == AppearanceMode.dark;
    testWidgets('two time zones ${mode.name}', (tester) => shootPage(tester, 'sky2-two-zones-${mode.name}.png',
        const Size(720, 530), mode,
        page('天色 · 两人不同时区（北境在 UTC−6 上午，我在 UTC+8 深夜）· ${dark ? '深色' : '浅色'}', conversation(dark))));

    // the seven segments of a sender's day, all sent by 我 in UTC+8
    testWidgets('seven segments ${mode.name}', (tester) => shootPage(tester, 'sky2-seven-${mode.name}.png',
        const Size(720, 860), mode,
        page('天色 · 七段（按发送者当地时间）· ${dark ? '深色' : '浅色'}', [
          for (final (h, m) in [(5, 50), (8, 40), (12, 20), (15, 30), (18, 5), (20, 30), (23, 40)])
            bubble(dark, DateTime.utc(2026, 12, 13, h, m).subtract(reader), reader, false,
                '${segName[segAt(DateTime(2026, 12, 13, h, m))]} · 当地 ${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}'),
        ])));

    // short message and a full-moon night (12-24 is full in 2026), the rare halo
    testWidgets('short and full moon ${mode.name}', (tester) => shootPage(tester, 'sky2-short-${mode.name}.png',
        const Size(720, 300), mode,
        page('天色 · 短消息、满月夜 · ${dark ? '深色' : '浅色'}', [
          bubble(dark, DateTime.utc(2026, 12, 24, 14, 30), reader, false, '好'),
          bubble(dark, DateTime.utc(2026, 12, 24, 14, 31), north, true, '嗯'),
        ])));
  }

  // in-game menu and reduce-motion: the same sky, still (phase fixed, no meteor)
  testWidgets('static', (tester) => shootPage(tester, 'sky2-static-dark.png', const Size(720, 530),
      AppearanceMode.dark, page('天色 · 游戏内菜单 / 减少动效（静态）', conversation(true, phase: 0, hint: false))));

  // motion: clouds drift in 北境's morning, stars twinkle and a meteor crosses in my night
  testWidgets('motion frames', (tester) async {
    await loadFonts();
    debugDisableShadows = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 300);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey();
    var phase = 0.0;
    late StateSetter refresh;
    await tester.pumpWidget(app(
      RepaintBoundary(
        key: key,
        child: StatefulBuilder(builder: (context, setState) {
          refresh = setState;
          return page('', [
            bubble(true, _t0, north, true, '早！刚起来，今天下午有空一起跑货吗？', phase: phase),
            bubble(true, _t0.add(const Duration(minutes: 3)), reader, false, '今晚双子座流星雨，我出去看一眼就睡了。', phase: phase),
          ]);
        }),
      ),
      AppearanceMode.dark,
    ));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      refresh(() => phase = .2 + i * .035);
      await tester.pump();
      await _shoot(tester, key, 'sky2-motion/frame_${i.toString().padLeft(2, '0')}.png');
    }
    debugDisableShadows = true;
  });

  test('segments and text contrast', () {
    expect(segAt(DateTime(2026, 1, 1, 6)), Seg.dawn);
    expect(segAt(DateTime(2026, 1, 1, 23)), Seg.night);
    expect(segAt(senderClock(_t0, north)), Seg.morning);
    expect(segAt(senderClock(_t0, reader)), Seg.night);
    // body text on every sky stays readable (dark theme light text, light theme dark text)
    double lum(Color c) => c.computeLuminance();
    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (math.max(x, y) + .05) / (math.min(x, y) + .05);
    }
    for (final seg in Seg.values) {
      for (final dark in [true, false]) {
        final s = skyColors(seg, dark);
        final text = dark ? const Color(0xFFE6EDF5) : const Color(0xFF17202B);
        for (final c in [s.top, s.bottom]) {
          expect(ratio(text, c), greaterThanOrEqualTo(4.5), reason: '$seg dark=$dark $c');
        }
      }
    }
  });
}
