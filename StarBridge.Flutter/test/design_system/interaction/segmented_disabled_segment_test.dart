import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch2_test.dart' show app;

// 11-28: a choice that does not apply (the retired Japan download line) is
// greyed out with a reason, never hidden, and never activates.
void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('$suite greyed segment shows, cannot be chosen, others still work', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      try {
        final chosen = <String>[];
        await tester.pumpWidget(
          app(
            Material(
              child: StarBridgeSegmentedControl<String>(
                segments: const [
                  StarBridgeSegment(value: 'auto', label: 'Auto'),
                  StarBridgeSegment(value: 'hk', label: 'Hong Kong'),
                  StarBridgeSegment(value: 'jp', label: 'Japan', enabled: false),
                ],
                value: 'auto',
                onChanged: chosen.add,
              ),
            ),
            suite: suite,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Japan'), findsOneWidget);
        await tester.tap(find.text('Japan'), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(chosen, isEmpty, reason: 'a greyed segment never activates');
        final japan = tester
            .getSemantics(find.bySemanticsLabel('Japan'))
            .getSemanticsData();
        expect(japan.flagsCollection.isEnabled, Tristate.isFalse);
        final hongKong = tester
            .getSemantics(find.bySemanticsLabel('Hong Kong'))
            .getSemanticsData();
        expect(hongKong.flagsCollection.isEnabled, Tristate.isTrue);
        await tester.tap(find.text('Hong Kong'));
        await tester.pumpAndSettle();
        expect(chosen, ['hk']);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    });
  }
}
