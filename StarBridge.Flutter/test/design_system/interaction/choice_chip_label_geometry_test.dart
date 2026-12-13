import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final filter in [false, true]) {
      testWidgets('${suite.name} equal-width pair filter=$filter', (t) async {
        Widget chip(bool selected) => SizedBox(
          width: 240,
          child: filter
              ? StarBridgeChoiceChip.filter(
                  label: '信息浮层 Wide',
                  selected: selected,
                  onSelected: (_) {},
                )
              : StarBridgeChoiceChip(
                  label: '信息浮层 Wide',
                  selected: selected,
                  onSelected: (_) {},
                ),
        );
        await t.pumpWidget(
          scopedApp(
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [chip(false), chip(true)],
              ),
            ),
            suite,
          ),
        );
        await t.pumpAndSettle();
        final labels = find.text('信息浮层 Wide');
        final faces = find.byType(StarBridgeChoiceChip);
        final first = t.getRect(labels.at(0));
        final second = t.getRect(labels.at(1));
        expect(first.left, second.left);
        expect(first.center.dx, second.center.dx);
        expect(t.getSize(faces.at(0)).width, t.getSize(faces.at(1)).width);
        for (var i = 0; i < 2; i++) {
          final label = t.getRect(labels.at(i));
          final face = t.getRect(faces.at(i));
          expect(label.center.dx, closeTo(face.center.dx, 0.5));
          expect(label.left - face.left, face.right - label.right);
        }
      });
    }
    for (final kind in ['choice', 'filter', 'package', 'group']) {
      for (final fixed in [false, true]) {
        // Wrap owns group constraints; its chips use their natural width.
        if (kind == 'group' && fixed) continue;
        for (final trailing in [false, true]) {
          if (trailing && (kind == 'choice' || kind == 'filter')) continue;
          testWidgets('${suite.name} $kind fixed=$fixed trailing=$trailing', (
            t,
          ) async {
            Rect? previousChip;
            Rect? previousLabel;
            for (final selected in [false, true, false]) {
              Widget chip = switch (kind) {
                'choice' => StarBridgeChoiceChip(
                  label: '信息浮层 Wide',
                  selected: selected,
                  onSelected: (_) {},
                ),
                'filter' => StarBridgeChoiceChip.filter(
                  label: '信息浮层 Wide',
                  selected: selected,
                  onSelected: (_) {},
                ),
                'package' => SuiteChoiceChip(
                  label: '信息浮层 Wide',
                  selected: selected,
                  onActivate: (_) {},
                  trailing: trailing
                      ? const SizedBox(width: 28, child: Icon(Icons.close))
                      : null,
                ),
                _ => SuiteChipGroup(
                  chips: [
                    SuiteChipData(
                      id: 'chip',
                      label: '信息浮层 Wide',
                      selected: selected,
                      removable: trailing,
                    ),
                  ],
                  onToggle: (_) {},
                  onRemove: trailing ? (_) {} : null,
                ),
              };
              if (fixed && kind != 'group') {
                chip = SizedBox(width: 240, child: chip);
              }
              await t.pumpWidget(scopedApp(Center(child: chip), suite));
              await t.pumpAndSettle();
              final label = t.getRect(find.text('信息浮层 Wide'));
              final target = kind == 'group'
                  ? find.byType(SuitePressable)
                  : kind == 'package' || suite != InteractionSuite.standard
                  ? find.byType(SuiteChoiceChip)
                  : find.byType(kind == 'choice' ? ChoiceChip : FilterChip);
              final face = t.getRect(target);
              if (previousChip != null) {
                expect(face.width, previousChip.width);
                expect(label.left, previousLabel!.left);
                expect(label.center.dx, previousLabel.center.dx);
              }
              if (!trailing) {
                expect(label.center.dx, closeTo(face.center.dx, 0.5));
                expect(label.left - face.left, face.right - label.right);
              }
              if (selected &&
                  (kind == 'package' ||
                      kind == 'group' ||
                      suite != InteractionSuite.standard)) {
                final check = t.getRect(find.byIcon(Icons.check));
                expect(check.left, greaterThanOrEqualTo(face.left));
                expect(check.right, lessThanOrEqualTo(label.left));
              }
              previousChip = face;
              previousLabel = label;
            }
          });
        }
      }
    }
  }
}
