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
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_width_motion.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/communities/community_logo.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/features/communities/community_shortcuts_all_row.dart';
import 'package:starbridge_flutter/features/settings/general_settings_sidebar.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

final _pane = find.byType(StarBridgeNavigationPane);
final _toggle = find.byKey(const Key('navigation-collapse'));

NavigationCollapseState _state(WidgetTester t) =>
    NavigationCollapseScope.maybeOf(t.element(_pane))!;

double _width(WidgetTester t) => t.getSize(_pane).width;

// Only the sidebar row: an opened page carries the same route key.
Finder _item(WidgetTester t) => find.descendant(
  of: _pane,
  matching: find.byKey(
    ValueKey(
      t
          .widgetList<ShellNavigationItem>(find.byType(ShellNavigationItem))
          .firstWhere((item) => item.descriptor.attentionDetail == null)
          .descriptor
          .route,
    ),
  ),
);

// The shell-review example has only two joined organizations. Six are needed
// to exercise the real "all organizations" row (shown only above five).
class _SidebarCommunities implements CommunitiesPort {
  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  }) async => CommunityDirectory(view, query, [
    for (var i = 0; i < 6; i++)
      CommunityCard(
        targetRef: 'hover-organization-$i',
        organizationRef: 'hover-organization-$i',
        name: 'Hover organization $i',
        relationship: 'member',
      ),
  ]);

  @override
  Future<String> execute(String action, String targetRef) async => 'rejected';

  @override
  Future<void> close() async {}
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<NavigationSidebarPreference> _start(
  WidgetTester t, {
  bool hoverPeek = false,
  bool collapsed = true,
  Size size = const Size(1440, 900),
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final preference = NavigationSidebarPreference(null);
  await preference.save(
    NavigationSidebarSaved(collapsed: collapsed, hoverPeek: hoverPeek),
  );
  await t.pumpWidget(
    NavigationSidebarPreferenceScope(
      preference: preference,
      child: StarBridgeApp(
        // 固定在节日之外：节日期间侧栏后面有整窗背景，浮动时不画阴影。
        now: () => DateTime(2026, 11, 15),
        composition: AppComposition.forTest(
          communitiesPortFactory: _SidebarCommunities.new,
          windowChrome: InMemoryWindowChrome(),
          preferences: InMemoryAppPreferences(),
        ),
      ),
    ),
  );
  await _settle(t);
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 500)),
  );
  await _settle(t);
  expect(_width(t), collapsed ? 60 : 224);
  expect(find.byType(CommunityShortcutRow), findsNWidgets(5));
  expect(find.byType(CommunityShortcutsAllRow), findsOneWidget);
  return preference;
}

Future<TestGesture> _mouse(WidgetTester t) async {
  final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: const Offset(1200, 500));
  addTearDown(mouse.removePointer);
  return mouse;
}

Map<String, Offset> _icons(WidgetTester t) {
  final result = <String, Offset>{};
  for (final item in t.widgetList<ShellNavigationItem>(
    find.byType(ShellNavigationItem),
  )) {
    result[item.descriptor.route] = t.getCenter(
      find
          .descendant(
            of: find.byWidget(item),
            matching: find.byType(StarBridgeIcon),
          )
          .first,
    );
  }
  for (var i = 0; i < find.byType(CommunityLogo).evaluate().length; i++) {
    result['organization-$i'] = t.getCenter(find.byType(CommunityLogo).at(i));
  }
  result['all'] = t.getCenter(
    find
        .descendant(
          of: find.byType(CommunityShortcutsAllRow),
          matching: find.byType(StarBridgeIcon),
        )
        .first,
  );
  result['arrow'] = t.getCenter(
    find.byKey(const Key('navigation-collapse-glyph')),
  );
  return result;
}

Iterable<StarBridgeTooltip> _hints(WidgetTester t, Finder owner) =>
    t.widgetList<StarBridgeTooltip>(
      find.descendant(of: owner, matching: find.byType(StarBridgeTooltip)),
    );

void main() {
  setUpAll(loadFonts);

  for (final size in const [Size(1440, 900), Size(1100, 760)]) {
    for (final hoverPeek in [false, true]) {
      testWidgets('shell geometry $size hoverExpand=$hoverPeek', (t) async {
        await _start(t, size: size, hoverPeek: hoverPeek);
        final mouse = await _mouse(t);
        final rail = _icons(t);
        expect(
          rail.keys,
          containsAll([
            'organization-0',
            'organization-4',
            'all',
            '/overlay',
            '/tools',
            '/settings',
            'arrow',
          ]),
        );
        final primary = t
            .widgetList<ShellNavigationItem>(find.byType(ShellNavigationItem))
            .where(
              (item) =>
                  item.descriptor.navigationRegion == NavigationRegion.primary,
            );
        expect(primary, isNotEmpty);
        for (final item in primary) {
          expect(rail, contains(item.descriptor.route));
        }
        expect(_width(t), 60);
        for (final entry in rail.entries) {
          expect(entry.value.dx, closeTo(_width(t) / 2, .5), reason: entry.key);
        }
        final workspace = find.byType(NavigationWorkspaceInset);
        double pageLeft() => t
            .getTopLeft(
              find.byWidget(
                t.widget<NavigationWorkspaceInset>(workspace).child,
              ),
            )
            .dx;
        expect(pageLeft(), 60);
        if (hoverPeek) {
          await mouse.moveTo(t.getCenter(_item(t)));
        } else {
          await t.tap(_toggle);
          await mouse.moveTo(Offset(size.width - 200, 500));
        }
        await _settle(t);
        expect(_width(t), 224);
        expect(_state(t).hoverExpanded, hoverPeek);
        final inset = t.widget<NavigationWorkspaceInset>(workspace).left;
        if (hoverPeek) {
          expect(inset, 60);
          expect(pageLeft(), 60);
        } else {
          final sidebarRight = t.getRect(_pane).right;
          expect(sidebarRight, 224);
          expect(inset, greaterThanOrEqualTo(sidebarRight));
          expect(pageLeft(), greaterThanOrEqualTo(sidebarRight));
        }
        expect(t.takeException(), isNull);
      });
    }
  }

  test('legacy preferences default off; explicit setting round trips with collapsed', () async {
    final directory = Directory.current.createTempSync('hover-preference-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/ui-sidebar');
    for (final entry in <Map<String, Object?>>[
      {},
      {'hoverPeek': false},
      {'hoverPeek': true},
      {'hoverPeek': 'ignored legacy value'},
      {'hoverExpand': false},
      {'hoverExpand': true},
      {'hoverPeek': true, 'hoverExpand': false},
      {'hoverPeek': false, 'hoverExpand': true},
    ]) {
      final enabled = entry['hoverExpand'] == true;
      file.writeAsStringSync(
        jsonEncode({
          'collapsed': true,
          ...entry,
          'personalPinned': 'ignored legacy value',
        }),
      );
      final preference = NavigationSidebarPreference(file);
      final saved = preference.loadSync()!;
      expect(saved.collapsed, isTrue);
      expect(saved.hoverPeek, enabled);
      expect(preference.hoverPeek.value, enabled);
      expect(await preference.setHoverPeek(!enabled), isTrue);
      expect(jsonDecode(file.readAsStringSync()), {
        'collapsed': true,
        'hoverExpand': !enabled,
      });
      expect(NavigationSidebarPreference(file).loadSync()!.hoverPeek, !enabled);
    }
    expect(NavigationSidebarPreference(null).hoverPeek.value, isFalse);
  });

  testWidgets(
    'default off: one second stays 60 and names remain on the right',
    (t) async {
      await _start(t);
      final mouse = await _mouse(t);
      final item = _item(t);
      final hint = _hints(t, item).first;
      expect(hint.message, isNotEmpty);
      expect(hint.placement, SuiteTooltipPlacement.end);
      await mouse.moveTo(t.getCenter(item));
      await t.pump(const Duration(seconds: 1));
      await t.pump();
      expect(_width(t), 60);
      expect(_state(t).hoverExpanded, isFalse);
      for (final owner in [
        find.byType(CommunityShortcutRow).first,
        find.byType(CommunityShortcutsAllRow),
      ]) {
        expect(_hints(t, owner).first.message, isNotEmpty);
        expect(_hints(t, owner).first.placement, SuiteTooltipPlacement.end);
      }
    },
  );

  testWidgets(
    '200ms peek overlays page; 300ms grace; every icon keeps its center',
    (t) async {
      await _start(t, hoverPeek: true);
      final mouse = await _mouse(t);
      final inset = t
          .widget<NavigationWorkspaceInset>(
            find.byType(NavigationWorkspaceInset),
          )
          .left;
      final rail = _icons(t);
      await mouse.moveTo(t.getCenter(_item(t)));
      await t.pump(const Duration(milliseconds: 199));
      expect(_width(t), 60);
      await t.pump(const Duration(milliseconds: 1));
      expect(_state(t).hoverExpanded, isTrue);
      await _settle(t); // Historical width animation follows the hover delay.
      expect(_width(t), 224);
      expect(
        t
            .widget<NavigationWorkspaceInset>(
              find.byType(NavigationWorkspaceInset),
            )
            .left,
        inset,
      );
      expect(_icons(t), rail);
      final decorations = t.widgetList<Container>(
        find.descendant(of: _pane, matching: find.byType(Container)),
      );
      expect(
        decorations.any(
          (c) =>
              c.decoration is BoxDecoration &&
              ((c.decoration! as BoxDecoration).boxShadow?.isNotEmpty ?? false),
        ),
        isTrue,
      );
      await mouse.moveTo(const Offset(1200, 500));
      await t.pump(const Duration(milliseconds: 299));
      expect(_state(t).hoverExpanded, isTrue);
      expect(_width(t), 224);
      await t.pump(const Duration(milliseconds: 2));
      expect(_state(t).hoverExpanded, isFalse);
      await _settle(t);
      expect(_width(t), 60);
      expect(_icons(t), rail);
    },
  );

  testWidgets(
    'Escape closes peek and manual collapse holds until pointer leaves',
    (t) async {
      await _start(t, hoverPeek: true);
      final mouse = await _mouse(t);
      final item = _item(t);
      await mouse.moveTo(t.getCenter(item));
      await _settle(t);
      expect(_width(t), 224);
      await t.tap(item); // Give the shell focus before Escape.
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(t);
      expect(_width(t), 60);
      await t.pump(const Duration(seconds: 1));
      expect(_width(t), 60);
      await mouse.moveTo(const Offset(1200, 500));
      await t.pump(const Duration(milliseconds: 301));
      await mouse.moveTo(t.getCenter(item));
      await _settle(t);
      expect(_width(t), 224);
      await mouse.moveTo(t.getCenter(_toggle));
      await t.tap(_toggle);
      await _settle(t);
      expect(_width(t), 60);
      await t.pump(const Duration(seconds: 1));
      expect(_width(t), 60);
      await mouse.moveTo(const Offset(1200, 500));
      await t.pump(const Duration(milliseconds: 301));
      await mouse.moveTo(t.getCenter(item));
      await _settle(t);
      expect(_width(t), 224);
    },
  );

  testWidgets('live setting removes name hints and closes an active peek', (
    t,
  ) async {
    final preference = await _start(t);
    final mouse = await _mouse(t);
    final item = _item(t);
    await mouse.moveTo(t.getCenter(item));
    await t.pump(const Duration(seconds: 1));
    await preference.setHoverPeek(true);
    await t.pump();
    expect(_hints(t, item).where((hint) => hint.message.isNotEmpty), isEmpty);
    for (final owner in [
      find.byType(CommunityShortcutRow).first,
      find.byType(CommunityShortcutsAllRow),
    ]) {
      expect(
        _hints(t, owner).where((hint) => hint.message.isNotEmpty),
        isEmpty,
      );
    }
    // The hidden name still reaches screen readers (review R3 #3).
    final semantics = t.ensureSemantics();
    final org = find.byType(CommunityShortcutRow).first;
    expect(
      t.getSemantics(org).label,
      contains(t.widget<CommunityShortcutRow>(org).community.name),
    );
    semantics.dispose();
    // Arrow hint is retained even with hover peek enabled.
    final arrowHint = t.widget<StarBridgeTooltip>(
      find
          .ancestor(of: _toggle, matching: find.byType(StarBridgeTooltip))
          .first,
    );
    expect(arrowHint.message, isNotEmpty);
    await _settle(t);
    expect(_width(t), 224);
    await preference.setHoverPeek(false);
    await t.pump();
    expect(_state(t).hoverExpanded, isFalse);
    await _settle(t);
    expect(_width(t), 60);
    expect(_hints(t, item).first.message, isNotEmpty);
    expect(_hints(t, item).first.placement, SuiteTooltipPlacement.end);
    await t.pump(const Duration(seconds: 1));
    expect(_width(t), 60);
  });

  testWidgets(
    'restored settings switch uses the stable key and updates preference',
    (t) async {
      final preference = await _start(t);
      final context = t.element(_pane);
      final theme = Theme.of(context);
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: const [AppStringsDelegate()],
          home: NavigationSidebarPreferenceScope(
            preference: preference,
            child: const Scaffold(body: GeneralSettingsSidebar()),
          ),
        ),
      );
      // AppStringsDelegate completes asynchronously in this standalone app.
      await _settle(t);
      final toggle = find.byKey(const Key('general-sidebar-hover-peek'));
      expect(toggle, findsOneWidget);
      await t.tap(toggle);
      await t.pump();
      expect(preference.hoverPeek.value, isTrue);
      await t.tap(toggle);
      await t.pump();
      expect(preference.hoverPeek.value, isFalse);
    },
  );
}
