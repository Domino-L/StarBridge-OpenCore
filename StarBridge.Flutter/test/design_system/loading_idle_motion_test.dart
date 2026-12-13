import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/frame_governor.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/features/common/organization_activity_shelf_states.dart';
import 'package:starbridge_flutter/features/communities/community_chat_holo_effects.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction/interaction_batch3i_test.dart' show scopedApp;

void main() {
  // Real asset IO: load once outside the fake-async test zone.
  setUpAll(ScmSuccessMotion.verifyArtwork);
  final suite = InteractionSuite.values.firstWhere(
    (value) => value != InteractionSuite.standard,
  );
  final cases = <String, Widget>{
    'page breath': const StarBridgePageState.loading(),
    'activity skeleton': const ActivityShelfSkeleton('schedule'),
    'chat skeleton': const CommunityChatHoloSkeleton(),
    'brand waiting': const ScmSuccessMotion(play: false, loading: true),
  };
  for (final entry in cases.entries) {
    testWidgets(
      '${entry.key} pauses background and invisible frames then resumes',
      (t) async {
        final motion = ValueNotifier(true);
        debugDecorativeMotionOverride = motion;
        addTearDown(() {
          debugDecorativeMotionOverride = null;
          motion.dispose();
        });
        Future<void> show(bool visible) => t.pumpWidget(
          scopedApp(TickerMode(enabled: visible, child: entry.value), suite),
        );
        await show(true);
        // The shared artwork future completes across the real and fake zones,
        // one hop at a time.
        for (var hop = 0; hop < 5; hop++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await t.pump();
        }
        await t.pump(const Duration(milliseconds: 50));
        expect(t.binding.transientCallbackCount, greaterThan(0));
        motion.value = false;
        await t.pump();
        expect(t.binding.transientCallbackCount, 0);
        motion.value = true;
        await t.pump();
        expect(t.binding.transientCallbackCount, greaterThan(0));
        await show(false);
        await t.pump(const Duration(seconds: 2));
        expect(t.binding.transientCallbackCount, 0);
        await show(true);
        await t.pump();
        expect(t.binding.transientCallbackCount, greaterThan(0));
        await t.pumpWidget(const SizedBox());
      },
    );
  }
}
