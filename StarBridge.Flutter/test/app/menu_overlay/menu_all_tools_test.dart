import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_all_tools_search.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_workspace.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_dock_capacity.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_local_tools.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_toolbar_compact_editor.dart';
import 'package:starbridge_flutter/app/menu_overlay/tools/menu_tool_descriptor.dart';
import 'package:starbridge_flutter/platform/window/menu_toolbar_preferences.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts;

const _all = ValueKey('menu-tool-allTools');
const _panel = ValueKey('menu-all-tools-panel');
const _search = ValueKey('menu-all-tools-search');

Future<MenuLocalToolsController> _pump(
  WidgetTester tester,
  Size screen, {
  MenuToolbarPreferences? toolbar,
}) async {
  size(tester, screen);
  final tools = MenuLocalToolsController((_, _) async => null);
  if (toolbar != null) tools.settings(toolbar: toolbar);
  await tester.pumpWidget(
    app(
      MenuBridgePreview(
        visible: true,
        localToolsController: tools,
        onDismiss: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
  return tools;
}

Future<void> _done(WidgetTester tester, MenuLocalToolsController tools) async {
  await tester.pumpWidget(const SizedBox());
  tools.dispose();
}

void main() {
  setUpAll(loadFonts);

  test('search takes Chinese, pinyin initials and English', () {
    bool hangar(String q) => menuToolMatches(
      q,
      id: 'execHangar',
      title: '行政机库',
      keywords: const ['xzjk', 'hangar'],
    );
    expect(hangar('机库'), isTrue);
    expect(hangar('xzjk'), isTrue);
    expect(hangar('XZ'), isTrue);
    expect(hangar('hangar'), isTrue);
    expect(hangar('fleet'), isFalse);
    expect(hangar(''), isTrue);
  });

  test('toolbar cap follows screen width and keeps the saved order', () {
    const capabilities = MenuToolCapabilities(
      localTools: true,
      relayPages: {'marketplace', 'officialFleet'},
    );
    final wide = MenuDockLayout.of(
      const MenuToolbarPreferences(),
      capabilities,
      1600,
    );
    // floor((1280 - 82 - 48) / 82) = 14: every pinned tool fits.
    expect(wide.capacity, 14);
    expect(wide.overflow, isEmpty);
    final narrow = MenuDockLayout.of(
      const MenuToolbarPreferences(),
      capabilities,
      1100,
    );
    // floor((880 - 82 - 48) / 82) = 9.
    expect(narrow.capacity, 9);
    expect(narrow.shown.length, 9);
    expect(narrow.overflow, ['marketplace', 'officialFleet']);
    expect(narrow.full, isTrue);
  });

  testWidgets('the bottom toolbar has no dividers and even spacing', (
    tester,
  ) async {
    final tools = await _pump(tester, const Size(1920, 1080));
    final dock = find.byKey(const ValueKey('menu-visual-dock'));
    expect(
      find.descendant(of: dock, matching: find.byType(VerticalDivider)),
      findsNothing,
    );
    final cells = find.descendant(
      of: dock,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox &&
            widget.width == menuDockCellWidth('standard') &&
            widget.height == null,
      ),
    );
    final lefts = [
      for (final element in cells.evaluate())
        tester.getTopLeft(find.byWidget(element.widget)).dx,
    ]..sort();
    expect(lefts.length, greaterThanOrEqualTo(3));
    for (var i = 1; i < lefts.length; i++) {
      expect(lefts[i] - lefts[i - 1], menuDockCellWidth('standard'));
    }
    await _done(tester, tools);
  });

  testWidgets('全部工具 opens a grouped panel above the bottom toolbar', (
    tester,
  ) async {
    final tools = await _pump(tester, const Size(1600, 900));
    expect(find.byKey(_all), findsOneWidget);
    expect(find.byKey(_panel), findsNothing);
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsOneWidget);
    // 舰队与交易 is empty here: both tools need the page relay.
    for (final group in ['社交', '游戏工具', '桌面工具']) {
      expect(find.text(group), findsOneWidget, reason: group);
    }
    final panel = tester.getRect(find.byKey(_panel));
    final dock = tester.getRect(find.byKey(const ValueKey('menu-visual-dock')));
    expect(panel.bottom, lessThanOrEqualTo(dock.top));
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('menu-all-tools-friends')));
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsNothing);
    final workspace = tester
        .widget<MenuBridgeWorkspace>(find.byType(MenuBridgeWorkspace))
        .controller;
    expect(workspace.isOpen('friends'), isTrue);
    await _done(tester, tools);
  });

  testWidgets('a narrow screen hides the last tools without unpinning them', (
    tester,
  ) async {
    // No relay pages here, so 9 tools are pinned; 1000 px holds 8.
    final tools = await _pump(tester, const Size(1000, 760));
    expect(find.byKey(const ValueKey('menu-all-tools-more')), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(tools.toolbar.hidden, isEmpty);
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    expect(find.text('常用栏放不下，暂时在这里'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('menu-all-tools-execHangar')),
      findsOneWidget,
    );
    await _done(tester, tools);
  });

  testWidgets('search filters, Esc clears first, Enter opens the match', (
    tester,
  ) async {
    final tools = await _pump(tester, const Size(1600, 900));
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_search), 'llq');
    await tester.pumpAndSettle();
    expect(find.text('找到 1 个'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('menu-all-tools-browser')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('menu-all-tools-friends')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsOneWidget);
    expect(
      find.byKey(const ValueKey('menu-all-tools-friends')),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(_search), 'friends');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.byKey(_panel), findsNothing);
    final workspace = tester
        .widget<MenuBridgeWorkspace>(find.byType(MenuBridgeWorkspace))
        .controller;
    expect(workspace.isOpen('friends'), isTrue);
    await _done(tester, tools);
  });

  testWidgets('hovering a tile unpins it; a full toolbar refuses a pin', (
    tester,
  ) async {
    final tools = await _pump(tester, const Size(1000, 760));
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    await tester.ensureVisible(
      find.byKey(const ValueKey('menu-all-tools-image')),
    );
    await tester.pumpAndSettle();
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('menu-all-tools-image'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('从常用栏取下'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-all-tools-corner')));
    await tester.pumpAndSettle();
    expect(tools.toolbar.hidden, ['image']);
    // Still full: 8 pinned tools against a cap of 8.
    await gesture.moveTo(Offset.zero);
    await tester.ensureVisible(
      find.byKey(const ValueKey('menu-all-tools-image')),
    );
    await tester.pumpAndSettle();
    await gesture.moveTo(
      tester.getCenter(find.byKey(const ValueKey('menu-all-tools-image'))),
    );
    await tester.pumpAndSettle();
    expect(find.text('固定到常用栏'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('menu-all-tools-corner')));
    await tester.pumpAndSettle();
    expect(tools.toolbar.hidden, ['image']);
    expect(find.byKey(const ValueKey('menu-all-tools-notice')), findsOneWidget);
    expect(find.text('常用栏已满，先取下一个'), findsOneWidget);
    await _done(tester, tools);
  });

  testWidgets('a freed slot can be pinned again without reopening the panel', (
    tester,
  ) async {
    // 9 pinned, cap 8. Unpin two (7 left), then pin one back: the panel
    // must judge "full" from the current pins, not the dock's last frame.
    final tools = await _pump(tester, const Size(1000, 760));
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);
    Future<void> corner(String id) async {
      await gesture.moveTo(Offset.zero);
      final tile = find.byKey(ValueKey('menu-all-tools-$id'));
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await gesture.moveTo(tester.getCenter(tile));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-all-tools-corner')));
      await tester.pumpAndSettle();
    }

    await corner('image');
    await corner('screenshot');
    expect(tools.toolbar.hidden, ['image', 'screenshot']);
    await corner('image');
    expect(tools.toolbar.hidden, ['screenshot']);
    expect(find.text('常用栏已满，先取下一个'), findsNothing);
    await _done(tester, tools);
  });

  testWidgets('a top toolbar sits under the header and the panel opens down', (
    tester,
  ) async {
    final tools = await _pump(
      tester,
      const Size(1600, 900),
      toolbar: const MenuToolbarPreferences(position: 'top'),
    );
    final dock = tester.getRect(find.byKey(const ValueKey('menu-visual-dock')));
    expect(dock.top, lessThan(300));
    await tester.tap(find.byKey(_all));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byKey(_panel));
    expect(panel.top, greaterThanOrEqualTo(dock.bottom));
    await _done(tester, tools);
  });

  testWidgets('a top toolbar keeps windows below its measured bottom edge', (
    tester,
  ) async {
    final tools = await _pump(
      tester,
      const Size(1280, 720),
      toolbar: const MenuToolbarPreferences(position: 'top'),
    );
    final workspace = tester
        .widget<MenuBridgeWorkspace>(find.byType(MenuBridgeWorkspace))
        .controller;
    for (final id in ['friends', 'comms']) {
      workspace.open(id);
    }
    await tester.pumpAndSettle();
    final dock = tester.getRect(find.byKey(const ValueKey('menu-visual-dock')));
    for (final id in ['friends', 'comms']) {
      final window = tester.getRect(find.byKey(ValueKey('menu-panel-$id')));
      expect(window.top, greaterThanOrEqualTo(dock.bottom), reason: id);
    }
    await _done(tester, tools);
  });

  testWidgets('in-game 常用栏 settings use the light controls', (tester) async {
    size(tester, const Size(900, 900));
    var value = const MenuToolbarPreferences();
    var widgetShown = true;
    await tester.pumpWidget(
      app(
        Material(
          child: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => MenuToolbarCompactEditor(
                value: value,
                onChanged: (next) => setState(() => value = next),
                hangarWidgetShown: widgetShown,
                onHangarWidget: (next) => setState(() => widgetShown = next),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Switch), findsNothing);
    expect(find.text('固定，不能取下'), findsOneWidget);
    expect(find.text('固定在最右'), findsOneWidget);
    // two columns: 好友 sits beside 信息浮层, not under it
    final hud = tester.getRect(
      find.byKey(const ValueKey('menu-toolbar-item-hud')),
    );
    final org = tester.getRect(
      find.byKey(const ValueKey('menu-toolbar-item-organizations')),
    );
    expect(org.top, hud.top);
    expect(hud.height, lessThan(44));
    // D398: the box stays put when its text changes.
    Rect box() => tester.getRect(
      find
          .descendant(
            of: find.byKey(const ValueKey('menu-toolbar-visible-image')),
            matching: find.byType(Container),
          )
          .last,
    );
    final before = box();
    await tester.tap(find.byKey(const ValueKey('menu-toolbar-visible-image')));
    await tester.pumpAndSettle();
    expect(value.hidden, ['image']);
    expect(box(), before);
    expect(find.text('不在常用栏'), findsOneWidget);
    await tester.tap(find.text('上方'));
    await tester.pumpAndSettle();
    expect(value.position, 'top');
    await tester.tap(
      find.byKey(const ValueKey('menu-toolbar-widget-execHangar')),
    );
    await tester.pumpAndSettle();
    expect(widgetShown, isFalse);
  });
}
