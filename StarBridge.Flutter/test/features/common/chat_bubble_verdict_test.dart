import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_widgets.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_layers.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_verdict.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../../support/decoration_clearance.dart';
import '../friends/social_layout_test.dart' show app, loadFonts;
import 'chat_bubble_nightshade_test.dart' show pixels, sample, showBubbles;

void main() {
  for (final incoming in [false, true]) {
    testWidgets('verdict decoration clearance (incoming: $incoming)', (
      t,
    ) async {
      await showBubbles(t, sample('verdict', incoming, sent: DateTime.now()));
      for (final step in [275, 275]) {
        await t.pump(Duration(milliseconds: step));
        expectVerdictDecorationClearance(
          t,
          body: find.byType(LayeredBody),
          timestamp: find.text('12:34'),
        );
      }
      expect(find.text('Ready for departure'), findsOneWidget);
    });
  }

  for (final incoming in [false, true]) {
    testWidgets(
      'entry stops at 550ms and matches static and reduced, incoming=$incoming',
      (t) async {
        final frames = <String>[];
        for (final mode in ['entry', 'static', 'reduced']) {
          final key = GlobalKey();
          await showBubbles(
            t,
            RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 420,
                child: sample(
                  'verdict',
                  incoming,
                  sent: mode == 'static' ? null : DateTime.now(),
                ),
              ),
            ),
            reduced: mode == 'reduced',
            flow: mode == 'reduced',
          );
          final timeline = t.widget<BubbleTimeline>(
            find.byType(BubbleTimeline),
          );
          await t.pump(const Duration(milliseconds: 275));
          expect(timeline.entry.value, mode == 'entry' ? 0.5 : 1);
          final middle = await pixels(t, key);
          await t.pump(const Duration(milliseconds: 275));
          expect(timeline.entry.value, 1);
          expect(t.binding.transientCallbackCount, 0);
          expect(t.binding.hasScheduledFrame, isFalse);
          final last = await pixels(t, key);
          expect(middle, mode == 'entry' ? isNot(last) : equals(last));
          frames.add(last);
          await t.pumpWidget(const SizedBox());
        }
        expect(frames.toSet(), hasLength(1));
      },
    );
  }

  testWidgets('the clock repaints the seam glint, never the steel plate', (
    t,
  ) async {
    await showBubbles(
      t,
      SizedBox(
        width: 420,
        child: sample('verdict', true, sent: DateTime.now()),
      ),
      flow: true,
    );
    final timeline = t.widget<BubbleTimeline>(find.byType(BubbleTimeline));
    await t.pump(const Duration(milliseconds: 550));
    expect(timeline.entry.value, 1);
    final layers = find.ancestor(
      of: find.byType(LayeredBody),
      matching: find.byType(CustomPaint),
    );
    PictureLayer recording(int i) {
      final boundary =
          t.renderObject<RenderCustomPaint>(layers.at(i)).parent!
              as RenderRepaintBoundary;
      return boundary.debugLayer!.firstChild! as PictureLayer;
    }

    // Only the front layer may follow the clock; steel and shadow hold.
    final first = [for (var i = 0; i < 3; i++) recording(i)];
    final changed = <int>{};
    var glint = false;
    for (var i = 0; i < 50; i++) {
      await t.pump(const Duration(milliseconds: 100));
      for (var j = 0; j < 3; j++) {
        if (!identical(recording(j), first[j])) changed.add(j);
      }
      final phase = timeline.phase.value!;
      if (phase > .41 && phase < .49) glint = changed.isNotEmpty;
    }
    expect(changed, hasLength(1));
    expect(glint, isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('spine, seam and cap clear body and time on Windows', (t) async {
    await loadFonts();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      for (final incoming in [false, true]) {
        for (final text in [
          'OK',
          'Ready for departure',
          'Two lines\nof text',
          '我在新巴贝奇三号机库，船已经加满燃料，等你们到了一起出发去采矿点，路上注意海盗',
        ]) {
          await showBubbles(
            t,
            SizedBox(
              width: 420,
              child: sample('verdict', incoming, body: Text(text)),
            ),
          );
          final plate = find
              .ancestor(
                of: find.byType(LayeredBody),
                matching: find.byType(CustomPaint),
              )
              .first;
          expectVerdictClear(t, plate, [text, '12:34'], incoming);
        }
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Raw 3x RGBA close-up with Flutter's test font, D1370 乙.
  testWidgets('pinned close-up', (t) async {
    final key = GlobalKey();
    await t.pumpWidget(
      app(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 420,
              height: 240,
              child: Column(
                children: [sample('verdict', false), sample('verdict', true)],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(
      await pixels(t, key),
      '09984e6f4f471ac5cadc9e7a644dd728945956b02f3021c586c54b33762a4516',
    );
  });

  // Counter-example: text pushed under any painted part of the cap must be
  // caught, and the single-line box that the old whole-cap box wrongly hit
  // (its top 9.9 is below all ink) must stay clear.
  test('cap segments catch text placed under the cap', () {
    final g = VerdictGeometry(370, 40);
    List<String> hits(Rect label) => [
      for (final e in verdictBoxes(g).entries)
        if (e.value.overlaps(label)) e.key,
    ];
    Rect at(double x, double y) => Rect.fromLTWH(x - 2, y - 2, 4, 4);
    expect(hits(at(g.spineX - 20, g.barY)), contains('cap bar'));
    expect(hits(at(g.spineX - 16, g.foldY)), contains('cap fold'));
    expect(hits(at(g.spineX - 2.5, 5.1)), contains('cap knee'));
    expect(hits(at(g.foldEnd + 1.5, g.foldY + 1.5)), contains('cap knee'));
    expect(hits(at(g.seamX, 20)), contains('seam'));
    // A whole text line slid up so its top sits on the bar.
    expect(
      hits(const Rect.fromLTRB(14.1, 4, 356.1, 24.3)),
      containsAll(['cap bar', 'cap fold']),
    );
    // The long Chinese line that failed the old whole-cap box.
    expect(hits(const Rect.fromLTRB(14.1, 9.9, 356.1, 30.2)), isEmpty);
    // The menu's old 8px compact padding put text under the seam (P1-01).
    expect(hits(const Rect.fromLTRB(8, 8, 362, 28)), contains('seam'));
  });

  // P1-01: the in-game menu's compact layout keeps the same clearance.
  testWidgets('menu compact layout clears spine, seam and cap', (t) async {
    await loadFonts();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      for (final incoming in [false, true]) {
        for (final text in [
          '收到',
          'Two lines\nof text',
          '我在新巴贝奇三号机库，船已经加满燃料，等你们到了一起出发去采矿点，路上注意海盗',
        ]) {
          await t.pumpWidget(
            app(
              Center(
                child: SizedBox(
                  width: 340,
                  child: MenuChatMessage(
                    incoming: incoming,
                    sender: '远航者',
                    time: '20:15',
                    bubbleItem: 'bubble.verdict',
                    child: Text(text),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          final bubble = t.widget<ChatMessageBubble>(
            find.byType(ChatMessageBubble),
          );
          expect(bubble.compact && bubble.legacyLayout, isTrue);
          final plate = find
              .byWidgetPredicate(
                (w) =>
                    w is CustomPaint &&
                    '${w.painter.runtimeType}' == '_VerdictPainter',
              )
              .first;
          expectVerdictClear(t, plate, [text, '20:15'], incoming);
        }
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

/// Painter-local (outgoing) boxes of every Verdict mark, built from the
/// painter's own [VerdictGeometry] (stroke half-widths; blur tails excluded).
/// Spine; seam with its glow and red ticks; the cap split into the bar on
/// top, the red fold under it, and the 45° knee with the fold's drop. All
/// ink lies inside these boxes and the gaps between them hold none.
Map<String, Rect> verdictBoxes(VerdictGeometry g) {
  const e = VerdictGeometry.spineEdge / 2;
  const fold = VerdictGeometry.foldW * VerdictGeometry.glow / 2;
  const seam = VerdictGeometry.seamW * VerdictGeometry.glow / 2;
  const tick = VerdictGeometry.tickGap + .5;
  final reach = math.max(seam, VerdictGeometry.tickReach);
  return {
    'spine': Rect.fromLTRB(g.spineX - e, 0, g.w, g.h - 13),
    'seam': Rect.fromLTRB(
      g.seamX - reach,
      g.seamTop - tick,
      g.seamX + seam,
      g.seamEnd + tick,
    ),
    'cap bar': Rect.fromLTRB(
      g.spineX - VerdictGeometry.cap,
      g.barY - e,
      g.spineX,
      g.barY + e,
    ),
    'cap fold': Rect.fromLTRB(
      g.foldStart,
      g.foldY - fold,
      g.foldEnd,
      g.foldY + fold,
    ),
    'cap knee': Rect.fromLTRB(
      g.foldEnd - fold,
      0,
      g.w,
      g.foldY + VerdictGeometry.foldDrop + fold,
    ),
  };
}

/// Every Verdict mark stays clear of the [texts] laid out inside [plate];
/// boxes are mirrored for incoming bubbles like the painter.
void expectVerdictClear(
  WidgetTester t,
  Finder plate,
  List<String> texts,
  bool incoming,
) {
  final bounds = t.getRect(plate);
  final w = bounds.width;
  // Whole paragraphs that contain each text (the menu shows the time
  // inside a "sender · time" line); every one must be found.
  final paragraphs = [
    for (final value in texts)
      ...find
          .textContaining(value)
          .evaluate()
          .map((e) => e.findRenderObject()! as RenderParagraph),
  ];
  for (final value in texts) {
    expect(find.textContaining(value), findsWidgets, reason: value);
  }
  final labels = [
    for (final paragraph in paragraphs)
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      ))
        box.toRect().shift(
          paragraph.localToGlobal(Offset.zero) - bounds.topLeft,
        ),
  ];
  for (final MapEntry(key: name, value: rect) in verdictBoxes(
    VerdictGeometry(w, bounds.height),
  ).entries) {
    final onScreen = incoming
        ? Rect.fromLTRB(w - rect.right, rect.top, w - rect.left, rect.bottom)
        : rect;
    for (final label in labels) {
      expect(
        onScreen.overlaps(label),
        isFalse,
        reason: '$name: $onScreen vs $label (${texts.first})',
      );
    }
  }
}
