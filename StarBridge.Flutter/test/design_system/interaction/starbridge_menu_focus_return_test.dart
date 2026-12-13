import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

/// A right-click menu gives keyboard focus back to where it was before it
/// opened (a row's own button), instead of leaving it on the menu's own
/// invisible node; other menus keep focus on their anchor as before.
void main() {
  final log = <String>[];
  setUp(log.clear);

  StarBridgeMenuEntry entry(String id, {VoidCallback? run}) =>
      StarBridgeMenuEntry(
        id: id,
        label: id,
        child: Text(id),
        controlKey: ValueKey('menu-$id'),
        onActivate: (_) {
          log.add(id);
          run?.call();
        },
      );

  /// A row like the hall, hangar and member rows: a right-click menu around
  /// a row that holds its own button; the menu's node skips traversal.
  Widget row({
    FocusNode? elsewhere,
    bool mainWindow = true,
    List<StarBridgeMenuEntry>? entries,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      StarBridgeMenuAnchor(
        contextMenu: true,
        // Main-window right-click menus opt in; overlay popups do not.
        closeOnWindowDeactivate: mainWindow,
        mergeContextSemantics: false,
        semanticLabel: 'row menu',
        entries:
            entries ??
            [
              entry('copy'),
              entry('move', run: () => elsewhere?.requestFocus()),
            ],
        builder: (context, controller, focus, toggle) =>
            StarBridgeContextRegion(
              focusNode: focus,
              toggle: toggle,
              childOwnsFocus: true,
              child: Focus(
                focusNode: focus,
                skipTraversal: true,
                child: SizedBox(
                  key: const Key('row'),
                  width: 400,
                  height: 48,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: const Key('button'),
                      onPressed: () {},
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
      ),
      if (elsewhere != null)
        Focus(
          focusNode: elsewhere,
          child: const SizedBox(key: Key('elsewhere'), width: 10, height: 10),
        ),
    ],
  );

  FocusNode buttonFocus(WidgetTester t) =>
      Focus.of(t.element(find.text('open')));

  Future<void> pump(WidgetTester t, Widget child) async {
    await t.pumpWidget(
      scopedApp(Center(child: child), InteractionSuite.standard),
    );
    await t.pumpAndSettle();
  }

  Future<void> openWithKeyboard(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await t.pumpAndSettle();
  }

  testWidgets('menu key from the row button, then Esc: focus is back on '
      'the button', (t) async {
    await pump(t, row());
    buttonFocus(t).requestFocus();
    await t.pump();
    final button = FocusManager.instance.primaryFocus;
    await openWithKeyboard(t);
    expect(find.byKey(const ValueKey('menu-copy')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-copy')), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(button));
  });

  testWidgets('choosing an entry gives focus back to the button too', (
    t,
  ) async {
    await pump(t, row());
    buttonFocus(t).requestFocus();
    await t.pump();
    final button = FocusManager.instance.primaryFocus;
    await openWithKeyboard(t);
    await t.tap(find.byKey(const ValueKey('menu-copy')));
    await t.pumpAndSettle();
    expect(log, ['copy']);
    expect(FocusManager.instance.primaryFocus, same(button));
  });

  testWidgets('an entry chosen with Enter that opens a dialog leaves focus '
      'in the dialog, not behind it (R1 P1-1)', (t) async {
    final host = GlobalKey();
    await pump(
      t,
      KeyedSubtree(
        key: host,
        child: row(
          entries: [
            entry(
              'dialog',
              run: () => showDialog<void>(
                context: host.currentContext!,
                barrierDismissible: false,
                builder: (_) => const Dialog(
                  child: SizedBox(key: Key('dialog'), width: 100, height: 60),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    buttonFocus(t).requestFocus();
    await t.pump();
    await openWithKeyboard(t);
    expect(find.byKey(const ValueKey('menu-dialog')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(log, ['dialog']);
    final dialog = ModalRoute.of(t.element(find.byKey(const Key('dialog'))));
    final focus = FocusManager.instance.primaryFocus!;
    expect(ModalRoute.of(focus.context!), same(dialog));
  });

  testWidgets('an entry that moves focus elsewhere keeps it there', (t) async {
    final elsewhere = FocusNode(debugLabel: 'elsewhere');
    addTearDown(elsewhere.dispose);
    await pump(t, row(elsewhere: elsewhere));
    buttonFocus(t).requestFocus();
    await t.pump();
    await openWithKeyboard(t);
    await t.tap(find.byKey(const ValueKey('menu-move')));
    await t.pumpAndSettle();
    expect(log, ['move']);
    expect(elsewhere.hasPrimaryFocus, isTrue);
  });

  testWidgets('a mouse right-click with nothing focused before: nothing to '
      'give back, the menu closes as before', (t) async {
    await pump(t, row());
    final gesture = await t.startGesture(
      t.getTopLeft(find.byKey(const Key('row'))) + const Offset(20, 24),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-copy')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-copy')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('an overlay-style right-click menu (no window-deactivate '
      'close) is unchanged: focus stays on its own node', (t) async {
    await pump(t, row(mainWindow: false));
    buttonFocus(t).requestFocus();
    await t.pump();
    final button = FocusManager.instance.primaryFocus;
    await openWithKeyboard(t);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(same(button)));
  });

  testWidgets('an ordinary menu (not a right-click menu) keeps focus on its '
      'own anchor after Esc, unchanged', (t) async {
    await pump(
      t,
      StarBridgeMenuAnchor(
        semanticLabel: 'more',
        entries: [entry('copy')],
        builder: (context, controller, focus, toggle) => TextButton(
          key: const Key('more'),
          focusNode: focus,
          onPressed: () => toggle(InteractionSource.keyboard),
          child: const Text('more'),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('more')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('menu-copy')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    final more = Focus.of(t.element(find.text('more')));
    expect(FocusManager.instance.primaryFocus, same(more));
  });
}
