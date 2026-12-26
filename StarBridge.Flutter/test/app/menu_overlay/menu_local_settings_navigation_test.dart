import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_header.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_local_tools.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_locale.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_workspace.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_settings_search.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_workspace_controller.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_browser_resume_controller.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_display_editor.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_restore_editor.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_screenshot_directory_card.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_screenshot_editor.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_shortcut_settings_card.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_group_navigation.dart';
import 'package:starbridge_flutter/design_system/surfaces/starbridge_surface.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_search_field.dart';
import 'package:starbridge_flutter/platform/window/menu_browser_favorites.dart';

import '../../features/friends/social_layout_test.dart'
    show app, loadFonts, size;
import '../../features/overlay_settings/menu_browser_resume_settings_test.dart'
    show MemoryBrowserResume;
import '../../features/overlay_settings/menu_screenshot_directory_settings_test.dart'
    show DirectoryPort;
import '../../features/overlay_settings/menu_shortcut_summary_state_test.dart'
    as shortcut;

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
final _rail = find.byType(OverlayWorkspaceGroupNavigation);
final _body = find.byKey(const Key('menu-local-settings-body'));
final _field = find.byKey(const Key('settings-search-field'));
final _dropdown = find.byKey(const Key('menu-local-section-command'));

OverlayWorkspaceGroupNavigation _nav(WidgetTester t) => t.widget(_rail);

Future<void> _pump(
  WidgetTester t, {
  bool ports = true,
  Size bounds = const Size(820, 520),
  Locale locale = const Locale('zh', 'CN'),
}) async {
  size(t, const Size(1280, 720));
  final tools = MenuLocalToolsController((_, _) async => null)
    ..browserFavorites = const MenuBrowserFavorites([
      MenuBrowserFavorite('示例', 'https://example.invalid/'),
    ]);
  final workspace = MenuWorkspaceController(scope: Object(), panels: const []);
  final resume = MenuBrowserResumeController(MemoryBrowserResume());
  final port = shortcut.Port()..pending.complete(shortcut.original);
  addTearDown(tools.dispose);
  addTearDown(workspace.dispose);
  addTearDown(resume.dispose);
  await t.pumpWidget(
    app(
      Center(
        child: SizedBox.fromSize(
          size: bounds,
          child: Builder(
            builder: (context) => Localizations.override(
              context: context,
              locale: locale,
              child: MenuLocalSettings(
                tools: tools,
                workspace: workspace,
                shortcutSettings: ports ? port : null,
                browserResume: ports ? resume : null,
                screenshotDirectory: ports ? DirectoryPort() : null,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _search(WidgetTester t, String value) async {
  await t.enterText(_field, value);
  await t.pumpAndSettle();
}

Future<void> _findShortcut(WidgetTester t) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await t.sendKeyEvent(LogicalKeyboardKey.keyF);
  await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await t.pumpAndSettle();
}

Finder _group(Type editor) => find.ancestor(
  of: find.byType(editor),
  matching: find.byType(SettingsGroup),
);

void main() {
  setUpAll(loadFonts);
  for (final (width, railWidth) in const [
    (600.0, 196.0),
    (820.0, 196.0),
    (959.0, 196.0),
    (960.0, 232.0),
    (1280.0, 232.0),
  ]) {
    testWidgets('设置侧栏、标题和单层卡片 $width', (t) async {
      await _pump(t, bounds: Size(width, 520));
      final field = find.byType(SettingsSearchField);
      final first = find.byKey(const Key('menu-local-nav-shortcuts'));
      final second = find.byKey(const Key('menu-local-nav-window'));
      expect(_nav(t).settingsRail, isTrue);
      expect(find.text('设置分类'), findsNothing);
      expect(
        find.descendant(of: _rail, matching: find.byType(StarBridgeSurface)),
        findsNothing,
      );
      expect(t.getSize(field), Size(railWidth - 28, 36));
      expect(t.getSize(first), Size(railWidth - 28, 38));
      expect(
        t.getTopLeft(first).dy - t.getBottomLeft(field).dy,
        closeTo(14, 0.01),
      );
      expect(
        t.getTopLeft(second).dy - t.getBottomLeft(first).dy,
        closeTo(3, 0.01),
      );
      final selected = find.descendant(of: first, matching: find.text('快捷键'));
      expect(t.widget<Text>(selected).style?.fontWeight, FontWeight.w600);
      expect(t.widget<Text>(selected).maxLines, 1);
      expect(find.byType(SettingsGroup), findsNWidgets(11));
      final shortcuts = _group(MenuShortcutSettingsCard);
      final window = _group(MenuRestoreEditor);
      expect(
        t.widget<MenuRestoreEditor>(find.byType(MenuRestoreEditor)).showTitle,
        isFalse,
      );
      expect(
        t.widget<MenuRestoreEditor>(find.byType(MenuRestoreEditor)).rowDivider,
        isA<Divider>(),
      );
      expect(
        t
            .widget<MenuShortcutSettingsCard>(
              find.byType(MenuShortcutSettingsCard),
            )
            .embedded,
        isTrue,
      );
      expect(
        t.getTopLeft(window).dy - t.getBottomLeft(shortcuts).dy,
        closeTo(28, 0.01),
      );
      expect(
        t.getSize(window).width,
        lessThanOrEqualTo(settingsContentMaxWidth),
      );
      for (final group in find.byType(SettingsGroup).evaluate()) {
        final root = find.byWidget(group.widget);
        final card = find.descendant(
          of: root,
          matching: find.byType(StarBridgeSurface),
        );
        expect(card, findsOneWidget);
        final title = find.descendant(
          of: root,
          matching: find.text((group.widget as SettingsGroup).title!),
        );
        expect(title, findsOneWidget);
        expect(
          t.getTopLeft(card).dy - t.getBottomLeft(title).dy,
          closeTo(6, .01),
        );
      }
      expect(t.takeException(), isNull);
    }, variant: _windows);
  }

  testWidgets('点击、向上滚动和滚到底部按实际标题位置同步', (t) async {
    await _pump(t);
    expect(_nav(t).groups, [
      'shortcuts',
      'window',
      'display',
      'social',
      'dim',
      'toolbar',
      'browser',
      'image',
      'screenshot',
      'resume',
      'directory',
    ]);
    await t.tap(find.byKey(const Key('menu-local-nav-display')));
    await t.pumpAndSettle();
    expect(_nav(t).selected, 'display');
    expect(
      t.getTopLeft(_group(MenuDisplayEditor)).dy,
      closeTo(t.getTopLeft(_body).dy, 1),
    );
    final p = t.widget<SingleChildScrollView>(_body).controller!.position;
    p.jumpTo(p.pixels - 40);
    await t.pumpAndSettle();
    expect(_nav(t).selected, 'window');
    p.jumpTo(p.maxScrollExtent);
    await t.pumpAndSettle();
    expect(_nav(t).selected, 'directory');
    p.jumpTo(0);
    await t.pumpAndSettle();
    expect(_nav(t).selected, 'shortcuts');
  }, variant: _windows);

  testWidgets('缺少端口时保留本地分组，600 使用侧栏', (t) async {
    await _pump(t, ports: false, bounds: const Size(600, 400));
    expect(_nav(t).groups, [
      'window',
      'display',
      'social',
      'dim',
      'toolbar',
      'browser',
      'image',
      'screenshot',
    ]);
    expect(_nav(t).selected, 'window');
    expect(
      find.byType(MenuShortcutSettingsCard, skipOffstage: false),
      findsNothing,
    );
    expect(
      find.byType(MenuScreenshotDirectoryCard, skipOffstage: false),
      findsNothing,
    );
    await _search(t, '打开网页用');
    expect(find.text('没有匹配的设置'), findsOneWidget);
  }, variant: _windows);

  for (final bounds in const [
    Size(599, 360),
    Size(560, 360),
    Size(320, 200),
    Size(320, 128),
  ]) {
    testWidgets('窄窗 $bounds 下拉切组且不溢出', (t) async {
      await _pump(t, bounds: bounds);
      expect(_rail, findsNothing);
      expect(_dropdown, findsOneWidget);
      expect(
        t.getBottomLeft(_field).dy,
        lessThanOrEqualTo(t.getTopLeft(_body).dy),
      );
      await t.tap(_dropdown);
      await t.pumpAndSettle();
      // The body group heading also reads 窗口; tap the open menu's row.
      await t.tap(find.text('窗口').hitTestable().last);
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(_group(MenuRestoreEditor)).dy,
        closeTo(t.getTopLeft(_body).dy, 1),
      );
      expect(t.takeException(), isNull);
    }, variant: _windows);
  }

  testWidgets('过滤同步正文和左栏，空结果可一键清除', (t) async {
    await _pump(t);
    await _search(t, '截图');
    expect(_nav(t).groups, ['screenshot', 'directory']);
    expect(find.byType(MenuScreenshotEditor), findsOneWidget);
    expect(find.byType(MenuScreenshotDirectoryCard), findsOneWidget);
    expect(find.byType(MenuRestoreEditor), findsNothing);
    await _search(t, '不存在的设置');
    expect(_rail, findsNothing);
    expect(find.text('没有匹配的设置'), findsOneWidget);
    expect(find.byType(MenuScreenshotEditor), findsNothing);
    await t.tap(find.text('清除搜索'));
    await t.pumpAndSettle();
    expect(_nav(t).groups, hasLength(11));
    expect(t.widget<TextField>(_field).controller!.text, isEmpty);
  }, variant: _windows);

  testWidgets('隐藏后再显示保留快捷键草稿和收藏改名文本', (t) async {
    await _pump(t);
    final close = find.byKey(const Key('menu-shortcut-close'));
    await t.ensureVisible(close);
    await t.pumpAndSettle();
    await t.tap(close);
    await t.pumpAndSettle();
    final dirty = menuText(t.element(close), 'menu.shortcut.dirty');
    expect(find.text(dirty), findsOneWidget);
    final rename = find.text('改名');
    await t.ensureVisible(rename);
    await t.pumpAndSettle();
    await t.tap(rename);
    await t.pumpAndSettle();
    final name = find.byKey(const Key('menu-browser-favorite-name'));
    await t.enterText(name, '尚未提交的名称');
    await _search(t, '截图');
    expect(name, findsNothing);
    expect(close, findsNothing);
    await _search(t, '');
    expect(t.widget<TextField>(name).controller!.text, '尚未提交的名称');
    expect(find.text(dirty), findsOneWidget);
  }, variant: _windows);

  testWidgets('真实窗口 Ctrl+F 仅限活动设置，Esc 先清除再交给菜单', (t) async {
    size(t, const Size(1280, 720));
    var dismissals = 0;
    await t.pumpWidget(
      app(
        MenuBridgePreview(
          visible: true,
          onDismiss: () => dismissals++,
          localCall: (_, _) async => null,
        ),
      ),
    );
    await t.pumpAndSettle();
    final header = find.byType(MenuBridgeHeader);
    final label = menuText(t.element(header), 'navigation.settings');
    await t.tap(
      find.descendant(
        of: header,
        matching: find.byWidgetPredicate(
          (w) => w is BridgeMenuAction && w.label == label,
        ),
      ),
    );
    await t.pumpAndSettle();
    final search = t
        .widget<SettingsSearchField>(find.byType(SettingsSearchField))
        .focusNode;
    await _findShortcut(t);
    expect(search.hasFocus, isTrue);
    await _search(t, '截图');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(_field).controller!.text, isEmpty);
    expect(dismissals, 0);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(dismissals, 1);
    final workspace = t
        .widget<MenuOverlayWorkspace>(find.byType(MenuOverlayWorkspace))
        .controller;
    expect(workspace.open('image'), isTrue);
    await t.pumpAndSettle();
    await _findShortcut(t);
    expect(search.hasFocus, isFalse);
  }, variant: _windows);

  for (final (locale, snap, title, empty) in const [
    (Locale('zh', 'CN'), '窗口边缘吸附', '窗口', '没有匹配的设置'),
    (Locale('zh', 'TW'), '視窗邊緣吸附', '視窗', '沒有符合的設定'),
    (
      Locale('en', 'US'),
      'SNAP WINDOW EDGES',
      'Windows',
      'No matching settings',
    ),
  ]) {
    testWidgets('$locale 分组和行标题使用当前语言', (t) async {
      await _pump(t, locale: locale);
      final rail = _nav(t);
      final context = t.element(_rail);
      expect(rail.label!('window'), title);
      for (final group in MenuSettingsGroup.values) {
        final label = rail.label!(group.name);
        expect(label, isNot(contains('menu.')));
        if (locale.languageCode == 'zh') {
          expect(label, isNot(matches(RegExp('[A-Za-z]'))));
        } else {
          expect(label, isNot(matches(RegExp('[一-龥]'))));
        }
        for (final row in group.rows) {
          expect(menuText(context, 'menu.$row'), isNot('menu.$row'));
        }
      }
      await _search(t, snap);
      expect(_nav(t).groups, ['window']);
      await _search(t, '---xyz---');
      expect(find.text(empty), findsOneWidget);
    }, variant: _windows);
  }
}
