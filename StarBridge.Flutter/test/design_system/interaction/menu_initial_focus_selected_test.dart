import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_field.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  const identity = 'keyboard-select';
  for (final suite in InteractionSuite.values) {
    for (final thirdEnabled in [true, false]) {
      testWidgets(
        '${suite.name}: keyboard opens on ${thirdEnabled ? 'the selected option' : 'the first enabled option'}',
        (tester) async {
          var value = 3;
          final selections = <int>[];
          await tester.pumpWidget(
            scopedApp(
              StatefulBuilder(
                builder: (context, setState) => SizedBox(
                  width: 240,
                  child: StarBridgeSelectField<int>(
                    identity: identity,
                    decoration: const InputDecoration(labelText: 'Choice'),
                    value: value,
                    options: [
                      const StarBridgeSelectOption(value: 1, label: 'First'),
                      const StarBridgeSelectOption(value: 2, label: 'Second'),
                      StarBridgeSelectOption(
                        value: 3,
                        label: 'Third',
                        enabled: thirdEnabled,
                      ),
                    ],
                    onSelected: (option, _) {
                      selections.add(option);
                      setState(() => value = option);
                    },
                  ),
                ),
              ),
              suite,
            ),
          );
          await tester.pumpAndSettle();

          final menu = tester.widget<RawMenuAnchor>(find.byType(RawMenuAnchor));
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(menu.childFocusNode!.hasPrimaryFocus, isTrue);

          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pumpAndSettle();
          expect(menu.controller.isOpen, isTrue);
          expect(selections, isEmpty);

          final expected = thirdEnabled ? 3 : 1;
          final option = find.byKey(ValueKey<Object>((identity, expected)));
          final row = tester.widget(option);
          final focus = suite == InteractionSuite.standard
              ? (row as MenuItemButton).focusNode
              : (row as SuitePressable).focusNode;
          expect(focus!.hasPrimaryFocus, isTrue);

          if (thirdEnabled) {
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expect(selections, [3]);
            expect(value, 3);
            expect(menu.controller.isOpen, isFalse);
            expect(option, findsNothing);
          }
        },
      );
    }
  }
}
