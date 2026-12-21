import 'package:flutter/material.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/local_records_page.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_frame.dart';

import 'local_records_test_support.dart';

void main() {
  testWidgets('recording settings opens the data section', (tester) async {
    final port = FakeRecordsPort()
      ..projection = LocalRecordsSummary(LocalRecordsState.off, {});
    addTearDown(port.changes.close);
    final routes = <String>[];
    await tester.pumpWidget(
      recordsApp(
        Actions(
          actions: {
            OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
              onInvoke: (intent) {
                routes.add(intent.route);
                return null;
              },
            ),
          },
          child: LocalRecordsPage(
            port: port,
            sectionBuilder: ProfileShowcaseBand.new,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final link = find.text('去设置').first;
    await tester.ensureVisible(link);
    await tester.pumpAndSettle();
    await tester.tap(link);
    expect(routes, ['/settings/data']);
    expect(tester.takeException(), isNull);
  });
  testWidgets('shared date picker cancels and confirms the selected range', (
    tester,
  ) async {
    final port = FakeRecordsPort();
    addTearDown(port.changes.close);
    await tester.pumpWidget(
      recordsApp(
        LocalRecordsPage(port: port, sectionBuilder: ProfileShowcaseBand.new),
      ),
    );
    await tester.pumpAndSettle();
    final before = port.summaryRanges.length;
    await tester.ensureVisible(find.text('开始日期'));
    await tester.tap(find.text('开始日期'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('date-picker')), findsOneWidget);
    expect(find.text('开始日期'), findsNWidgets(2));
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    expect(port.summaryRanges, hasLength(before));
    final today = DateUtils.dateOnly(DateTime.now());
    final day = DateTime(today.year, today.month, today.day - 1);
    await tester.tap(find.text('开始日期'));
    await tester.pumpAndSettle();
    if (day.month != today.month) {
      await tester.tap(find.byKey(const ValueKey('date-picker-month:-1')));
      await tester.pumpAndSettle();
    }
    await tester.tap(
      find.byKey(
        ValueKey('date-picker-day:${day.year}-${day.month}-${day.day}'),
      ),
    );
    await tester.tap(find.byKey(const Key('date-picker-confirm')));
    await tester.pumpAndSettle();
    expect(port.summaryRanges.last!.start, day);
    expect(port.summaryRanges.last!.end, today);
    await tester.tap(find.textContaining('结束日期 ·'));
    await tester.pumpAndSettle();
    final earlier = DateTime(day.year, day.month, day.day - 1);
    if (earlier.month == today.month) {
      expect(
        tester
            .widget<InkWell>(
              find.byKey(
                ValueKey(
                  'date-picker-day:${earlier.year}-${earlier.month}-${earlier.day}',
                ),
              ),
            )
            .onTap,
        isNull,
      );
    }
    await tester.tap(find.byKey(const Key('date-picker-confirm')));
    await tester.pumpAndSettle();
    expect(port.summaryRanges.last!.start, day);
    expect(port.summaryRanges.last!.end, today);
  });

  testWidgets('date returned after an owner change is ignored', (tester) async {
    final port = FakeRecordsPort();
    addTearDown(port.changes.close);
    await tester.pumpWidget(
      recordsApp(
        LocalRecordsPage(port: port, sectionBuilder: ProfileShowcaseBand.new),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('开始日期'));
    await tester.tap(find.text('开始日期'));
    await tester.pumpAndSettle();
    port.generation++;
    final before = port.summaryRanges.length;
    await tester.tap(find.byKey(const Key('date-picker-confirm')));
    await tester.pumpAndSettle();
    expect(port.summaryRanges, hasLength(before));
    expect(port.summaryRanges.last, isNull);
  });

  testWidgets('Local detailed records shows a pause instead of summary data', (
    tester,
  ) async {
    final port = FakeRecordsPort()
      ..projection = LocalRecordsSummary(
        LocalRecordsState.confirmationRequired,
        summaryWire(),
      );
    addTearDown(port.changes.close);
    await tester.pumpWidget(
      recordsApp(
        LocalRecordsPage(port: port, sectionBuilder: ProfileShowcaseBand.new),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本机详细记录已暂停。请重新确认是否开启。'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);
    expect(find.text('42'), findsNothing);
    expect(find.text('从游戏日志补录'), findsNothing);
  });

  for (final width in [360.0, 1100.0]) {
    for (final (state, available) in [
      (LocalRecordsState.off, false),
      (LocalRecordsState.empty, true),
      (LocalRecordsState.ok, true),
      (LocalRecordsState.ok, false),
    ]) {
      testWidgets('${state.name}, daily=$available at ${width.toInt()}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        final port = FakeRecordsPort()
          ..projection = LocalRecordsSummary(
            state,
            summaryWire(playtimeAvailable: available),
          );
        addTearDown(port.changes.close);
        await tester.pumpWidget(
          recordsApp(
            LocalRecordsPage(
              port: port,
              sectionBuilder: ProfileShowcaseBand.new,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('我的记录'), findsOneWidget);
        expect(find.byKey(const Key('local-records-scroll')), findsOneWidget);
        expect(find.byKey(const Key('local-records-embedded')), findsNothing);
        expect(find.text('其他记录'), findsNothing);
        if (state == LocalRecordsState.ok) {
          expect(find.text('本月概况'), findsOneWidget);
          expect(find.text('42'), findsOneWidget);
          expect(find.text('去过的地点'), findsNothing);
          expect(find.textContaining('（估算）'), findsNWidgets(2));
          expect(find.text('按现有机库推算'), findsOneWidget);
          expect(find.textContaining('Cutlass Black'), findsOneWidget);
          expect(find.textContaining('Aurora MR'), findsOneWidget);
          expect(find.text('Prospector · 12 次'), findsOneWidget);
          expect(
            find.byKey(const Key('local-records-day-bars')),
            available ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('游戏时长记录已关闭，按天的游玩时长不会记录'),
            available ? findsNothing : findsOneWidget,
          );
          expect(find.text('去设置'), available ? findsNothing : findsOneWidget);
        } else {
          expect(find.text('游玩时长'), findsNothing);
          expect(find.text('42'), findsNothing);
          expect(find.textContaining('估算'), findsNothing);
          expect(
            find.text(state == LocalRecordsState.off ? '本机详细记录已关闭' : '还没有记录'),
            findsOneWidget,
          );
        }
        expect(
          find.text('从游戏日志补录'),
          state == LocalRecordsState.off ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('empty page starts import, shows progress, and cancels', (
    tester,
  ) async {
    final port = FakeRecordsPort()
      ..projection = const LocalRecordsSummary(LocalRecordsState.empty);
    addTearDown(port.changes.close);
    await tester.pumpWidget(
      recordsApp(
        LocalRecordsPage(port: port, sectionBuilder: ProfileShowcaseBand.new),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('从游戏日志补录'));
    await tester.pumpAndSettle();
    expect(find.text('已处理 12 / 40 个文件'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      closeTo(0.3, 0.001),
    );
    await tester.tap(find.text('取消补录'));
    await tester.pumpAndSettle();
    expect(port.imports, [
      LocalRecordsImportAction.start,
      LocalRecordsImportAction.cancel,
    ]);
    expect(find.text('从游戏日志补录'), findsOneWidget);
  });
}
