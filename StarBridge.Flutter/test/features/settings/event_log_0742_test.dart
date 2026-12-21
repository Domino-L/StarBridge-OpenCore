import 'package:flutter/material.dart' hide LocalHistoryEntry;
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_pagination_bar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/game_log/contract_history_details.dart';
import 'package:starbridge_flutter/features/game_log/contract_records.dart';
import 'package:starbridge_flutter/features/notifications/notification_time.dart';
import 'package:starbridge_flutter/features/settings/local_event_clear.dart';
import 'package:starbridge_flutter/features/settings/local_event_history.dart';
import 'package:starbridge_flutter/features/settings/local_event_history_dialog.dart';
import 'package:starbridge_flutter/features/settings/local_event_presentation.dart';

import 'event_log_0742_fixtures.dart';

void main() {
  _sharingDetailCases();
  const cn = Locale('zh', 'CN'), tw = Locale('zh', 'TW'), en = Locale('en');
  for (final (raw, locale, expected) in [
    (rawMission, cn, '量子信标'),
    (rawMission, tw, '量子信標'),
    (rawMission, en, 'Quantum beacon'),
    ('microTech', cn, '微科星'),
    ('MISSION_Unknown_Place_123', en, 'Unknown Place'),
    ('Location_Unknown_Place_123', tw, '未命名地點'),
    ('MISSION_QT_Quantum_Beacon', cn, '量子信标'),
  ]) {
    test(
      'readable name $raw $locale',
      () => expect(readableEventName(raw, locale), expected),
    );
  }
  for (final locale in [cn, tw, en]) {
    test('absolute event time $locale', () {
      final now = DateTime(2026, 12, 11);
      expect(
        eventTimeText(locale, DateTime(2026, 12, 2, 19, 11, 25), now),
        locale == en ? 'Dec 2, 19:11:25' : '12月2日 19:11:25',
      );
      expect(
        eventTimeText(locale, DateTime(2025, 12, 2, 19, 11, 25), now),
        locale == en ? 'Dec 2, 2025, 19:11:25' : '2025年12月2日 19:11:25',
      );
    });
    test('legacy display normalization $locale', () {
      final title = eventDisplayText('检测到 Star Citizen 启动', locale);
      expect(
        title,
        locale == en
            ? 'Star Citizen started'
            : locale == tw
            ? '偵測到星際公民啟動'
            : '检测到星际公民启动',
      );
      expect(
        eventDisplayText('微科星 (microTech)', locale),
        locale == en ? '微科星 (microTech)' : '微科星',
      );
      expect(eventDisplayText('原始地点标识：$rawMission', locale), isEmpty);
      expect(
        eventDisplayText('目标：$rawMission', locale),
        isNot(contains(rawMission)),
      );
    });
  }
  test('duplicates use stored second, category and title; different actions survive', () {
    final groups = collapseEventRows(eventSamples);
    expect(groups.length, eventSamples.length - 1);
    expect(groups.singleWhere((g) => g.$2 == 2).$1.id, 'route-1');
    final other = eventRow('other', eventSamples[2].title);
    final later = eventRow(
      'location',
      eventSamples[2].title,
      at: eventAt.add(const Duration(seconds: 1)),
    );
    expect(collapseEventRows([eventSamples[2], other, later]), hasLength(3));
  });
  test('contract summary needs a visible acceptance and no recorded end', () {
    final acceptance = ContractLogRecord(
      kind: 'ContractOwnAccepted',
      createdAt: eventAt,
      count: 1,
      displayName: '队友',
      contractTitle: contractSample.contractTitle,
    );
    final entry = eventRow(
      'contract',
      '接受合约：战斗挑战 - 场景 1',
      type: 'ContractAccepted',
    );
    expect(
      currentContractSummary([entry], [acceptance]),
      contractSample.contractTitle,
    );
    expect(
      currentContractSummary([entry], [contractSample, acceptance]),
      isNull,
    );
    expect(currentContractSummary([], [acceptance]), isNull);
    expect(currentContractSummary([entry], []), isNull);
  });
  test('contract details keep joined timing and previous best only on the matching row', () {
    final entry = eventSamples.singleWhere((e) => e.id == 'contract');
    for (final locale in [cn, tw, en]) {
      final detail = contractEventDetail(entry, [
        contractSample,
      ], AppStrings.resolve(locale));
      expect(
        detail,
        contains(
          locale == en
              ? 'since you joined'
              : locale == tw
              ? '從你加入算'
              : '从你加入算',
        ),
      );
      expect(detail, contains(locale == en ? 'previous best' : '原最快'));
      expect(
        contractEventDetail(eventSamples.first, [
          contractSample,
        ], AppStrings.resolve(locale)),
        isEmpty,
      );
    }
  });
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    test('semantic category colors $mode', () {
      final t = StyleRegistry()
          .resolve(AppPreferences.defaults.designStyleId, mode)
          .tokens;
      for (final (category, color) in [
        ('session', t.colors.success),
        ('identity', t.domainColors.recon.foreground),
        ('server', t.domainColors.recon.foreground),
        ('ship', t.domainColors.ship.foreground),
        ('location', t.colors.warning),
        ('life', t.colors.danger),
        ('contract', t.domainColors.logistics.foreground),
        ('other', t.colors.textSecondary),
      ]) {
        expect(localEventCategoryColor(t, category), color);
      }
    });
  }
  testWidgets(
    'readable row, raw tooltip, duplicate badge and title hierarchy',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = LocalHistoryController(EventSamplePort());
      await tester.pumpWidget(
        eventLogApp(
          SingleChildScrollView(
            child: LocalEventHistoryDialog(
              controller: controller,
              embedded: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final title = tester.widget<SelectableText>(
        _selectable('本地玩家 设置导航目标：量子信标'),
      );
      final detail = tester.widget<SelectableText>(_selectable('当前位置已确认'));
      expect(
        title.style!.fontSize!,
        greaterThanOrEqualTo(detail.style!.fontSize!),
      );
      expect(title.style!.fontWeight, FontWeight.w600);
      expect(find.textContaining(rawMission), findsNothing);
      expect(find.textContaining('(microTech)'), findsNothing);
      expect(find.textContaining('原始地点标识'), findsNothing);
      expect(find.textContaining('×2'), findsOneWidget);
      expect(
        tester
            .widgetList<StarBridgeTooltip>(find.byType(StarBridgeTooltip))
            .any((t) => t.message.contains(rawMission)),
        isTrue,
      );
      final bar = tester.widget<StarBridgePaginationBar>(
        find.byType(StarBridgePaginationBar),
      );
      expect(bar.namespace, 'history');
      expect(bar.page, 1);
      expect(bar.totalPages, 6);
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const Key('history-previous-page')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('history-next-page')))
            .onPressed,
        isNotNull,
      );
      for (var i = 0; i < 5; i++) {
        await controller.next();
      }
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('history-next-page')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<OutlinedButton>(
              find.byKey(const Key('history-previous-page')),
            )
            .onPressed,
        isNotNull,
      );
      for (final key in [
        'history-refresh',
        'history-export',
        'history-clear',
      ]) {
        expect(find.byKey(Key(key)), findsOneWidget);
        expect(tester.widget<OutlinedButton>(find.byKey(Key(key))), isNotNull);
      }
      final clear = tester
          .widgetList<StarBridgeActionButton>(
            find.byType(StarBridgeActionButton),
          )
          .singleWhere((b) => b.controlKey == const Key('history-clear'));
      expect(clear.kind, StarBridgeActionKind.secondary);
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'grouped categories and clear keep the footer result after refresh',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = LocalHistoryController(EventSamplePort(total: 1));
      final clear = _Clear();
      try {
        await tester.pumpWidget(
          eventLogApp(
            SingleChildScrollView(
              child: LocalEventHistoryDialog(
                controller: controller,
                embedded: true,
                inGroup: true,
                clearPort: clear,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final categories = find.byKey(const Key('history-category'));
        expect(
          tester.widget(categories),
          isA<StarBridgeSegmentedControl<String>>(),
        );
        await tester.tap(
          find.descendant(of: categories, matching: find.text('合约')),
        );
        await tester.pumpAndSettle();
        expect(controller.value.category, 'contract');
        await tester.tap(find.byKey(const Key('history-clear')));
        await tester.pumpAndSettle();
        expect(clear.calls, 0);
        await tester.tap(find.byKey(const Key('history-clear-confirm')));
        await tester.pumpAndSettle();
        expect(clear.calls, 1);
        expect(controller.value.category, 'contract');
        final result = find.descendant(
          of: find.byKey(const Key('history-footer')),
          matching: find.byKey(const Key('history-clear-result')),
        );
        expect(tester.widget<Text>(result).data, '已清空本地事件记录');
        final beforeRefresh = controller.value.page;
        await tester.tap(find.byKey(const Key('history-refresh')));
        await tester.pumpAndSettle();
        expect(controller.value.page, isNot(same(beforeRefresh)));
        expect(controller.value.failure, isNull);
        expect(clear.calls, 1);
        expect(tester.widget<Text>(result).data, '已清空本地事件记录');
        expect(controller.value.category, 'contract');
      } finally {
        await tester.pumpWidget(const SizedBox());
        controller.dispose();
      }
    },
  );
  testWidgets('range, page and page count agree with total and page size', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = LocalHistoryController(EventSamplePort(total: 263));
    await tester.pumpWidget(
      eventLogApp(
        SingleChildScrollView(
          child: LocalEventHistoryDialog(
            controller: controller,
            embedded: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final page = controller.value.page!;
    expect(page.pageSize, 50);
    expect(page.entries, hasLength(50));
    expect(find.text('1–50 / 263'), findsOneWidget);
    expect(find.text('第 1 / 6 页'), findsOneWidget);
    for (var i = 0; i < 5; i++) {
      await controller.next();
    }
    await tester.pumpAndSettle();
    expect(controller.value.page!.entries, hasLength(13));
    expect(find.text('251–263 / 263'), findsOneWidget);
    expect(find.text('第 6 / 6 页'), findsOneWidget);
    // Embedded: no nested scroll box, every row of the page is laid out.
    final list = tester.widget<ListView>(
      find.descendant(
        of: find.byType(LocalEventHistoryDialog),
        matching: find.byType(ListView),
      ),
    );
    expect(list.shrinkWrap, isTrue);
    expect(list.physics, isA<NeverScrollableScrollPhysics>());
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
  testWidgets('contract reader supplies detail without a second card', (
    tester,
  ) async {
    await tester.pumpWidget(
      eventLogApp(
        ContractHistoryDetails(
          port: ContractSamplePort(),
          builder: (rows) => Text('${rows.length}'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    expect(find.byKey(const Key('game-log-contract-records')), findsNothing);
    expect(find.byType(ListTile), findsNothing);
  });
}

void _sharingDetailCases() {
  test('shared member detail belongs to its acceptance, not another run', () {
    final acceptedAt = eventAt.subtract(const Duration(minutes: 5));
    final acceptance = ContractLogRecord(
      kind: 'ContractOwnAccepted',
      createdAt: acceptedAt,
      count: 1,
      displayName: '一名队友',
      contractTitle: '护航',
    );
    final shared = ContractLogRecord(
      kind: 'ContractShareAccepted',
      createdAt: eventAt,
      count: 3,
      displayName: '合成队友',
      contractTitle: '护航',
    );
    final entry = eventRow(
      'contract',
      '接受合约：护航',
      at: acceptedAt,
      type: 'ContractAccepted',
    );
    for (final locale in [
      const Locale('zh', 'CN'),
      const Locale('zh', 'TW'),
      const Locale('en'),
    ]) {
      final detail = contractEventDetail(entry, [
        acceptance,
        shared,
      ], AppStrings.resolve(locale));
      // Count 3 reads as "name + 2 others" in en, "等 3 人" in zh.
      expect(detail, matches(RegExp('[23]')));
      expect(detail, contains('合成队友'));
      expect(
        contractEventDetail(entry, [acceptance], AppStrings.resolve(locale)),
        isEmpty,
      );
      final later = ContractLogRecord(
        kind: 'ContractOwnAccepted',
        createdAt: eventAt.subtract(const Duration(minutes: 1)),
        count: 1,
        displayName: '一名队友',
        contractTitle: '护航',
      );
      expect(
        contractEventDetail(entry, [
          acceptance,
          later,
          shared,
        ], AppStrings.resolve(locale)),
        isEmpty,
      );
    }
  });
}

Finder _selectable(String text) => find.byWidgetPredicate(
  (widget) => widget is SelectableText && widget.data == text,
);

final class _Clear implements LocalEventClearPort {
  int calls = 0;
  @override
  Future<String> clear() async {
    calls++;
    return 'cleared';
  }

  @override
  void cancel() {}
}
