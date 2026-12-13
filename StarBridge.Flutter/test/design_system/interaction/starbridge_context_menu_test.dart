import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_native_popup.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

/// Right-click menus (0.7.4 context menu step 0): pointer placement, moving,
/// keyboard, groups, danger and disabled rows, window deactivation, and the
/// overlay popup keeping every field.
void main() {
  for (final suite in [InteractionSuite.standard, InteractionSuite.scan]) {
    group(suite.name, () {
      testWidgets('right-click opens at the pointer, flips at the edge and '
          'moves on a second right-click', (t) async {
        final log = <String>[];
        await _pump(t, _harness(suite, log: log));
        final region = t.getRect(find.byKey(const Key('region')));

        final first = region.topLeft + const Offset(40, 20);
        await _rightClick(t, first);
        final open = t.getRect(find.byKey(const ValueKey<Object>('profile')));
        expect(open.left, closeTo(first.dx, 10));
        expect(open.top, closeTo(first.dy, 12));
        expect(log, isEmpty, reason: 'a right-click runs no action');

        final second = region.topLeft + const Offset(400, 40);
        await _rightClick(t, second);
        expect(find.byKey(const ValueKey<Object>('profile')), findsOneWidget);
        final moved = t.getRect(find.byKey(const ValueKey<Object>('profile')));
        expect(moved.left, closeTo(second.dx, 10));

        // Close, then open next to the right window edge: the menu opens to
        // the left of the pointer instead of sliding under it.
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<Object>('profile')), findsNothing);
        final edge = Offset(region.right - 4, region.top + 20);
        await _rightClick(t, edge);
        final flipped = t.getRect(
          find.byKey(const ValueKey<Object>('profile')),
        );
        expect(flipped.right, lessThanOrEqualTo(edge.dx + 1));
      });

      testWidgets('selectable text inside the region cannot swallow the '
          'right-click', (t) async {
        await _pump(t, _harness(suite, selectable: true));
        await _rightClick(t, t.getCenter(find.text('Raven_07')));
        expect(find.byKey(const ValueKey<Object>('profile')), findsOneWidget);
      });

      testWidgets('Shift+F10 and the context-menu key open on the first row; '
          'Esc returns focus to the row', (t) async {
        await _pump(t, _harness(suite));
        final node = Focus.of(t.element(find.text('Raven_07')));
        node.requestFocus();
        await t.pump();

        await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.f10);
        await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await t.pumpAndSettle();
        expect(_focused(t, 'profile'), isTrue);

        // Arrow keys skip the disabled row and wrap.
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
        expect(_focused(t, 'remove'), isTrue);

        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<Object>('profile')), findsNothing);
        expect(node.hasFocus, isTrue);

        await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey<Object>('profile')), findsOneWidget);
      });

      testWidgets('groups draw dividers; danger rows are red; a disabled row '
          'shows and reads its reason', (t) async {
        await _pump(t, _harness(suite));
        await _rightClick(t, t.getCenter(find.byKey(const Key('region'))));

        // profile, copy | block | remove(danger), archive(disabled danger)
        expect(_dividers(), findsNWidgets(2));
        final palette = InteractionScope.of(
          t.element(find.byKey(const ValueKey<Object>('profile'))),
        ).palette;
        expect(_color(t, '删除好友…'), palette.danger);
        expect(_color(t, '查看资料'), isNot(palette.danger));
        expect(_color(t, '归档…'), isNot(palette.danger));
        expect(find.text('有进行中的交易'), findsOneWidget);
        expect(find.text('Ctrl+C'), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('归档….*有进行中的交易')), findsOneWidget);
      });

      testWidgets('menus without groups or tones render as before', (t) async {
        await _pump(
          t,
          scopedApp(
            StarBridgeContextMenu(
              semanticLabel: '更多操作',
              entries: [_entry('a', 'A'), _entry('b', 'B')],
              child: const SizedBox(
                key: Key('region'),
                width: 200,
                height: 40,
                child: Text('row'),
              ),
            ),
            suite,
          ),
        );
        await _rightClick(t, t.getCenter(find.byKey(const Key('region'))));
        expect(find.byKey(const ValueKey<Object>('a')), findsOneWidget);
        expect(_dividers(), findsNothing);
      });
    });
  }

  testWidgets('a main-window context menu closes when the window is '
      'deactivated; a plain anchor keeps the old behaviour', (t) async {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _pump(t, _harness(InteractionSuite.standard));
    await _rightClick(t, t.getCenter(find.byKey(const Key('region'))));
    expect(find.byKey(const ValueKey<Object>('profile')), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<Object>('profile')), findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();

    await _pump(
      t,
      scopedApp(
        StarBridgeMenuAnchor(
          contextMenu: true,
          semanticLabel: '更多操作',
          entries: [_entry('a', 'A')],
          builder: (context, controller, focus, toggle) =>
              StarBridgeContextRegion(
                focusNode: focus,
                toggle: toggle,
                child: const SizedBox(
                  key: Key('plain'),
                  width: 200,
                  height: 40,
                ),
              ),
        ),
        InteractionSuite.standard,
      ),
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('plain'))));
    expect(find.byKey(const ValueKey<Object>('a')), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<Object>('a')), findsOneWidget);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('the overlay popup passes tone, group and hints through', (
    t,
  ) async {
    await _pump(
      t,
      scopedApp(
        MenuNativePopup(
          contextMenu: true,
          label: '更多操作',
          entries: [
            _entry('copy', '复制', group: 'a', shortcut: 'Ctrl+C'),
            _entry(
              'remove',
              '删除好友…',
              group: 'z',
              tone: StarBridgeMenuTone.danger,
            ),
            const StarBridgeMenuEntry(
              id: 'later',
              label: '标为已读',
              child: Text('标为已读'),
              group: 'z',
              disabledReason: '需新接口',
            ),
          ],
          builder: (context, controller, focus, toggle) =>
              StarBridgeContextRegion(
                focusNode: focus,
                toggle: toggle,
                child: const SizedBox(width: 200, height: 40),
              ),
        ),
        InteractionSuite.standard,
      ),
    );
    final anchor = t.widget<StarBridgeMenuAnchor>(
      find.byType(StarBridgeMenuAnchor),
    );
    // Inside the game overlay engine the menu keeps its native-viewport
    // handling; only the friends small window opts in to closing on blur.
    expect(anchor.closeOnWindowDeactivate, isFalse);
    final entries = {for (final e in anchor.entries) e.id: e};
    expect(entries['copy']!.group, 'a');
    expect(entries['copy']!.shortcut, 'Ctrl+C');
    expect(entries['copy']!.onActivate, isNotNull);
    expect(entries['remove']!.tone, StarBridgeMenuTone.danger);
    expect(entries['later']!.disabledReason, '需新接口');
    expect(entries['later']!.onActivate, isNull);
  });
}

StarBridgeMenuEntry _entry(
  String id,
  String label, {
  Object? group,
  String? shortcut,
  StarBridgeMenuTone tone = StarBridgeMenuTone.normal,
  List<String>? log,
}) => StarBridgeMenuEntry(
  id: id,
  label: label,
  child: Text(label),
  group: group,
  shortcut: shortcut,
  tone: tone,
  onActivate: (_) => log?.add(id),
);

Widget _harness(
  InteractionSuite suite, {
  List<String>? log,
  bool selectable = false,
}) => scopedApp(
  SizedBox(
    width: 780,
    height: 560,
    child: Align(
      alignment: Alignment.topLeft,
      child: StarBridgeContextMenu(
        semanticLabel: '更多操作',
        entries: [
          _entry('profile', '查看资料', group: 'open', log: log),
          _entry('copy', '复制呼号', group: 'open', shortcut: 'Ctrl+C', log: log),
          _entry('block', '屏蔽用户…', group: 'manage', log: log),
          _entry(
            'remove',
            '删除好友…',
            group: 'danger',
            tone: StarBridgeMenuTone.danger,
            log: log,
          ),
          const StarBridgeMenuEntry(
            id: 'archive',
            label: '归档…',
            child: Text('归档…'),
            group: 'danger',
            tone: StarBridgeMenuTone.danger,
            disabledReason: '有进行中的交易',
          ),
        ],
        child: SizedBox(
          key: const Key('region'),
          width: 780,
          height: 60,
          child: selectable
              ? const SelectableText('Raven_07')
              : const Text('Raven_07'),
        ),
      ),
    ),
  ),
  suite,
);

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

Finder _dividers() => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('starbridge-menu-divider'),
);

// Menu rows own focus nodes labelled by their entry id.
bool _focused(WidgetTester t, String id) =>
    FocusManager.instance.primaryFocus?.debugLabel == 'StarBridge-menu-$id';

Color? _color(WidgetTester t, String text) =>
    t.renderObject<RenderParagraph>(find.text(text).last).text.style?.color;

// App strings load asynchronously; let the first frames settle.
Future<void> _pump(WidgetTester t, Widget app) async {
  await t.pumpWidget(app);
  await t.pumpAndSettle();
}
