// D584 (user): buttons must not move when selected. Every selectable control
// in the hall keeps its own size and position, and so do its
// neighbours, when the selection changes: selection only changes colours.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

Map<String, Rect> _rects(WidgetTester tester, Map<String, Finder> controls) => {
  for (final entry in controls.entries) entry.key: tester.getRect(entry.value),
};

/// Taps each control in turn and checks that it became selected (a missed
/// tap fails, review P2) and that no control in [controls] or [frames] (the
/// whole segmented controls) moved or changed size.
Future<void> _expectStable(
  WidgetTester tester,
  Map<String, Finder> controls, {
  required void Function(String name) expectSelected,
  Map<String, Finder> frames = const {},
  Iterable<String>? tapOrder,
}) async {
  final all = {...controls, ...frames};
  final before = _rects(tester, all);
  final order = [
    ...(tapOrder ?? controls.keys),
    (tapOrder ?? controls.keys).first,
  ];
  for (final name in order) {
    await tester.tap(controls[name]!);
    await tester.pumpAndSettle();
    expectSelected(name);
    expect(
      _rects(tester, all),
      before,
      reason: 'selecting "$name" moved or resized a control',
    );
  }
}

void _expectCategorySelected(WidgetTester tester, Finder control) {
  expect(tester.getSemantics(control), isSemantics(isSelected: true));
}

void _expectSegmentSelected(
  WidgetTester tester,
  Finder tappedLabel,
  Matcher expectedValue,
  InteractionSuite suite,
) {
  final group = find.ancestor(
    of: tappedLabel,
    matching: find.byWidgetPredicate((w) => w is StarBridgeSegmentedControl),
  );
  final control = tester.widget<StarBridgeSegmentedControl>(group);
  expect('${control.value}', expectedValue);

  final selectedLabel = tester.widget<Text>(tappedLabel).data;
  for (final segment in control.segments) {
    // Standard uses a sibling overlay. The suite track exposes each segment
    // via an outer semantics node that excludes the inner pressable.
    final accessibleSegment = find.descendant(
      of: group,
      matching: find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.excludeSemantics == (suite != InteractionSuite.standard) &&
            w.properties.label == segment.label,
      ),
    );
    expect(
      tester.getSemantics(accessibleSegment),
      isSemantics(
        label: segment.label,
        isSelected: segment.label == selectedLabel,
      ),
    );
  }
}

Future<void> _open(
  WidgetTester tester,
  Size size,
  InteractionSuite suite,
) async {
  sizeAchievementPageTest(tester, size);
  final account = ValueNotifier(achievementTestAccount(1));
  addTearDown(account.dispose);
  final fixture = achievementPageTestApp(
    account: account,
    catalog: achievementCatalog,
    port: PageTestRecords({
      'first-entry': DateTime.utc(2026, 9, 4),
      'contract-first': DateTime.utc(2026, 9, 5),
    }),
  ) as RepaintBoundary;
  final app = fixture.child! as MaterialApp;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: app.debugShowCheckedModeBanner,
      locale: app.locale,
      supportedLocales: app.supportedLocales,
      localizationsDelegates: app.localizationsDelegates,
      theme: app.theme,
      builder: (context, child) => app.builder!(
        context,
        StarBridgeInteractionConfiguration(suite: suite, child: child!),
      ),
      home: app.home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => WidgetController.hitTestWarningShouldBeFatal = true);
  tearDown(() => WidgetController.hitTestWarningShouldBeFatal = false);
  for (final suite in InteractionSuite.values) {
    group(suite.name, () => _selectionTests(suite));
  }
}

void _selectionTests(InteractionSuite suite) {
  testWidgets('hall filters and order do not move when selected', (
    tester,
  ) async {
    await _open(tester, const Size(2000, 1000), suite);
    final controls = {
      for (final label in ['全部', '进行中', '已收藏', '尚未收藏'])
        'filter-$label': find.descendant(
          of: find.byKey(const Key('achievement-hall-filter')),
          matching: find.text(label),
        ),
      for (final label in ['最近获得', '目录顺序', '稀有度'])
        'order-$label': find.descendant(
          of: find.byKey(const Key('achievement-hall-sort')),
          matching: find.text(label),
        ),
    };
    const orders = {'最近获得': 'recent', '目录顺序': 'catalog', '稀有度': 'rarity'};
    await _expectStable(
      tester,
      controls,
      frames: {'order': find.byKey(const Key('achievement-hall-sort'))},
      expectSelected: (name) {
        if (name.startsWith('filter-')) {
          const filters = {
            '全部': 'all',
            '进行中': 'progress',
            '已收藏': 'earned',
            '尚未收藏': 'locked',
          };
          _expectSegmentSelected(
            tester,
            controls[name]!,
            equals(filters[name.substring('filter-'.length)]),
            suite,
          );
        } else {
          _expectSegmentSelected(
            tester,
            controls[name]!,
            endsWith('.${orders[name.substring('order-'.length)]}'),
            suite,
          );
        }
      },
    );
    expect(find.byIcon(Icons.check), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow hall category tabs do not move when selected', (
    tester,
  ) async {
    await _open(tester, const Size(820, 1100), suite);
    final tabs = {
      for (final key in ['all', 'bridge:journey', 'bridge:contract'])
        key: find.byKey(Key('achievement-hall-group-$key')),
    };
    for (final tab in tabs.values) {
      expect(tab, findsOneWidget);
    }
    await _expectStable(
      tester,
      tabs,
      expectSelected: (name) => _expectCategorySelected(tester, tabs[name]!),
    );
    expect(tester.takeException(), isNull);
  });
}
