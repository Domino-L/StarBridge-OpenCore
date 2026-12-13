// D392 update (user, 11-28: "动态聊天气泡别人发的也该动，需要注意性能"):
// other people's moving skins move too (mirrored, half strength) under the
// one shared clock, and every moving bubble pauses while a list scrolls.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_flow.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sides.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

import 'package:starbridge_interaction/starbridge_interaction.dart';

void main() {
  testWidgets('a scrolling list pauses the shared clock and resumes in place', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = ChatBubbleFlowClock();
    final slot = clock.createSlot();
    slot.update(visible: true, enabled: true, sentAt: DateTime.now());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final moving = slot.value;
    expect(moving, isNotNull);

    final owner = Object();
    clock.hold(owner, true);
    expect(clock.paused, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(slot.value, moving, reason: 'no movement while scrolling');

    clock.hold(owner, false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(clock.paused, isFalse);
    expect(slot.value, isNot(moving), reason: 'moves again after scrolling');
    expect(
      (slot.value! - moving!) % 1,
      lessThan(.2),
      reason: 'resumes where it stopped instead of jumping',
    );
    slot.dispose();
    await tester.pump();
  });

  testWidgets('at most three bubbles move, own and others together', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = ChatBubbleFlowClock();
    final now = DateTime.now();
    final slots = [for (var i = 0; i < 6; i++) clock.createSlot()];
    for (final (i, slot) in slots.indexed) {
      slot.update(
        visible: true,
        enabled: true,
        sentAt: now.subtract(Duration(seconds: i)),
      );
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(slots.where((s) => s.value != null), hasLength(3));
    expect(
      slots.take(3).every((s) => s.value != null),
      isTrue,
      reason: 'the newest three move',
    );
    for (final slot in slots) {
      slot.dispose();
    }
  });

  testWidgets('another person\'s moving skin keeps its movement', (
    tester,
  ) async {
    final checked = <String>[];
    await tester.pumpWidget(
      scopedApp(
        Builder(
          builder: (context) {
            for (final id in [
              'bubble.nebula',
              'bubble.aurora',
              'bubble.nightshade',
            ]) {
              final own = resolveChatBubbleSkin(id, context)!;
              final other = own.forOther();
              expect(
                other.motion?.flowPaint != null ||
                    other.motion?.flowColor != null,
                isTrue,
                reason: '$id moves for others too',
              );
              if (own.motion?.flowPaint != null) {
                expect(
                  other.motion!.flowPaint,
                  isNot(same(own.motion!.flowPaint)),
                );
              }
              checked.add(id);
            }
            return const SizedBox();
          },
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(checked, isNotEmpty);
    expect(tester.takeException(), isNull);
  });
}
