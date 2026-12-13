import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:starbridge_flutter/features/communities/community_logo.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

/// 12-05 用户定：侧栏图标零偏移。展开（停靠）和收起两种状态下，每个图标的
/// 中心坐标必须完全相同——量坐标、加几何测试，误差为 0。
Future<Map<String, Rect>> _icons(WidgetTester tester) async {
  final strings = AppStrings.of(tester.element(find.byType(Scaffold).first));
  final out = <String, Rect>{};
  for (final item in tester.widgetList<ShellNavigationItem>(
    find.byType(ShellNavigationItem),
  )) {
    final icon = find.descendant(
      of: find.byWidget(item),
      matching: find.byType(StarBridgeIcon),
    );
    out[strings.text(item.descriptor.labelKey)] = tester.getRect(icon.first);
  }
  final logos = find.byType(CommunityLogo);
  for (var i = 0; i < logos.evaluate().length; i++) {
    out['组织 ${i + 1}'] = tester.getRect(logos.at(i));
  }
  out['浮层'] = tester.getRect(
    find
        .descendant(
          of: find.byKey(const ValueKey('/overlay')),
          matching: find.byType(StarBridgeIcon),
        )
        .first,
  );
  final arrow = find.byKey(const Key('navigation-collapse-glyph'));
  expect(arrow, findsOneWidget);
  out['底部按钮'] = tester.getRect(arrow);
  return out;
}

void _expectSameColumn(Map<String, Rect> icons) {
  final x = icons['浮层']!.center.dx;
  for (final entry in icons.entries) {
    expect(entry.value.center.dx, x, reason: '同一状态内所有图标中心 x 完全相同：${entry.key}');
  }
}

List<double> _organizationHeights(WidgetTester tester) {
  return [
    for (final element in find.byType(CommunityLogo).evaluate())
      tester
          .getSize(
            find
                .ancestor(
                  of: find.byWidget(element.widget),
                  matching: find.byType(StarBridgeActionRow),
                )
                .first,
          )
          .height,
  ];
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(loadFonts);

  for (final size in const [
    Size(1313, 800),
    Size(1920, 1080),
    Size(1100, 760),
  ]) {
    testWidgets(
      '${size.width.toInt()}×${size.height.toInt()}：展开和收起时每个图标中心坐标相同',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset(size.width - 200, 400));
        addTearDown(mouse.removePointer);
        await tester.pumpWidget(
          NavigationSidebarPreferenceScope(
            preference: NavigationSidebarPreference(null),
            child: StarBridgeApp(
              composition: AppComposition.forShellReview(
                windowChrome: InMemoryWindowChrome(),
                preferences: InMemoryAppPreferences(),
              ),
            ),
          ),
        );
        await _settle(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 500)),
        );
        await _settle(tester);

        final open = await _icons(tester);
        expect(open.keys, containsAll(['主舰队', '房间', '浮层', '组织 1']));
        final openRows = _organizationHeights(tester);
        _expectSameColumn(open);
        await tester.tap(find.byKey(const Key('navigation-collapse')));
        await mouse.moveTo(Offset(size.width - 200, 400));
        await _settle(tester);
        final rail = await _icons(tester);
        _expectSameColumn(rail);
        expect(
          _organizationHeights(tester),
          openRows,
          reason: '组织行在展开和收起状态下高度必须相同',
        );

        final table = StringBuffer('图标 | 展开中心 | 收起中心 | 差\n');
        final offsets = <String, Offset>{};
        for (final name in open.keys) {
          final a = open[name]!.center, b = rail[name]?.center;
          final d = b == null ? null : b - a;
          table.writeln(
            '$name | (${a.dx}, ${a.dy}) | '
            '${b == null ? '-' : '(${b.dx}, ${b.dy})'} | '
            '${d == null ? '缺' : '(${d.dx}, ${d.dy})'}',
          );
          if (d != null && d != Offset.zero) offsets[name] = d;
        }
        debugPrint(
          'icon-alignment ${size.width.toInt()}x${size.height.toInt()}\n$table',
        );
        expect(rail.keys.toSet(), open.keys.toSet());
        expect(offsets, isEmpty, reason: '有图标在两种状态间移动了');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
