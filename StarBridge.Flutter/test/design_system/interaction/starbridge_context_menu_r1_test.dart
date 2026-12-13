import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

/// Context menu step 0, review R1 fixes: moving without close/open, the
/// native viewport lease, nested regions, one Tab stop for focusable rows,
/// no lifecycle listener per menu, and scaled anchors.
void main() {
  testWidgets('a second right-click moves the menu without closing and '
      'reopening it; the native viewport lease stays held (P2-1, P2-4)', (
    t,
  ) async {
    final log = <String>[];
    final leases = <int>[];
    void lease() => leases.add(nativeViewportMenus.value);
    nativeViewportMenus.addListener(lease);
    addTearDown(() => nativeViewportMenus.removeListener(lease));
    await _pump(
      t,
      _menu(onOpen: () => log.add('open'), onClose: () => log.add('close')),
    );
    final region = t.getRect(find.byKey(const Key('region')));

    await _rightClick(t, region.topLeft + const Offset(40, 20));
    expect(log, ['open']);
    expect(nativeViewportMenus.value, 1);
    await _rightClick(t, region.topLeft + const Offset(400, 20));
    expect(
      t.getRect(find.byKey(const ValueKey<Object>('a'))).left,
      closeTo(region.left + 400, 10),
    );
    expect(log, ['open'], reason: 'moving is not a close and a new open');
    expect(leases, [1], reason: 'the lease never drops while moving');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(log, ['open', 'close']);
    expect(nativeViewportMenus.value, 0);
  });

  testWidgets('nested regions open only the innermost menu (P2-3)', (t) async {
    await _pump(
      t,
      StarBridgeContextMenu(
        semanticLabel: '外层',
        entries: [_entry('outer')],
        child: SizedBox(
          key: const Key('card'),
          width: 400,
          height: 120,
          child: Align(
            alignment: Alignment.topLeft,
            child: StarBridgeContextMenu(
              semanticLabel: '内层',
              entries: [_entry('inner')],
              child: const SizedBox(key: Key('avatar'), width: 60, height: 60),
            ),
          ),
        ),
      ),
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('avatar'))));
    expect(find.byKey(const ValueKey<Object>('inner')), findsOneWidget);
    expect(find.byKey(const ValueKey<Object>('outer')), findsNothing);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    final card = t.getRect(find.byKey(const Key('card')));
    await _rightClick(t, card.bottomRight - const Offset(20, 20));
    expect(find.byKey(const ValueKey<Object>('outer')), findsOneWidget);
    expect(find.byKey(const ValueKey<Object>('inner')), findsNothing);
  });

  testWidgets('a row that takes focus itself is one Tab stop and gets focus '
      'back after Esc (P2-6, TODO 99)', (t) async {
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            key: const Key('before'),
            onPressed: () {},
            child: const Text('before'),
          ),
          StarBridgeMenuAnchor(
            contextMenu: true,
            semanticLabel: '更多操作',
            entries: [_entry('a')],
            builder: (context, controller, focus, toggle) =>
                StarBridgeContextRegion(
                  focusNode: focus,
                  toggle: toggle,
                  childOwnsFocus: true,
                  child: TextButton(
                    key: const Key('row'),
                    focusNode: focus,
                    onPressed: () {},
                    child: const Text('row'),
                  ),
                ),
          ),
          TextButton(
            key: const Key('after'),
            onPressed: () {},
            child: const Text('after'),
          ),
        ],
      ),
    );
    bool focused(String key) => Focus.of(t.element(find.text(key))).hasFocus;
    Focus.of(t.element(find.text('before'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(focused('row'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(focused('after'), isTrue, reason: 'no invisible stop around row');

    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    expect(focused('row'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<Object>('a')), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(focused('row'), isTrue);
  });

  testWidgets('menus add no lifecycle listener that asserts on a direct '
      'paused to resumed jump (P2-5)', (t) async {
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _menu(),
          StarBridgeMenuAnchor(
            semanticLabel: '普通菜单',
            entries: [_entry('plain')],
            builder: (context, controller, focus, toggle) =>
                const SizedBox(width: 40, height: 40),
          ),
        ],
      ),
    );
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('a scaled anchor still opens the menu at the pointer (P2-2)', (
    t,
  ) async {
    await _pump(
      t,
      Align(
        alignment: Alignment.topLeft,
        child: Transform.scale(
          scale: 1.25,
          alignment: Alignment.topLeft,
          child: _menu(),
        ),
      ),
    );
    final region = t.getRect(find.byKey(const Key('region')));
    final at = region.topLeft + const Offset(300, 20);
    await _rightClick(t, at);
    final row = t.getRect(find.byKey(const ValueKey<Object>('a')));
    // Rows are scaled too; their left edge sits just right of the pointer.
    expect(row.left, closeTo(at.dx, 14));
  });
}

StarBridgeMenuEntry _entry(String id) =>
    StarBridgeMenuEntry(id: id, label: id, child: Text(id), onActivate: (_) {});

Widget _menu({VoidCallback? onOpen, VoidCallback? onClose}) =>
    StarBridgeContextMenu(
      semanticLabel: '更多操作',
      entries: [_entry('a')],
      onOpen: onOpen,
      onClose: onClose,
      child: const SizedBox(key: Key('region'), width: 600, height: 60),
    );

Future<void> _pump(WidgetTester t, Widget child) async {
  await t.pumpWidget(scopedApp(child, InteractionSuite.standard));
  await t.pumpAndSettle();
}

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}
