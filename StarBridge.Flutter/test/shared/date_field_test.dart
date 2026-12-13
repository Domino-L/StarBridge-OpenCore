// The client's own date picker (D546): one day or a run of days in the
// client dialog, used instead of the system calendar.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/shared/date_field.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

Finder _day(int y, int m, int d) =>
    find.byKey(ValueKey('date-picker-day:$y-$m-$d'));

StarBridgeActionButton _button(WidgetTester tester, Finder key) =>
    tester.widget(
      find.ancestor(of: key, matching: find.byType(StarBridgeActionButton)),
    );

bool _open(WidgetTester tester, int y, int m, int d) =>
    tester.widget<InkWell>(_day(y, m, d)).onTap != null;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<List<Object?>> _mount(
  WidgetTester tester,
  Future<Object?> Function(BuildContext) open,
) async {
  final results = <Object?>[];
  await tester.pumpWidget(
    scopedApp(
      Builder(
        builder: (context) => Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () async => results.add(await open(context)),
            child: const Text('open'),
          ),
        ),
      ),
      InteractionSuite.scan,
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.byKey(const Key('open')));
  expect(find.byKey(const Key('date-picker')), findsOneWidget);
  return results;
}

void main() {
  testWidgets('one day: opens on the initial month, keeps to the bounds', (
    tester,
  ) async {
    final results = await _mount(
      tester,
      (context) => showStarBridgeDatePicker(
        context,
        first: DateTime(2030, 1, 5),
        last: DateTime(2030, 2, 20),
        initial: DateTime(2030, 1, 10),
        title: '开始日期',
      ),
    );
    expect(find.text('开始日期'), findsOneWidget);
    expect(find.text('2030 年 1 月'), findsOneWidget);
    expect(_open(tester, 2030, 1, 4), isFalse);
    expect(_open(tester, 2030, 1, 5), isTrue);
    final back = find.byKey(const ValueKey('date-picker-month:-1'));
    expect(_button(tester, back).onActivate, isNull);

    await _tap(tester, find.byKey(const ValueKey('date-picker-month:1')));
    expect(find.text('2030 年 2 月'), findsOneWidget);
    expect(_open(tester, 2030, 2, 21), isFalse);
    final next = find.byKey(const ValueKey('date-picker-month:1'));
    expect(_button(tester, next).onActivate, isNull);

    await _tap(tester, _day(2030, 2, 14));
    expect(find.textContaining('2月14日'), findsOneWidget);
    await _tap(tester, find.byKey(const Key('date-picker-confirm')));
    expect(results, [DateTime(2030, 2, 14)]);
    expect(find.byKey(const Key('date-picker')), findsNothing);
  });

  testWidgets('years: a long span steps a year at a time, inside bounds', (
    tester,
  ) async {
    await _mount(
      tester,
      (context) => showStarBridgeDatePicker(
        context,
        first: DateTime(2024, 3, 1),
        last: DateTime(2026, 12, 31),
        initial: DateTime(2026, 12, 10),
      ),
    );
    final back = find.byKey(const ValueKey('date-picker-month:-12'));
    await _tap(tester, back);
    expect(find.text('2025 年 12 月'), findsOneWidget);
    await _tap(tester, back);
    expect(find.text('2024 年 12 月'), findsOneWidget);
    await _tap(tester, back);
    expect(find.text('2024 年 3 月'), findsOneWidget);
    expect(_button(tester, back).onActivate, isNull);
    await _tap(tester, find.byKey(const ValueKey('date-picker-month:12')));
    expect(find.text('2025 年 3 月'), findsOneWidget);
  });

  testWidgets('range: second tap ends it, days past the longest run grey', (
    tester,
  ) async {
    final results = await _mount(
      tester,
      (context) => showStarBridgeDateRangePicker(
        context,
        first: DateTime(2030, 1, 1),
        last: DateTime(2030, 12, 31),
        maxDays: 3,
      ),
    );
    final confirm = find.byKey(const Key('date-picker-confirm'));
    expect(_button(tester, confirm).onActivate, isNull);
    expect(find.text('最多 3 天'), findsOneWidget);

    await _tap(tester, _day(2030, 1, 10));
    expect(_open(tester, 2030, 1, 12), isTrue);
    expect(_open(tester, 2030, 1, 13), isFalse);
    // An earlier day restarts the run.
    expect(_open(tester, 2030, 1, 8), isTrue);
    await _tap(tester, _day(2030, 1, 12));
    expect(find.textContaining('共 3 天'), findsOneWidget);
    expect(_open(tester, 2030, 1, 20), isTrue);

    await _tap(tester, confirm);
    final range = results.single! as DateTimeRange;
    expect(range.start, DateTime(2030, 1, 10));
    expect(range.end, DateTime(2030, 1, 12));
  });

  testWidgets('range: a given end past the cap or the bounds is pulled back', (
    tester,
  ) async {
    for (final (last, max) in [
      (DateTime(2030, 12, 31), 31),
      (DateTime(2030, 1, 31), 60),
    ]) {
      final results = await _mount(
        tester,
        (context) => showStarBridgeDateRangePicker(
          context,
          first: DateTime(2030, 1, 1),
          last: last,
          maxDays: max,
          initial: DateTimeRange(
            start: DateTime(2030, 1, 1),
            end: DateTime(2030, 2, 1),
          ),
        ),
      );
      expect(find.textContaining('共 31 天'), findsOneWidget);
      await _tap(tester, find.byKey(const Key('date-picker-confirm')));
      final range = results.single! as DateTimeRange;
      expect(range.end, DateTime(2030, 1, 31));
    }
  });

  testWidgets('screen readers hear whole dates and month buttons', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _mount(
      tester,
      (context) => showStarBridgeDatePicker(
        context,
        first: DateTime(2030, 1, 1),
        last: DateTime(2030, 3, 31),
        initial: DateTime(2030, 1, 14),
      ),
    );
    expect(find.bySemanticsLabel('下个月'), findsOneWidget);
    expect(find.bySemanticsLabel('上个月'), findsOneWidget);
    expect(
      tester.getSemantics(_day(2030, 1, 14)),
      matchesSemantics(
        label: '2030年1月14日 周一',
        isSelected: true,
        hasSelectedState: true,
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        isFocusable: true,
        hasFocusAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('range: one tap and OK gives a single day; back gives null', (
    tester,
  ) async {
    var results = await _mount(
      tester,
      (context) => showStarBridgeDateRangePicker(
        context,
        first: DateTime(2030, 1, 1),
        last: DateTime(2030, 12, 31),
        maxDays: 31,
        initial: DateTimeRange(
          start: DateTime(2030, 3, 2),
          end: DateTime(2030, 3, 4),
        ),
      ),
    );
    expect(find.text('2030 年 3 月'), findsOneWidget);
    expect(find.textContaining('共 3 天'), findsOneWidget);
    await _tap(tester, _day(2030, 3, 20));
    await _tap(tester, find.byKey(const Key('date-picker-confirm')));
    final range = results.single! as DateTimeRange;
    expect(range.start, DateTime(2030, 3, 20));
    expect(range.end, DateTime(2030, 3, 20));

    results = await _mount(
      tester,
      (context) => showStarBridgeDatePicker(
        context,
        first: DateTime(2030, 1, 1),
        last: DateTime(2030, 1, 31),
      ),
    );
    await _tap(tester, find.text('返回'));
    expect(results, [null]);
  });
}
