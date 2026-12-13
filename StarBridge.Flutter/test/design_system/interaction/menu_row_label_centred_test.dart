// 12-03 feedback 10: dropdown options sat at the top of their 40 px row in the
// approved suites ("上紧下松"). The label is now centred vertically.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('${suite.name}: menu option label is vertically centred', (
      tester,
    ) async {
      await tester.pumpWidget(
        scopedApp(
          NativeViewportMenu(
            builder: (onOpen, onClose) => StarBridgeMenuAnchor(
              semanticLabel: 'Menu',
              onOpen: onOpen,
              onClose: onClose,
              entries: [
                for (final id in ['a', 'b'])
                  StarBridgeMenuEntry(
                    id: 'row-$id',
                    label: 'Option $id',
                    onActivate: (_) {},
                    child: Text('Option $id'),
                  ),
              ],
              builder: (context, controller, focus, toggle) => OutlinedButton(
                key: const Key('trigger'),
                focusNode: focus,
                onPressed: () => toggle(InteractionSource.pointer),
                child: const Text('Menu'),
              ),
            ),
          ),
          suite,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('trigger')));
      await tester.pumpAndSettle();

      for (final id in ['a', 'b']) {
        final row = tester.getRect(find.byKey(ValueKey<Object>('row-$id')));
        final text = tester.getRect(find.text('Option $id'));
        // A Text stretched to the row paints its glyphs at the top, so
        // compare the text box itself: line-high and centred in the row.
        expect(
          text.height,
          lessThan(row.height - 8),
          reason: 'row $row text $text',
        );
        expect(
          (text.center.dy - row.center.dy).abs(),
          lessThanOrEqualTo(1.0),
          reason: 'row $row text $text',
        );
      }
    });
  }
}
