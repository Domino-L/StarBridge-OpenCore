import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show loadFonts, size;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final reduce in [false, true]) {
      testWidgets('$suite reduce=$reduce switch row has one keyed owner', (
        tester,
      ) async {
        size(tester, const Size(900, 620));
        final semantics = tester.ensureSemantics();
        var value = false;
        var enabled = true;
        var changes = 0;
        late StateSetter update;
        const valueKey = Key('settings-wallpaper-auto-pack');
        const focusKey = Key('general-reduce-motion');
        await tester.pumpWidget(
          scopedApp(
            StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SettingsPageLayout(
                  title: 'Settings',
                  children: [
                    SettingsGroup(
                      rows: [
                        SettingsRow(
                          id: 'general-reduce-motion',
                          title: 'Reduce motion',
                          hint: 'Use fewer animations',
                          enabled: enabled,
                          trailing: StarBridgeSwitch(
                            key: valueKey,
                            controlKey: focusKey,
                            value: value,
                            label: 'Reduce motion',
                            onChanged: (next) => setState(() {
                              value = next;
                              changes++;
                            }),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
            suite,
            reduce: reduce,
          ),
        );
        await tester.pumpAndSettle();
        final target = find.byKey(focusKey);
        // The control key stays on the decorative switch (other tiles rely on
        // it); the row around it owns focus.
        final focus = tester
            .widget<SuitePressable>(
              find
                  .ancestor(of: target, matching: find.byType(SuitePressable))
                  .first,
            )
            .focusNode!;
        expect(
          tester.widget<StarBridgeSwitch>(find.byKey(valueKey)).value,
          false,
        );

        // Tab reaches the row rather than its decorative switch.
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(focus.hasFocus, true);
        for (final key in [
          LogicalKeyboardKey.space,
          LogicalKeyboardKey.enter,
        ]) {
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
        }
        expect(changes, 2);
        expect(value, false);
        expect(focus.hasFocus, true);
        await tester.tap(find.text('Reduce motion'));
        await tester.pumpAndSettle();
        expect(changes, 3);
        expect(
          tester.widget<StarBridgeSwitch>(find.byKey(valueKey)).value,
          true,
        );

        final nodes = <SemanticsNode>[];
        void visit(SemanticsNode node) {
          if (node.getSemanticsData().hasAction(ui.SemanticsAction.tap)) {
            nodes.add(node);
          }
          node.visitChildren((child) {
            visit(child);
            return true;
          });
        }

        visit(
          tester
              .binding
              .renderViews
              .single
              .owner!
              .semanticsOwner!
              .rootSemanticsNode!,
        );
        expect(nodes, hasLength(1));
        final data = nodes.single.getSemanticsData();
        expect(data.label, 'Reduce motion');
        expect(data.flagsCollection.isToggled, ui.Tristate.isTrue);
        tester.binding.performSemanticsAction(
          ui.SemanticsActionEvent(
            type: ui.SemanticsAction.tap,
            viewId: tester.view.viewId,
            nodeId: nodes.single.id,
          ),
        );
        await tester.pumpAndSettle();
        expect(changes, 4);
        expect(value, false);

        update(() => enabled = false);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<SuitePressable>(
                find
                    .ancestor(of: target, matching: find.byType(SuitePressable))
                    .first,
              )
              .focusNode,
          same(focus),
        );
        expect(
          tester.widget<StarBridgeSwitch>(find.byKey(valueKey)).onChanged,
          isNull,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        // Dispose in the body: end-of-test checks run before tear-downs.
        semantics.dispose();
      });
    }
  }
}
