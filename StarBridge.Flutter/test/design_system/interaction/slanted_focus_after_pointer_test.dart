// 12-03 feedback 3: the title bar account button (a slanted quiet button)
// kept its focus frame after its menu handed focus back from a click. In the
// non-standard suites the slanted frame and plate read raw focus; they now
// follow the keyboard rule like every other button.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/surfaces/slanted_border.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

const _ring = BorderSide(color: Color(0xFF00FF00), width: 2);
const _plate = Color(0xFF0000FF);

void main() {
  for (final suite in InteractionSuite.values.where(
    (s) => s != InteractionSuite.standard,
  )) {
    testWidgets(
      '${suite.name}: slanted button frames focus only for the keyboard',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final node = FocusNode();
        addTearDown(node.dispose);
        await tester.pumpWidget(
          scopedApp(
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StarBridgeActionButton(
                    controlKey: const Key('account'),
                    kind: StarBridgeActionKind.quiet,
                    focusNode: node,
                    onActivate: (_) {},
                    nativeStyle: ButtonStyle(
                      shape: const WidgetStatePropertyAll(SlantedBorder()),
                      side: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.focused)
                            ? _ring
                            : BorderSide.none,
                      ),
                      backgroundColor: WidgetStateProperty.resolveWith(
                        (s) => s.contains(WidgetState.focused) ? _plate : null,
                      ),
                    ),
                    child: const Text('account'),
                  ),
                  const SizedBox(key: Key('away'), width: 40, height: 40),
                ],
              ),
            ),
            suite,
          ),
        );
        await tester.pumpAndSettle();

        bool framed() => tester
            .widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .any((box) {
              final d = box.decoration;
              if (d is! ShapeDecoration) return false;
              final shape = d.shape;
              return d.color == _plate ||
                  shape is SlantedBorder && shape.side == _ring;
            });

        // A click elsewhere, then a closing menu hands focus back.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        final away = tester.getCenter(find.byKey(const Key('away')));
        await mouse.addPointer(location: away);
        addTearDown(mouse.removePointer);
        await mouse.down(away);
        await mouse.up();
        await tester.pumpAndSettle();
        node.requestFocus();
        await tester.pumpAndSettle();
        expect(node.hasFocus, isTrue);
        expect(framed(), isFalse);

        // Alt alone keeps it off.
        await tester.sendKeyEvent(LogicalKeyboardKey.alt);
        await tester.pumpAndSettle();
        expect(framed(), isFalse);

        // Keyboard navigation frames it.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        node.requestFocus();
        await tester.pumpAndSettle();
        expect(framed(), isTrue);
      },
    );
  }
}
