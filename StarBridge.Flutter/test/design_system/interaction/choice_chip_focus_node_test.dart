// D572 (achievements line): a caller can own the chip's focus node to hand
// keyboard focus between layouts.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('${suite.name}: chip uses and swaps a caller focus node', (
      t,
    ) async {
      final first = FocusNode(), second = FocusNode();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      Widget chip(FocusNode node) => scopedApp(
        StarBridgeChoiceChip(
          label: 'Hall',
          selected: false,
          focusNode: node,
          onSelected: (_) {},
        ),
        suite,
      );
      await t.pumpWidget(chip(first));
      await t.pumpAndSettle();
      first.requestFocus();
      await t.pump();
      expect(first.hasFocus, isTrue);

      await t.pumpWidget(chip(second));
      await t.pumpAndSettle();
      second.requestFocus();
      await t.pump();
      expect(second.hasFocus, isTrue);
      expect(first.hasFocus, isFalse);
      await t.pumpWidget(const SizedBox());
    });
  }
}
