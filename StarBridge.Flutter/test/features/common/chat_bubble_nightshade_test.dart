import 'package:flutter/foundation.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_flow.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_layers.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_visibility.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_nightshade.dart';
import 'package:starbridge_flutter/features/common/chat_reply_widgets.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../../support/decoration_clearance.dart';
import '../friends/social_layout_test.dart' show app, loadFonts;

Widget sample(String id, bool incoming, {DateTime? sent, Widget? body}) =>
    Builder(
      builder: (context) => ChatMessageBubble(
        incoming: incoming,
        sender: 'Pilot',
        time: '12:34',
        sentAt: sent,
        avatarWidget: const SizedBox.square(dimension: 36),
        skin: resolveChatBubbleSkin('bubble.$id', context)!,
        child: body ?? const Text('Ready for departure'),
      ),
    );

Future<String> pixels(WidgetTester t, GlobalKey key) async {
  final box = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await t.runAsync(() async {
    final image = await box.toImage(pixelRatio: 3);
    try {
      return sha256
          .convert((await image.toByteData())!.buffer.asUint8List())
          .toString();
    } finally {
      image.dispose();
    }
  }))!;
}

Future<void> showBubbles(
  WidgetTester t,
  Widget child, {
  bool reduced = false,
  bool flow = false,
}) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await t.pumpWidget(
    app(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
          child: ChatBubbleFlowScope(
            clock: ChatBubbleFlowClock(enabled: flow),
            child: Center(child: child),
          ),
        ),
      ),
    ),
  );
  await t.pump();
  for (final v in t.widgetList<ChatBubbleVisibility>(
    find.byType(ChatBubbleVisibility),
  )) {
    v.onChanged(true);
  }
  await t.pump();
}

void main() {
  for (final incoming in [false, true]) {
    testWidgets('nightshade decoration clearance (incoming: $incoming)', (
      t,
    ) async {
      await showBubbles(
        t,
        sample('nightshade', incoming, sent: DateTime.now()),
      );
      void check(bool entering) {
        expectBubbleDecorationClearance(
          t,
          body: find.byType(LayeredBody),
          timestamp: find.text('12:34'),
          entering: entering,
        );
      }

      // Two intentional cuts cross plain text only during its reveal.
      await t.pump(const Duration(milliseconds: 375));
      check(true);
      await t.pump(const Duration(milliseconds: 375));
      check(false);
      expect(find.text('Ready for departure'), findsOneWidget);
    });
  }

  for (final lines in [1, 12]) {
    testWidgets('flow retains the static plate across a cycle ($lines lines)', (
      t,
    ) async {
      await showBubbles(
        t,
        SizedBox(
          width: 420,
          child: sample(
            'nightshade',
            lines > 1,
            sent: DateTime.now(),
            body: Text(List.filled(lines, 'Ready').join('\n')),
          ),
        ),
        flow: true,
      );
      final timeline = t.widget<BubbleTimeline>(find.byType(BubbleTimeline));
      expect(timeline.entry.value, lessThan(1));
      await t.pump(const Duration(milliseconds: 750));
      expect(timeline.entry.value, 1);
      final flow = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is ChatBubbleFlowPainter,
      );
      final layers = find.ancestor(
        of: flow,
        matching: find.byType(CustomPaint),
      );
      // Painting a boundary replaces its first recorded picture. Unlike
      // asymmetric counts this distinguishes parent-only from child paints.
      PictureLayer recording(Finder layer) {
        final boundary =
            t.renderObject<RenderCustomPaint>(layer).parent!
                as RenderRepaintBoundary;
        return boundary.debugLayer!.firstChild! as PictureLayer;
      }

      final surface = recording(layers.first);
      final rear = recording(layers.at(1));
      var stroke = recording(flow);
      var split = false;
      for (var i = 0; i < 50; i++) {
        await t.pump(const Duration(milliseconds: 100));
        expect(recording(layers.first), same(surface));
        final next = recording(flow);
        expect(next, isNot(same(stroke)));
        stroke = next;
        final phase = timeline.phase.value!;
        if (phase > .36 && phase < .44) {
          expect(recording(layers.at(1)), isNot(same(rear)));
          split = true;
        } else if (!split) {
          expect(recording(layers.at(1)), same(rear));
        }
      }
      expect(split, isTrue);
      await t.pumpWidget(const SizedBox());
    });
  }

  // Raw 3x RGBA close-ups on 19e427d74 with Flutter's test font. Verdict
  // changed on purpose in D1370 and is pinned in chat_bubble_verdict_test.
  const baseline = <String, String>{
    'nightfall-signal':
        '6dbaa80fd54ed1a44abfb0bef9b3b43fbbb06527c4fc2d6e1c0927db225a6124',
    'carbon':
        'b245ec7c42c030dce3958b07577b60704427b58dd1963c331fdaaae1f5502a18',
    'nebula':
        '4e8846f257f87e2e404a39eac396b798ac7ec296be8277ab5f981557decd229d',
  };
  for (final skin in baseline.entries) {
    testWidgets('unchanged close-up ${skin.key}', (t) async {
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
                  children: [sample(skin.key, false), sample(skin.key, true)],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final hash = await pixels(t, key);
      expect(hash, skin.value);
    });
  }

  for (final incoming in [false, true]) {
    testWidgets(
      'entry stops at 750ms and matches static and reduced, incoming=$incoming',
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
                  'nightshade',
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
          await t.pump(const Duration(milliseconds: 375));
          expect(timeline.entry.value, mode == 'entry' ? 0.5 : 1);
          final middle = await pixels(t, key);
          await t.pump(const Duration(milliseconds: 375));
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
  testWidgets(
    'four idle messages share one five-second ticker, oldest stays still',
    (t) async {
      final keys = List.generate(4, (_) => GlobalKey());
      await showBubbles(
        t,
        Column(
          children: [
            for (int i = 0; i < 4; i++)
              RepaintBoundary(
                key: keys[i],
                child: SizedBox(
                  width: 420,
                  child: sample(
                    'nightshade',
                    i.isOdd,
                    sent: DateTime(2020, 1, 4 - i),
                  ),
                ),
              ),
          ],
        ),
        flow: true,
      );
      await t.pump();
      final slots = t
          .widgetList<BubbleTimeline>(find.byType(BubbleTimeline))
          .map((w) => w.phase)
          .toList();
      expect(slots, hasLength(4));

      final hashes = [for (final k in keys) await pixels(t, k)];
      await t.pump(const Duration(seconds: 2));
      expect(t.binding.transientCallbackCount, 1);
      for (int i = 0; i < 4; i++) {
        expect(slots[i].value, i == 3 ? isNull : closeTo(.4, .0001));
        expect(
          await pixels(t, keys[i]),
          i == 3 ? equals(hashes[i]) : isNot(hashes[i]),
        );
      }
      await t.pumpWidget(const SizedBox());
      expect(t.binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'two visual copies exclude gestures, focus, semantics and tickers',
    (t) async {
      await t.pumpWidget(
        app(
          Center(
            child: const NightshadeLayers().body(
              const Text('Plain'),
              false,
              .6,
            ),
          ),
        ),
      );
      await t.pump();
      final copies = find.text('Plain');
      expect(copies, findsNWidgets(3));
      expect(find.bySemanticsLabel('Plain'), findsOneWidget);
      for (final i in [1, 2]) {
        final context = t.element(copies.at(i));
        expect(TickerMode.valuesOf(context).enabled, isFalse);
        expect(
          context.findAncestorWidgetOfExactType<IgnorePointer>()!.ignoring,
          isTrue,
        );
        expect(
          context.findAncestorWidgetOfExactType<ExcludeSemantics>()!.excluding,
          isTrue,
        );
        expect(
          context.findAncestorWidgetOfExactType<ExcludeFocus>()!.excluding,
          isTrue,
        );
      }
    },
  );
  testWidgets('rich links, images, mentions and nested global keys only fade', (
    t,
  ) async {
    final key = GlobalKey();
    var taps = 0;
    for (final body in <Widget>[
      const Text('https://example.invalid'),
      const Text.rich(TextSpan(text: 'link')),
      const RawImage(),
      const ChatMentionText('@Pilot'),
      Column(children: [Text('key', key: key)]),
      Text('root', key: key),
      GestureDetector(onTap: () => taps++, child: const Text('Open')),
    ]) {
      final fade = const NightshadeLayers().body(body, true, .45) as Opacity;
      expect(fade.child, same(body));
      expect(fade.opacity, inExclusiveRange(0, 1));
      await t.pumpWidget(app(Center(child: fade)));
      await t.pump();
      expect(find.byWidget(body), findsOneWidget);
    }
    await t.tap(find.text('Open'));
    expect(taps, 1);
  });
  testWidgets(
    'mirrored rim ornaments clear incoming body and time on Windows',
    (t) async {
      await loadFonts();
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        for (final text in [
          'OK',
          'Ready for departure',
          'Two lines\nof text',
        ]) {
          await showBubbles(t, sample('nightshade', true, body: Text(text)));
          final plate = find
              .ancestor(
                of: find.byType(LayeredBody),
                matching: find.byType(CustomPaint),
              )
              .first;
          final bounds = t.getRect(plate);
          final w = bounds.width, h = bounds.height;
          final labels = [
            for (final value in [text, '12:34'])
              for (final box
                  in t
                      .renderObject<RenderParagraph>(find.text(value))
                      .getBoxesForSelection(
                        TextSelection(
                          baseOffset: 0,
                          extentOffset: value.length,
                        ),
                      ))
                box.toRect().shift(
                  t.getTopLeft(find.text(value)) - bounds.topLeft,
                ),
          ];
          // Work in the painter's local (outgoing) coordinates. Split diagonal
          // strokes into short bounds so empty corners of a large AABB do not count.
          void clear(String name, Rect rect) {
            final mirrored = Rect.fromLTRB(
              w - rect.right,
              rect.top,
              w - rect.left,
              rect.bottom,
            );
            for (final label in labels) {
              expect(
                mirrored.overlaps(label),
                isFalse,
                reason: '$name: $mirrored vs $label',
              );
            }
          }

          void stroke(String name, Offset a, Offset b, double radius) {
            final count = (a - b).distance.ceil();
            for (int i = 0; i < count; i++) {
              clear(
                name,
                Rect.fromPoints(
                  Offset.lerp(a, b, i / count)!,
                  Offset.lerp(a, b, (i + 1) / count)!,
                ).inflate(radius),
              );
            }
          }

          stroke('blade', const Offset(1, 14), const Offset(14, 1), 1.5);
          clear('teeth and top blade', Rect.fromLTWH(14, 0, w - 14, 8));
          for (int i = 0; i < 3; i++) {
            final x = 9.0 + 5 * i;
            stroke(
              'slash',
              Offset(x, h - 3),
              NightshadeLayers.slashTip(bounds.size, true, i),
              1,
            );
          }
          clear(
            'rivet',
            Rect.fromCircle(center: Offset(w - 9, h - 9), radius: 4.15),
          );
          final skin = t
              .widget<ChatMessageBubble>(find.byType(ChatMessageBubble))
              .skin!;
          final outline = skin.shape!(
            RRect.fromRectAndRadius(
              (Offset.zero & bounds.size).deflate(.5),
              Radius.zero,
            ),
          );
          for (final shift in [
            const Offset(-3, 2),
            const Offset(-6, 4),
            const Offset(-8, 5),
          ]) {
            final edge = outline.shift(shift).computeMetrics().first;
            for (double i = 0; i < edge.length; i += .5) {
              clear(
                'echo',
                Rect.fromCircle(
                  center: edge.getTangentForOffset(i)!.position,
                  radius: .5,
                ),
              );
            }
          }
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
