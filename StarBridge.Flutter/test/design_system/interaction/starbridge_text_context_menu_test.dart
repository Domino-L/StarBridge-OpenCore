import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_text_context_menu.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

/// Context menu step 6 (D115): text fields and selectable text show the
/// shared menu; it keeps the field's focus and selection, and uses Flutter's
/// own actions and availability.
void main() {
  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          if (call.method == 'Clipboard.hasStrings') {
            return {'value': clipboard.isNotEmpty};
          }
          if (call.method == 'Clipboard.getData') {
            return clipboard.isEmpty ? null : {'text': clipboard.last};
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  Finder row(String type) => find.byKey(ValueKey('starbridge-text-menu-$type'));
  bool enabled(WidgetTester t, String type) =>
      t.widget<MenuItemButton>(row(type)).onPressed != null;

  testWidgets('a field: cut, copy, paste, select all with shortcuts; the '
      'field keeps focus and selection; copy uses the selection', (t) async {
    final controller = TextEditingController(text: 'Raven_07 北辰');
    addTearDown(controller.dispose);
    await _pump(
      t,
      TextField(
        key: const Key('field'),
        controller: controller,
        contextMenuBuilder: starBridgeTextContextMenu,
      ),
    );
    await t.tap(find.byKey(const Key('field')));
    await t.pumpAndSettle();
    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 8);
    await t.pump();
    await _rightClick(t, t.getCenter(find.byKey(const Key('field'))));

    expect(find.byKey(const Key('starbridge-text-menu')), findsOneWidget);
    for (final type in ['cut', 'copy', 'paste', 'selectAll']) {
      expect(row(type), findsOneWidget, reason: type);
    }
    expect(find.text('Ctrl+C'), findsOneWidget);
    double top(String type) => t.getRect(row(type)).top;
    expect(top('cut'), lessThan(top('copy')));
    expect(top('paste'), lessThan(top('selectAll')));
    final focus = t.widget<EditableText>(find.byType(EditableText)).focusNode;
    expect(focus.hasFocus, isTrue, reason: 'the menu never takes focus');

    await t.tap(row('copy'));
    await t.pumpAndSettle();
    expect(clipboard, ['Raven_07']);
    expect(find.byKey(const Key('starbridge-text-menu')), findsNothing);
  });

  testWidgets('after an in-app copy the first right-click elsewhere offers '
      'paste lit (R1 P2-2)', (t) async {
    final a = TextEditingController(text: 'Raven_07');
    final b = TextEditingController();
    addTearDown(a.dispose);
    addTearDown(b.dispose);
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('a'),
            controller: a,
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
          TextField(
            key: const Key('b'),
            controller: b,
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        ],
      ),
    );
    await t.tap(find.byKey(const Key('a')));
    await t.pumpAndSettle();
    a.selection = const TextSelection(baseOffset: 0, extentOffset: 8);
    await t.pump();
    await _rightClick(t, t.getCenter(find.byKey(const Key('a'))));
    await t.tap(row('copy'));
    await t.pumpAndSettle();
    expect(clipboard, ['Raven_07']);

    await t.tap(find.byKey(const Key('b')));
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.byKey(const Key('b'))));
    expect(enabled(t, 'paste'), isTrue);
    await t.tap(row('paste'));
    await t.pumpAndSettle();
    expect(b.text, 'Raven_07');
  });

  testWidgets('nothing selected: cut and copy are greyed', (t) async {
    final controller = TextEditingController(text: 'Raven');
    addTearDown(controller.dispose);
    await _pump(
      t,
      TextField(
        key: const Key('field'),
        controller: controller,
        contextMenuBuilder: starBridgeTextContextMenu,
      ),
    );
    await t.tap(find.byKey(const Key('field')));
    await t.pumpAndSettle();
    controller.selection = const TextSelection.collapsed(offset: 5);
    await t.pump();
    await _rightClick(
      t,
      t.getTopRight(find.byKey(const Key('field'))) + const Offset(-4, 8),
    );
    expect(row('cut'), findsOneWidget);
    expect(enabled(t, 'cut'), isFalse);
    expect(enabled(t, 'copy'), isFalse);
    expect(enabled(t, 'selectAll'), isTrue);
  });

  testWidgets('a password field never offers cut or copy', (t) async {
    final controller = TextEditingController(text: 'secret');
    addTearDown(controller.dispose);
    await _pump(
      t,
      TextField(
        key: const Key('field'),
        controller: controller,
        obscureText: true,
        contextMenuBuilder: starBridgeTextContextMenu,
      ),
    );
    await t.tap(find.byKey(const Key('field')));
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.byKey(const Key('field'))));
    expect(find.byKey(const Key('starbridge-text-menu')), findsOneWidget);
    expect(row('cut'), findsNothing);
    expect(row('copy'), findsNothing);
    expect(row('paste'), findsOneWidget);
    expect(row('selectAll'), findsOneWidget);
  });

  testWidgets('selectable text: copy and select all only', (t) async {
    await _pump(
      t,
      const SelectableText(
        'Raven_07',
        key: Key('text'),
        contextMenuBuilder: starBridgeTextContextMenu,
      ),
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('text'))));
    expect(find.byKey(const Key('starbridge-text-menu')), findsOneWidget);
    expect(row('cut'), findsNothing);
    expect(row('paste'), findsNothing);
    expect(row('copy'), findsOneWidget);
    expect(row('selectAll'), findsOneWidget);
  });

  testWidgets('below a disabled scope (the menu overlay) Flutter\'s own menu '
      'shows', (t) async {
    await _pump(
      t,
      const StarBridgeTextMenuScope(
        enabled: false,
        child: SelectableText(
          'Raven_07',
          key: Key('text'),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
      ),
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('text'))));
    expect(find.byKey(const Key('starbridge-text-menu')), findsNothing);
    expect(find.byType(AdaptiveTextSelectionToolbar), findsOneWidget);
  });
}

Future<void> _pump(WidgetTester t, Widget child) async {
  await t.pumpWidget(
    scopedApp(
      Center(child: SizedBox(width: 320, child: child)),
      InteractionSuite.standard,
    ),
  );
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
