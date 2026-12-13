import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_danger_confirm.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

/// The shared confirmation for dangerous actions (0.7.4 context menu step 0).
void main() {
  testWidgets('showStarBridgeDialog keeps its focus fallback unless a caller '
      'turns it off', (t) async {
    final routes = <StarBridgeDialogRoute<void>>[];
    await _pump(
      t,
      scopedApp(
        Builder(
          builder: (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () => showStarBridgeDialog<void>(
                  context,
                  builder: (_) => const AlertDialog(content: Text('plain')),
                  onRouteCreated: routes.add,
                ),
                child: const Text('default'),
              ),
              TextButton(
                onPressed: () => showStarBridgeDialog<void>(
                  context,
                  autofocusFallback: false,
                  builder: (_) => const AlertDialog(content: Text('own')),
                  onRouteCreated: routes.add,
                ),
                child: const Text('own focus'),
              ),
            ],
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.tap(find.text('default'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.tap(find.text('own focus'));
    await t.pumpAndSettle();
    expect(routes.map((r) => r.autofocusFallback), [true, false]);
  });

  for (final suite in [InteractionSuite.standard, InteractionSuite.scan]) {
    group(suite.name, () {
      testWidgets('shows a red frame, the target and the consequence; focus '
          'starts on Cancel so Enter does not confirm', (t) async {
        final results = <bool>[];
        await _pump(t, _launcher(suite, results));
        await t.tap(find.text('open'));
        await t.pumpAndSettle();

        expect(find.text('移除好友？'), findsOneWidget);
        expect(find.text('移除后对方会从你的好友列表消失。'), findsOneWidget);
        expect(find.text('Raven_07'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('starbridge-danger-confirm-bar')),
          findsOneWidget,
        );
        final palette = InteractionScope.of(t.element(find.text('移除好友？')))
            .palette;
        final bar = t.widget<ColoredBox>(
          find.descendant(
            of: find.byKey(const ValueKey('starbridge-danger-confirm-bar')),
            matching: find.byType(ColoredBox),
          ),
        );
        expect(bar.color, palette.danger);

        final cancel = find.byKey(
          const ValueKey('starbridge-danger-confirm-cancel'),
        );
        expect(
          Focus.of(
            t.element(find.descendant(of: cancel, matching: find.byType(Text))),
          ).hasFocus,
          isTrue,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(results, [false]);
      });

      testWidgets('Esc and the barrier cancel; the red button confirms', (
        t,
      ) async {
        final results = <bool>[];
        await _pump(t, _launcher(suite, results));

        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();

        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();

        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        await t.tap(
          find.byKey(const ValueKey('starbridge-danger-confirm-action')),
        );
        await t.pumpAndSettle();
        expect(results, [false, false, true]);
      });

      testWidgets('an acknowledgement must be ticked before the red button '
          'works', (t) async {
        final results = <bool>[];
        await _pump(
          t,
          _launcher(suite, results, acknowledgement: '我已了解，移交后不能撤回'),
        );
        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        final action = find.byKey(
          const ValueKey('starbridge-danger-confirm-action'),
        );
        if (suite == InteractionSuite.standard) {
          final button = t.widget<FilledButton>(action);
          final tokens = t.element(action).tokens;
          expect(button.onPressed, isNull);
          expect(
            button.style!.backgroundColor!.resolve({WidgetState.disabled}),
            tokens.surfaces.raised.fill,
          );
          expect(
            button.style!.foregroundColor!.resolve({WidgetState.disabled}),
            tokens.colors.textDisabled,
          );
        }
        await t.tap(action, warnIfMissed: false);
        await t.pumpAndSettle();
        expect(results, isEmpty);
        expect(find.text('移除好友？'), findsOneWidget);

        await t.tap(find.text('我已了解，移交后不能撤回'));
        await t.pumpAndSettle();
        await t.tap(action);
        await t.pumpAndSettle();
        expect(results, [true]);
      });
    });
  }
}

Widget _launcher(
  InteractionSuite suite,
  List<bool> results, {
  String? acknowledgement,
}) => scopedApp(
  Builder(
    builder: (context) => TextButton(
      onPressed: () async => results.add(
        await showStarBridgeDangerConfirm(
          context,
          title: '移除好友？',
          message: '移除后对方会从你的好友列表消失。',
          actionLabel: '移除好友',
          target: const Text('Raven_07'),
          acknowledgement: acknowledgement,
        ),
      ),
      child: const Text('open'),
    ),
  ),
  suite,
);

// App strings load asynchronously; let the first frames settle.
Future<void> _pump(WidgetTester t, Widget app) async {
  await t.pumpWidget(app);
  await t.pumpAndSettle();
}
