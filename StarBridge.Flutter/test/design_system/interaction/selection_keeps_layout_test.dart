// 12-03 D584 (user): "buttons should not move when selected". Selecting a
// chip or a segment changes colour only: its own size and position stay, and
// its neighbours are not pushed aside.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets('${suite.name}: selecting a chip moves nothing', (t) async {
      var selected = false;
      late StateSetter set;
      await t.pumpWidget(
        scopedApp(
          StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StarBridgeChoiceChip(
                    controlKey: const Key('chip'),
                    label: '目录顺序',
                    selected: selected,
                    onSelected: (_) {},
                  ),
                  const SizedBox(width: 8),
                  StarBridgeChoiceChip.filter(
                    controlKey: const Key('filter'),
                    label: '最近获得',
                    selected: selected,
                    onSelected: (_) {},
                  ),
                  const SizedBox(width: 8),
                  const SizedBox(key: Key('neighbour'), width: 20, height: 20),
                ],
              );
            },
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      Rect at(String key) => t.getRect(find.byKey(Key(key)));
      final before = [at('chip'), at('filter'), at('neighbour')];
      set(() => selected = true);
      await t.pumpAndSettle();
      expect([at('chip'), at('filter'), at('neighbour')], before);
    });

    testWidgets('${suite.name}: selecting a segment moves nothing', (t) async {
      var value = 'catalog';
      late StateSetter set;
      await t.pumpWidget(
        scopedApp(
          StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StarBridgeSegmentedControl<String>(
                    controlKey: const Key('segments'),
                    value: value,
                    onChanged: (_) {},
                    segments: const [
                      StarBridgeSegment(value: 'catalog', label: '目录顺序'),
                      StarBridgeSegment(value: 'recent', label: '最近获得'),
                    ],
                  ),
                  const SizedBox(key: Key('neighbour'), width: 20, height: 20),
                ],
              );
            },
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      Rect at(Finder f) => t.getRect(f);
      final labels = [find.text('目录顺序').first, find.text('最近获得').first];
      final before = [
        at(find.byKey(const Key('segments'))),
        at(find.byKey(const Key('neighbour'))),
      ];
      final labelLefts = [for (final l in labels) at(l).left];
      set(() => value = 'recent');
      await t.pumpAndSettle();
      expect([
        at(find.byKey(const Key('segments'))),
        at(find.byKey(const Key('neighbour'))),
      ], before);
      expect([for (final l in labels) at(l).left], labelLefts);
    });
  }
}
