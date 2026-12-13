import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_navigation_target.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_content.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

final _pane = find.byType(StarBridgeNavigationPane);
final _collapse = find.byKey(const Key('navigation-collapse'));
const _routes = ['/overlay', '/tools', '/settings'];
const _pages = ['浮层', '工具', '设置'];

Finder _item(String route) => find.descendant(
  of: _pane,
  matching: find.byWidgetPredicate(
    (w) => w is ShellNavigationItem && w.descriptor.route == route,
  ),
);
ShellNavigationItem _widget(WidgetTester t, String route) =>
    t.widget<ShellNavigationItem>(_item(route));

void main() {
  setUpAll(loadFonts);
  testWidgets('三行常驻有序，逐行点击导航并定位选中指示', (t) async {
    final app = await _PersonalApp.start(t);
    expect(
      t
          .widget<StarBridgeNavigationPane>(_pane)
          .registry
          .inRegion(NavigationRegion.personal)
          .map((d) => d.route),
      _routes,
    );
    for (final key in [
      'navigation-personal-space',
      'navigation-personal-menu',
      'navigation-personal-pin',
    ]) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    expect(
      find.descendant(of: _pane, matching: find.text('个人空间')),
      findsOneWidget,
    );
    var previousY = 0.0;
    for (var i = 0; i < _routes.length; i++) {
      expect(_item(_routes[i]).hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: _item(_routes[i]), matching: find.text(_pages[i])),
        findsOneWidget,
      );
      final y = t.getTopLeft(_item(_routes[i])).dy;
      expect(y, greaterThan(previousY));
      previousY = y;
      await t.tap(_item(_routes[i]));
      await app.pump();
      expect(app.route, _routes[i]);
      final nav = t.state<SuiteSideNavState>(
        find.descendant(of: _pane, matching: find.byType(SuiteSideNav)),
      );
      expect(nav.rectOf(_routes[i]), isNotNull);
      expect(nav.indicatorRect, nav.rectOf(_routes[i]));
    }
    expect(t.takeException(), isNull);
  });
  testWidgets('上下键在主导航与三行间连续导航，末行停住', (t) async {
    final app = await _PersonalApp.start(t);
    final primary = t
        .widget<StarBridgeNavigationPane>(_pane)
        .registry
        .inRegion(NavigationRegion.primary)
        .last;
    _widget(t, primary.route).focusNode!.requestFocus();
    await t.pump();
    for (final route in [..._routes, _routes.last]) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await app.pump();
      expect(app.route, route);
      expect(_widget(t, route).focusNode!.hasPrimaryFocus, isTrue);
    }
    for (final route in ['/tools', '/overlay', primary.route]) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await app.pump();
      expect(app.route, route);
      expect(_widget(t, route).focusNode!.hasPrimaryFocus, isTrue);
    }
    expect(t.takeException(), isNull);
  });
  testWidgets('收起保留图标与标题占高，名字提示在右侧', (t) async {
    final app = await _PersonalApp.start(t);
    final heading = find.byKey(const Key('navigation-personal-heading'));
    final height = t.getSize(heading).height;
    final positions = [
      for (final route in _routes) t.getCenter(_item(route)).dy,
    ];
    await t.tap(_collapse);
    await app.pump();
    expect(
      t.getSize(_pane).width,
      ShellLayoutMode.iconOnly.navigationWidth(t.element(_pane).tokens.density),
    );
    expect(t.getSize(heading).height, height);
    expect(
      find.descendant(of: _pane, matching: find.text('个人空间')),
      findsNothing,
    );
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(900, 400));
    for (var i = 0; i < _routes.length; i++) {
      final item = _item(_routes[i]);
      expect(item.hitTestable(), findsOneWidget);
      expect(t.getCenter(item).dy, positions[i]);
      expect(
        find.descendant(of: item, matching: find.byType(Text)),
        findsNothing,
      );
      final hint = t.widget<StarBridgeTooltip>(
        find.descendant(of: item, matching: find.byType(StarBridgeTooltip)),
      );
      expect(hint.message, _pages[i]);
      expect(hint.placement, SuiteTooltipPlacement.end);
      await mouse.moveTo(t.getCenter(item));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text(_pages[i]), findsOneWidget);
      expect(
        t.getRect(find.text(_pages[i])).left,
        greaterThanOrEqualTo(t.getRect(_pane).right),
      );
    }
    await mouse.removePointer();
    await app.pump();
    expect(t.takeException(), isNull);
  });
  for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
    testWidgets('常驻行Tab可达并支持键盘激活 ${key.keyLabel}', (t) async {
      final app = await _PersonalApp.start(t);
      final focus = _widget(t, '/tools').focusNode!;
      for (var step = 0; step < 60 && !focus.hasPrimaryFocus; step++) {
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pump();
      }
      expect(focus.hasPrimaryFocus, isTrue);
      await t.sendKeyEvent(key);
      await app.pump();
      expect(app.route, '/tools');
      expect(t.takeException(), isNull);
    });
  }
  testWidgets('常驻行忽略组合激活键与右键，语义tap仍导航', (t) async {
    final app = await _PersonalApp.start(t);
    final before = app.route;
    _widget(t, '/settings').focusNode!.requestFocus();
    await t.pump();
    for (final pair in [
      (LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.space),
      (LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.enter),
    ]) {
      await t.sendKeyDownEvent(pair.$1);
      await t.sendKeyEvent(pair.$2);
      await t.sendKeyUpEvent(pair.$1);
      await app.pump();
      expect(app.route, before);
    }
    await t.tap(_item('/settings'), buttons: kSecondaryMouseButton);
    await app.pump();
    expect(app.route, before);
    final semantics = t.ensureSemantics();
    final target = find.descendant(
      of: _item('/settings'),
      matching: find.byType(StarBridgeNavigationTarget),
    );
    final node = t.getSemantics(target);
    expect(node.label, '设置');
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.tap,
    );
    await app.pump();
    expect(app.route, '/settings');
    semantics.dispose();
    expect(t.takeException(), isNull);
  });

  testWidgets('旧固定偏好忽略，收起仍恢复且保存collapsed与hoverExpand', (t) async {
    final app = await _PersonalApp.start(
      t,
      initial: '{"collapsed":true,"personalPinned":true}',
    );
    expect(t.getSize(_pane).width, 60);
    for (final route in _routes) {
      expect(_item(route).hitTestable(), findsOneWidget);
    }
    await t.tap(_collapse);
    await app.pump();
    expect(jsonDecode((await t.runAsync(app.file.readAsString))!), {
      'collapsed': false,
      'hoverExpand': false,
    });
    await app.restart();
    for (final page in _pages) {
      expect(
        find.descendant(of: _pane, matching: find.text(page)),
        findsOneWidget,
      );
    }
    expect(t.takeException(), isNull);
  });
  testWidgets('旧两键文件恢复展开，页面仍常驻', (t) async {
    final app = await _PersonalApp.start(
      t,
      initial: '{"pinned":true,"collapsed":false}',
    );
    expect(
      t.getSize(_pane).width,
      ShellLayoutMode.wide.navigationWidth(t.element(_pane).tokens.density),
    );
    for (final route in _routes) {
      expect(_item(route).hitTestable(), findsOneWidget);
    }
    await app.pump();
    expect(t.takeException(), isNull);
  });
}

class _PersonalApp {
  _PersonalApp(this.tester, this.file);
  final WidgetTester tester;
  final File file;
  String get route => tester
      .widget<ShellWorkspaceContent>(find.byType(ShellWorkspaceContent))
      .selected
      .route;
  static Future<_PersonalApp> start(
    WidgetTester tester, {
    String? initial,
  }) async {
    final directory = (await tester.runAsync(
      () async => Directory.current.createTempSync('personal-space-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.reset);
    final app = _PersonalApp(tester, File('${directory.path}/ui-sidebar'));
    if (initial != null) {
      await tester.runAsync(
        () => app.file.writeAsString(initial, encoding: utf8, flush: true),
      );
    }
    await app.restart();
    return app;
  }

  Future<void> restart() async {
    await tester.pumpWidget(
      NavigationSidebarPreferenceScope(
        preference: NavigationSidebarPreference(file),
        child: StarBridgeApp(
          key: UniqueKey(),
          composition: AppComposition.forShellReview(
            windowChrome: InMemoryWindowChrome(),
            preferences: InMemoryAppPreferences(),
          ),
        ),
      ),
    );
    await pump();
  }

  Future<void> pump() async {
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }
}
