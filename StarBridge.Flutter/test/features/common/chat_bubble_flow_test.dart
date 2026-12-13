import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_flow.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_motion.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_visibility.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show app;

void main() {
  testWidgets(
    'a bubble joining mid-cycle settles before a quiet-on-join flow paints',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final clock = ChatBubbleFlowClock();
      final first = clock.createSlot();
      final late = clock.createSlot();
      var painted = false;
      bool paintsNow() {
        painted = false;
        final recorder = ui.PictureRecorder();
        ChatBubbleFlowPainter(
          phase: late,
          color: const Color(0xFFFFFFFF),
          radius: BorderRadius.zero,
          cut: 0,
          shape: null,
          flowPaint: (_, _, _) => painted = true,
          quietOnJoin: true,
        ).paint(Canvas(recorder), const Size(200, 60));
        recorder.endRecording().dispose();
        return painted;
      }

      try {
        first.update(
          visible: true,
          enabled: true,
          sentAt: DateTime.utc(2026, 1, 1),
        );
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1750));
        expect(first.value, closeTo(.35, 1e-9));
        // Joins while the others are at .35, right before a 夜幕之声 burst.
        late.update(
          visible: true,
          enabled: true,
          sentAt: DateTime.utc(2026, 1, 2),
        );
        await tester.pump();
        expect(late.value, closeTo(.35, 1e-9));
        expect(late.settled, isFalse);
        expect(paintsNow(), isFalse);
        await tester.pump(const Duration(milliseconds: 500));
        expect(late.settled, isFalse);
        expect(paintsNow(), isFalse);
        await tester.pump(const Duration(milliseconds: 200));
        expect(late.settled, isTrue);
        expect(paintsNow(), isTrue);
        // The bubble that was already flowing is settled and keeps painting.
        expect(first.settled, isTrue);
      } finally {
        first.dispose();
        late.dispose();
      }
    },
  );

  testWidgets(
    // D392 (user 11-28): at most three bubbles move, was six.
    'one five-second ticker keeps three stable slots and fills by time',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final clock = ChatBubbleFlowClock();
      final slots = List.generate(10, (_) => clock.createSlot());
      var disposedSix = false;
      void report(int i, {bool visible = true, bool enabled = true}) {
        slots[i].update(
          visible: visible,
          enabled: enabled,
          sentAt: DateTime.utc(2026, 1, 1, 0, i),
        );
      }

      try {
        for (var i = 0; i <= 6; i++) {
          report(i);
        }
        report(7, visible: false);
        report(8, enabled: false);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1250));
        expect(binding.transientCallbackCount, 1);
        expect(slots.map((slot) => slot.value), [
          null,
          null,
          null,
          null,
          .25,
          .25,
          .25,
          null,
          null,
          null,
        ]);
        await tester.pump(const Duration(seconds: 5));
        expect(slots[6].value, .25);

        report(9);
        await tester.pump();
        expect(slots[9].value, isNull);
        expect(slots[4].value, .25);

        slots[6].dispose();
        disposedSix = true;
        await tester.pump();
        expect(slots[9].value, .25);
        expect(slots[3].value, isNull);
        report(5, visible: false);
        await tester.pump();
        expect(slots[5].value, isNull);
        expect(slots[3].value, .25);

        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        expect(slots[9].value, isNull);
        expect(binding.transientCallbackCount, 0);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(slots[9].value, 0);
        expect(binding.transientCallbackCount, 1);
      } finally {
        for (var i = 0; i < slots.length; i++) {
          if (i != 6 || !disposedSix) slots[i].dispose();
        }
      }
      await tester.pump();
      expect(binding.transientCallbackCount, 0);
    },
  );

  testWidgets(
    'unconfirmed and untimed bubbles count as newest; equal times follow position',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final clock = ChatBubbleFlowClock();
      // Five bubbles, top (0) to bottom (4) of a chat list. Created bottom
      // first, as a reversed list mounts them, so creation order cannot stand
      // in for list position. (D392: three slots, was eight bubbles for six.)
      final byIndex = <int, ChatBubbleFlowSlot>{};
      for (var i = 4; i >= 0; i--) {
        byIndex[i] = clock.createSlot();
      }
      final slots = [for (var i = 0; i < 5; i++) byIndex[i]!];
      DateTime at(int minute) => DateTime.utc(2026, 1, 1, 0, minute);
      // 1 and 2 share a time and compete for the third slot. 3 is a local
      // message without a time. 4 is still sending: its local queue time is
      // the oldest of all, yet it must count as the newest.
      final rows = <({DateTime? time, bool unconfirmed})>[
        (time: at(1), unconfirmed: false),
        (time: at(2), unconfirmed: false),
        (time: at(2), unconfirmed: false),
        (time: null, unconfirmed: false),
        (time: at(0), unconfirmed: true),
      ];
      List<int> running() => [
        for (var i = 0; i < slots.length; i++)
          if (slots[i].value != null) i,
      ];
      try {
        for (var i = slots.length - 1; i >= 0; i--) {
          final y = 100.0 * (i + 1);
          slots[i]
            ..position = (() => y)
            ..update(
              visible: true,
              enabled: true,
              sentAt: rows[i].time,
              unconfirmed: rows[i].unconfirmed,
            );
        }
        await tester.pump();
        await tester.pump();
        // 4 and 3, and of the equal pair the lower bubble 2.
        expect(running(), [2, 3, 4]);

        // Scrolling moves every bubble; the ones already running keep their
        // slots, and a newer time for bubble 1 does not evict anyone.
        for (var i = 0; i < slots.length; i++) {
          final y = 2000.0 - 100.0 * i;
          slots[i].position = (() => y);
        }
        slots[1].update(visible: true, enabled: true, sentAt: at(9));
        await tester.pump();
        expect(running(), [2, 3, 4]);

        // Bubble 4 is confirmed and keeps its slot; when 3 scrolls away, the
        // vacancy goes to bubble 1, now the newest waiting.
        slots[4].update(visible: true, enabled: true, sentAt: at(0));
        slots[3].update(visible: false, enabled: true, sentAt: null);
        await tester.pump();
        expect(running(), [1, 2, 4]);
      } finally {
        for (final slot in slots) {
          slot.dispose();
        }
      }
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  testWidgets('hovering never restarts the flow or replays the entrance', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = ChatBubbleFlowClock();
    await tester.pumpWidget(
      app(
        ChatBubbleFlowScope(
          clock: clock,
          child: Center(
            child: _bubble(
              'bubble.nightshade',
              sentAt: DateTime.now().subtract(const Duration(hours: 1)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester
        .widget<ChatBubbleVisibility>(find.byType(ChatBubbleVisibility))
        .onChanged(true);
    await tester.pump(const Duration(milliseconds: 900));
    final before = _painters(tester).single.phase.value!;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byType(ChatMessageBubble)));
    await tester.pump(const Duration(milliseconds: 100));
    final after = _painters(tester).single.phase.value!;
    // The shared clock keeps running: no reset to the start of a cycle
    // (where a burst could sit) and no jump.
    final step = (after - before) % 1;
    expect(step, inExclusiveRange(0, .1), reason: 'phase $before -> $after');
    await mouse.moveTo(const Offset(1, 1));
    await tester.pump(const Duration(milliseconds: 100));
    final out = _painters(tester).single.phase.value!;
    expect((out - after) % 1, inExclusiveRange(0, .1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an hour-old message still flows (user 11-30: no 5 minutes)', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = ChatBubbleFlowClock();
    await tester.pumpWidget(
      app(
        ChatBubbleFlowScope(
          clock: clock,
          child: _bubble(
            'bubble.nightshade',
            sentAt: DateTime.now().subtract(const Duration(hours: 1)),
          ),
        ),
      ),
    );
    // It keeps flowing, so the tree never settles.
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester
        .widget<ChatBubbleVisibility>(find.byType(ChatBubbleVisibility))
        .onChanged(true);
    await tester.pump(const Duration(seconds: 1));
    expect(_painters(tester).single.phase.value, isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('visibility reports, reduced motion and TickerMode gate flow', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = ChatBubbleFlowClock();
    final settings = ValueNotifier((reduce: true, tick: true));
    addTearDown(settings.dispose);
    await tester.pumpWidget(
      app(
        ChatBubbleFlowScope(
          clock: clock,
          child: ValueListenableBuilder(
            valueListenable: settings,
            builder: (context, value, child) => TickerMode(
              enabled: value.tick,
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(disableAnimations: value.reduce),
                child: child!,
              ),
            ),
            child: _bubble('bubble.nightshade'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    void report(bool visible) => tester
        .widget<ChatBubbleVisibility>(find.byType(ChatBubbleVisibility))
        .onChanged(visible);
    double? phase() => _painters(tester).single.phase.value;
    report(true);
    expect(phase(), isNull);
    settings.value = (reduce: false, tick: true);
    await tester.pump();
    report(true);
    await tester.pump(const Duration(seconds: 1));
    expect(phase(), isNotNull);
    report(false);
    expect(phase(), isNull);
    report(true);
    await tester.pump();
    expect(phase(), isNotNull);
    settings.value = (reduce: true, tick: true);
    await tester.pump();
    expect(phase(), isNull);
    expect(tester.hasRunningAnimations, isFalse);
    settings.value = (reduce: false, tick: false);
    await tester.pump();
    expect(phase(), isNull);
    expect(tester.hasRunningAnimations, isFalse);
    settings.value = (reduce: false, tick: true);
    await tester.pump();
    report(true);
    await tester.pump();
    expect(phase(), isNotNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
    'bubbles low in the window count as visible on a scaled display',
    (tester) async {
      // 150 % display scaling: the root view scales by the pixel ratio but its
      // size is logical. A row near the bottom must still count as visible.
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final reports = <bool>[];
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 80,
              child: ChatBubbleVisibility(
                onChanged: reports.add,
                child: const Center(child: Text('Lowest bubble')),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(reports, [true]);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('cached clipped rows do not claim slots in a reverse list', (
    tester,
  ) async {
    final clock = ChatBubbleFlowClock();
    final slots = List.generate(10, (_) => clock.createSlot());
    addTearDown(() {
      for (final slot in slots) {
        slot.dispose();
      }
    });
    await tester.pumpWidget(
      app(
        Center(
          child: SizedBox(
            height: 200,
            child: ListView.builder(
              reverse: true,
              scrollCacheExtent: const ScrollCacheExtent.pixels(420),
              itemExtent: 100,
              itemCount: slots.length,
              itemBuilder: (_, index) => ChatBubbleVisibility(
                onChanged: (visible) =>
                    slots[index].update(visible: visible, enabled: true),
                child: Center(child: Text('Row $index')),
              ),
            ),
          ),
        ),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    final cachedRows = find.byType(ChatBubbleVisibility, skipOffstage: false);
    expect(cachedRows.evaluate().length, greaterThan(2));
    expect(slots[0].value, isNotNull);
    expect(slots[1].value, isNotNull);
    expect(slots.skip(2).every((slot) => slot.value == null), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'three grouped bubbles have separate slots and repaint only flow',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var textPaints = 0;
      await tester.pumpWidget(
        app(
          ChatBubbleFlowScope(
            clock: ChatBubbleFlowClock(),
            child: Column(
              children: [
                for (var i = 0; i < 3; i++)
                  RepaintBoundary(
                    child: _bubble(
                      'bubble.nightshade',
                      continued: i != 0,
                      child: _PaintProbe(
                        onPaint: () => textPaints++,
                        child: const Text('Grouped text'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final visibility in tester.widgetList<ChatBubbleVisibility>(
        find.byType(ChatBubbleVisibility),
      )) {
        visibility.onChanged(true);
      }
      await tester.pump();
      // Finish all entrance paints before measuring an isolated flow frame.
      await tester.pump(const Duration(seconds: 1));
      final painters = _painters(tester).toList();
      expect(painters, hasLength(3));
      expect(painters.map((painter) => painter.phase).toSet(), hasLength(3));
      expect(painters.every((painter) => painter.phase.value != null), isTrue);
      double length(ChatBubbleFlowPainter painter) =>
          painter.outlineFor(const Size(140, 60)).computeMetrics().first.length;
      expect(length(painters[0]), isNot(closeTo(length(painters[1]), .01)));
      expect(length(painters[1]), length(painters[2]));
      final textBefore = textPaints;
      final phaseBefore = painters.first.phase.value;
      final flowLayer = tester.renderObject<RenderRepaintBoundary>(
        find.byWidgetPredicate(
          (widget) =>
              widget is RepaintBoundary &&
              widget.child is CustomPaint &&
              (widget.child! as CustomPaint).painter == painters.first,
        ),
      );
      final flowBefore = flowLayer.debugAsymmetricPaintCount;
      await tester.pump(const Duration(milliseconds: 100));
      expect(painters.first.phase.value, isNot(phaseBefore));
      expect(flowLayer.debugAsymmetricPaintCount, greaterThan(flowBefore));
      expect(textBefore, greaterThan(0));
      expect(textPaints, textBefore);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('3500 skins and legacy layout mount without flow', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      app(
        ChatBubbleFlowScope(
          clock: ChatBubbleFlowClock(),
          child: Column(
            children: [
              // D417: 星图 and 座舱 were retired; two still skins on sale.
              _bubble('bubble.contour'),
              _bubble('bubble.carbon'),
              _bubble('bubble.verdict', legacyLayout: true),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChatBubbleMotion), findsNothing);
    expect(_painters(tester), isEmpty);
  });

  testWidgets('a 5000 skin settles with the default widget-test clock', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(app(_bubble('bubble.verdict')));
    await tester.pumpAndSettle();
    expect(_painters(tester).single.phase.value, isNull);
    expect(tester.hasRunningAnimations, isFalse);
  });
}

Iterable<ChatBubbleFlowPainter> _painters(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
    .map((widget) => widget.painter)
    .whereType<ChatBubbleFlowPainter>();

Widget _bubble(
  String id, {
  bool continued = false,
  bool legacyLayout = false,
  DateTime? sentAt,
  Widget child = const Text('Test bubble'),
}) => Builder(
  builder: (context) => ChatMessageBubble(
    incoming: false,
    sender: 'Example',
    time: '12:00',
    compact: true,
    skin: ChatBubbleSkins.lookup(id, context),
    continued: continued,
    legacyLayout: legacyLayout,
    sentAt: sentAt,
    child: child,
  ),
);

class _PaintProbe extends SingleChildRenderObjectWidget {
  const _PaintProbe({required this.onPaint, required super.child});

  final VoidCallback onPaint;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPaintProbe(onPaint);
}

class _RenderPaintProbe extends RenderProxyBox {
  _RenderPaintProbe(this.onPaint);

  final VoidCallback onPaint;

  @override
  void paint(PaintingContext context, Offset offset) {
    onPaint();
    super.paint(context, offset);
  }
}
