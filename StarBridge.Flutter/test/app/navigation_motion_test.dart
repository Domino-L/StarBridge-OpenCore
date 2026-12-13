import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_width_motion.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_content.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_navigation_target.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

final _pane = find.byType(StarBridgeNavigationPane);
final _workspace = find.byType(ShellWorkspaceContent);
// 顶栏方案 B：顶栏横跨整个窗口，只有页面区随侧栏让位。
final _pageArea = find
    .descendant(
      of: find.byType(NavigationWorkspaceInset),
      matching: find.byType(FocusTraversalOrder),
    )
    .first;
final _menu = find.byKey(const Key('navigation-personal-menu'));
final _collapse = find.byKey(const Key('navigation-collapse'));
const _outside = Offset(900, 400);
const _collapsed = '{"collapsed":true,"personalPinned":false}';
const _frame = Duration(milliseconds: 16);

Finder _item(String route) => find.descendant(
  of: _pane,
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is ShellNavigationItem && widget.descriptor.route == route,
  ),
);
// The settings page has its own SuiteSideNav; read the sidebar's.
SuiteSideNavState _motion(WidgetTester tester) =>
    tester.state<SuiteSideNavState>(
      find.descendant(of: _pane, matching: find.byType(SuiteSideNav)),
    );

void main() {
  setUpAll(loadFonts);

  testWidgets('停靠侧栏收起和展开时宽度与工作区边缘同步经过中间值', (tester) async {
    final app = await _PersonalApp.start(tester);
    final mouse = await app.mouse();
    final closed = app.widthFor(ShellLayoutMode.iconOnly);
    final open = app.widthFor(ShellLayoutMode.wide);
    expect(app.width, open);
    for (final destination in [closed, open]) {
      await tester.tap(_collapse);
      // 首帧提交目标布局，再推进动画时间。
      await tester.pump();
      await tester.pump(_frame);
      expect(app.width, allOf(greaterThan(closed), lessThan(open)));
      final edge = tester.getTopLeft(_pageArea).dx;
      expect(edge, allOf(greaterThan(closed), lessThan(open)));
      expect(edge, closeTo(app.width, 0.001));
      await tester.pump(const Duration(milliseconds: 224));
      expect(app.width, destination);
      expect(tester.getTopLeft(_pageArea).dx, destination);
    }
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('减少动画时停靠侧栏点击收起后一帧到达收起宽度', (tester) async {
    final app = await _PersonalApp.start(tester, reduceMotion: true);
    final mouse = await app.mouse();
    // 偏好通过应用本身解析到交互作用域，确保减少动画确实生效。
    expect(InteractionScope.of(tester.element(_pane)).animates, isFalse);
    await tester.tap(_collapse);
    await tester.pump(_frame);
    expect(app.width, app.widthFor(ShellLayoutMode.iconOnly));
    expect(tester.getTopLeft(_pageArea).dx, app.width);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('收起侧栏悬停一秒仅显示名字提示，移出后宽度仍不变', (tester) async {
    final app = await _PersonalApp.start(tester, initial: _collapsed);
    final mouse = await app.mouse();
    final closed = app.widthFor(ShellLayoutMode.iconOnly);
    final item = find.byType(ShellNavigationItem).first;
    final title = tester.widget<ShellNavigationItem>(item).descriptor.labelKey;
    final strings = AppStrings.of(tester.element(item));
    expect(closed, 60);
    await mouse.moveTo(tester.getCenter(item));
    await tester.pump(const Duration(seconds: 1));
    expect(app.width, closed);
    await tester.pump(const Duration(milliseconds: 200));
    expect(app.width, closed);
    expect(tester.getTopLeft(_pageArea).dx, closed);
    expect(find.text(strings.text(title)), findsOneWidget);
    expect(_menu, findsNothing);
    await mouse.moveTo(_outside);
    await app.pump();
    expect(app.width, closed);
    expect(tester.getTopLeft(_pageArea).dx, closed);
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击常驻设置行使用共享指示且指示条落到设置锚点', (tester) async {
    final app = await _PersonalApp.start(tester);
    final mouse = await app.mouse();
    await tester.tap(_item('/settings'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(app.route, '/settings');
    expect(
      tester
          .widget<StarBridgeNavigationTarget>(
            find.descendant(
              of: _item('/settings'),
              matching: find.byType(StarBridgeNavigationTarget),
            ),
          )
          .sharedSelection,
      isTrue,
    );
    final motion = _motion(tester);
    expect(motion.rectOf('/settings'), isNotNull);
    expect(motion.indicatorRect, isNotNull);
    expect(motion.indicatorRect, motion.rectOf('/settings'));
    await mouse.removePointer();
    await app.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('扫描风格指针选中文字跟随指示条变色而方向键下一帧立即强调', (tester) async {
    final app = await _PersonalApp.start(tester);
    final mouse = await app.mouse();
    expect(
      InteractionScope.of(tester.element(_pane)).suite,
      InteractionSuite.scan,
    );
    final pane = tester.widget<StarBridgeNavigationPane>(_pane);
    final primary = pane.registry.inRegion(NavigationRegion.primary).toList();
    expect(primary.length, greaterThanOrEqualTo(2));
    final first = _item(primary.first.route);
    final next = _item(primary[1].route);
    final accent = tester.element(_pane).tokens.colors.accent;
    Color? color(Finder item) => tester
        .widget<Text>(
          find.descendant(of: item, matching: find.byType(Text)).first,
        )
        .style
        ?.color;
    final destination = tester.getCenter(first);
    await mouse.moveTo(destination);
    await mouse.down(destination);
    await mouse.up();
    await tester.pump();
    await tester.pump(_frame);
    expect(app.route, primary.first.route);
    expect(color(first), isNot(accent));
    await tester.pump(const Duration(milliseconds: 484));
    expect(color(first), accent);
    tester.widget<ShellNavigationItem>(first).focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump(_frame);
    expect(app.route, primary[1].route);
    expect(color(next), accent);
    await mouse.removePointer();
    await app.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('侧栏收起展开静止状态空闲两秒均不调度帧', (tester) async {
    final app = await _PersonalApp.start(tester);
    final mouse = await app.mouse();
    // 首页背景自带持续动画，先进入静态的设置页，再要求完全不调度帧。
    await tester.tap(_item('/settings'));
    await app.pump();
    expect(app.route, '/settings');
    await mouse.moveTo(_outside);
    Future<void> idle(String state) async {
      // 先让刚开始的悬停淡出等短动画跑完，再静置两秒检查。
      await app.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: state);
      expect(tester.binding.transientCallbackCount, 0, reason: state);
    }

    await idle('设置页静止');
    await tester.tap(_collapse);
    await app.pump();
    expect(app.width, app.widthFor(ShellLayoutMode.iconOnly));
    await idle('收起静止');
    await tester.tap(_collapse);
    await app.pump();
    expect(app.width, app.widthFor(ShellLayoutMode.wide));
    await idle('展开静止');
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
  });
}

class _PersonalApp {
  _PersonalApp(this.tester, this.file, this.reduceMotion);

  final WidgetTester tester;
  final File file;
  final bool reduceMotion;

  String get route =>
      tester.widget<ShellWorkspaceContent>(_workspace).selected.route;
  double get width => tester.getSize(_pane).width;
  double widthFor(ShellLayoutMode mode) =>
      mode.navigationWidth(tester.element(_pane).tokens.density);

  static Future<_PersonalApp> start(
    WidgetTester tester, {
    String initial = '{"collapsed":false,"personalPinned":false}',
    bool reduceMotion = false,
  }) async {
    // 所有偏好文件都留在当前任务目录，避免读写真实用户配置。
    final directory = (await tester.runAsync(
      () async => Directory.current.createTempSync('navigation-motion-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final app = _PersonalApp(
      tester,
      File('${directory.path}/ui-sidebar'),
      reduceMotion,
    );
    await tester.runAsync(
      () => app.file.writeAsString(initial, encoding: utf8, flush: true),
    );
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
            preferences: InMemoryAppPreferences(
              initial: AppPreferences.defaults.copyWith(
                motionPreference: reduceMotion
                    ? MotionPreference.reduce
                    : MotionPreference.followSystem,
              ),
            ),
          ),
        ),
      ),
    );
    await pump();
  }

  Future<void> pump() async {
    for (var frame = 0; frame < 3; frame++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  Future<TestGesture> mouse() async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: _outside);
    return mouse;
  }
}
