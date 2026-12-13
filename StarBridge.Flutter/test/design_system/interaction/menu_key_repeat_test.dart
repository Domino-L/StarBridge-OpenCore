import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_row.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

const _activationKeys = [
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
];

Widget _app(Widget child, InteractionSuite suite) => MaterialApp(
  theme: ThemeData(
    extensions: [StarBridgeInteractionTheme(suite: suite, reduceMotion: true)],
  ),
  // Publish the suite above both the Navigator's menu overlay and controls
  // outside StarBridgeMenuAnchor's own interaction region.
  builder: (context, child) => StarBridgeInteractionConfiguration(
    suite: suite,
    reduceMotion: true,
    child: child!,
  ),
  home: Scaffold(
    body: Center(child: SizedBox(width: 400, child: child)),
  ),
);

FocusNode _entryFocus(WidgetTester tester, Finder entry) {
  final widget = tester.widget(entry);
  return widget is MenuItemButton
      ? widget.focusNode!
      : (widget as SuitePressable).focusNode!;
}

Future<void> _repeatWithoutActivation(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  required MenuController controller,
  required FocusNode entryFocus,
  required List<Object> commands,
}) async {
  expect(controller.isOpen, isTrue);
  expect(entryFocus.hasPrimaryFocus, isTrue);
  expect(commands, isEmpty);
  for (var i = 0; i < 4; i++) {
    // handled is essential: ignoring a repeat lets app-wide ActivateIntent run.
    expect(await tester.sendKeyRepeatEvent(key), isTrue);
    await tester.pump();
    expect(commands, isEmpty);
    expect(controller.isOpen, isTrue);
    expect(entryFocus.hasPrimaryFocus, isTrue);
  }
  await tester.sendKeyUpEvent(key);
  await tester.pump();
  expect(commands, isEmpty);
  expect(controller.isOpen, isTrue);
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.pumpAndSettle();
  expect(commands, hasLength(1));
  expect(controller.isOpen, isFalse);
}

void main() {
  for (final inWindow in [true, false]) {
    for (final key in _activationKeys) {
      testWidgets(
        'friend request window=$inWindow: held ${key.keyLabel} only opens menu',
        (tester) async {
          final commands = <(String, String, String)>[];
          await tester.pumpWidget(
            _app(
              MenuFriendRow(
                inWindow: inWindow,
                request: true,
                row: const (
                  key: 'f1',
                  name: 'Pilot',
                  presence: 'online',
                  avatar: null,
                ),
                view: const MenuFriendsView(
                  'ready',
                  scope: 'fixture',
                  interactive: true,
                  actions: {
                    'f1': ['accept', 'reject'],
                  },
                  relations: {'f1': 'incoming'},
                ),
                onAction: (action, id, value) =>
                    commands.add((action, id, value)),
              ),
              InteractionSuite.standard,
            ),
          );
          await tester.pumpAndSettle();
          final name = find.byKey(const ValueKey('friend-open-f1'));
          final nameFocus = tester.widget<BridgeMenuAction>(name).focusNode!;
          final anchor = tester.widget<RawMenuAnchor>(
            find.ancestor(of: name, matching: find.byType(RawMenuAnchor)).first,
          );
          nameFocus.requestFocus();
          await tester.pump();
          expect(nameFocus.hasPrimaryFocus, isTrue);
          await tester.sendKeyDownEvent(key);
          await tester.pumpAndSettle();
          final accept = find.byKey(const ValueKey('friend-accept-f1'));
          expect(accept, findsOneWidget);
          expect(tester.widget(accept), isA<MenuItemButton>());
          await _repeatWithoutActivation(
            tester,
            key,
            controller: anchor.controller,
            entryFocus: _entryFocus(tester, accept),
            commands: commands,
          );
          expect(commands, [('run', 'f1', 'accept')]);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final suite in InteractionSuite.values) {
    for (final key in _activationKeys) {
      testWidgets(
        '${suite.name}: held ${key.keyLabel} cannot choose first menu item',
        (tester) async {
          final commands = <InteractionSource>[];
          await tester.pumpWidget(
            _app(
              StarBridgeMenuAnchor(
                semanticLabel: 'Actions',
                entries: [
                  StarBridgeMenuEntry(
                    id: 'first',
                    label: 'First',
                    onActivate: commands.add,
                    child: const Text('First'),
                  ),
                ],
                builder: (context, controller, focus, toggle) => SuitePressable(
                  kind: PressableKind.secondary,
                  focusNode: focus,
                  onActivate: toggle,
                  child: const Text('Open'),
                ),
              ),
              suite,
            ),
          );
          await tester.pumpAndSettle();
          final anchor = tester.widget<RawMenuAnchor>(
            find.byType(RawMenuAnchor),
          );
          anchor.childFocusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyDownEvent(key);
          await tester.pumpAndSettle();
          // Default menu keys use the entry's Object-typed id, so a
          // ValueKey<String> would not match even when the row is present.
          final entry = find.byKey(const ValueKey<Object>('first'));
          expect(entry, findsOneWidget);
          expect(
            tester.widget(entry),
            suite == InteractionSuite.standard
                ? isA<MenuItemButton>()
                : isA<SuitePressable>(),
          );
          await _repeatWithoutActivation(
            tester,
            key,
            controller: anchor.controller,
            entryFocus: _entryFocus(tester, entry),
            commands: commands,
          );
          // Select / gamepad A reach MenuItemButton through the default
          // ActivateIntent, which reports a pointer source; one activation
          // is what matters here.
          expect(
            commands,
            key == LogicalKeyboardKey.select ||
                    key == LogicalKeyboardKey.gameButtonA
                ? hasLength(1)
                : [InteractionSource.keyboard],
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets('${suite.name}: guard preserves traversal and other buttons', (
      tester,
    ) async {
      final outside = FocusNode();
      addTearDown(outside.dispose);
      var buttonCommands = 0, menuCommands = 0;
      await tester.pumpWidget(
        _app(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StarBridgeMenuAnchor(
                semanticLabel: 'Actions',
                entries: [
                  for (final id in ['one', 'two'])
                    StarBridgeMenuEntry(
                      id: id,
                      label: id,
                      onActivate: (_) => menuCommands++,
                      child: Text(id),
                    ),
                ],
                builder: (context, controller, focus, toggle) => SuitePressable(
                  kind: PressableKind.secondary,
                  focusNode: focus,
                  onActivate: toggle,
                  child: const Text('Open'),
                ),
              ),
              SuitePressable(
                kind: PressableKind.secondary,
                focusNode: outside,
                onActivate: (_) => buttonCommands++,
                child: const Text('Other button'),
              ),
            ],
          ),
          suite,
        ),
      );
      await tester.pumpAndSettle();
      final anchor = tester.widget<RawMenuAnchor>(find.byType(RawMenuAnchor));

      Future<void> holdOtherButton() async {
        outside.requestFocus();
        await tester.pump();
        expect(outside.hasPrimaryFocus, isTrue);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }

      await holdOtherButton();
      expect(buttonCommands, 2);
      anchor.childFocusNode!.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(anchor.controller.isOpen, isTrue);
      expect(
        _entryFocus(
          tester,
          find.byKey(const ValueKey<Object>('one')),
        ).hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        _entryFocus(
          tester,
          find.byKey(const ValueKey<Object>('two')),
        ).hasPrimaryFocus,
        isTrue,
      );
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        _entryFocus(
          tester,
          find.byKey(const ValueKey<Object>('one')),
        ).hasPrimaryFocus,
        isTrue,
      );
      expect(menuCommands, 0);
      // An attached menu guard must ignore events focused outside its scope.
      await holdOtherButton();
      expect(buttonCommands, 4);
      anchor.controller.close();
      await tester.pumpAndSettle();
      expect(anchor.controller.isOpen, isFalse);
      // Closing disposes the overlay guard and removes its early handler.
      await holdOtherButton();
      expect(buttonCommands, 6);
      expect(menuCommands, 0);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
