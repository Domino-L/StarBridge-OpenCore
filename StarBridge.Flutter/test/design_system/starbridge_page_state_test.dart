import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction/interaction_batch3i_test.dart' show scopedApp;

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('${suite.name}: failed shows the reason and retries', (
      t,
    ) async {
      final sources = <InteractionSource>[];
      await t.pumpWidget(
        scopedApp(
          StarBridgePageState.failed(
            body: '市场服务暂时没有响应。',
            note: '上次成功 08:00 · 正在自动重试',
            onAction: sources.add,
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('暂时无法读取'), findsOneWidget);
      expect(find.text('市场服务暂时没有响应。'), findsOneWidget);
      expect(find.text('上次成功 08:00 · 正在自动重试'), findsOneWidget);
      await t.tap(find.byKey(const Key('page-state-failed-action')));
      await t.pumpAndSettle();
      expect(sources, hasLength(1));
    });

    testWidgets('${suite.name}: signed out defaults to sign-in copy', (
      t,
    ) async {
      var opened = 0;
      await t.pumpWidget(
        scopedApp(
          StarBridgePageState.signedOut(onAction: (_) => opened++),
          suite,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('登录后可用'), findsOneWidget);
      await t.tap(find.byKey(const Key('page-state-signedOut-action')));
      await t.pumpAndSettle();
      expect(opened, 1);
    });

    testWidgets('${suite.name}: inline empty keeps both actions', (t) async {
      await t.pumpWidget(
        scopedApp(
          StarBridgePageState.empty(
            title: '暂无通知',
            actionLabel: '搜索玩家',
            onAction: (_) {},
            secondaryLabel: '查看全部',
            onSecondary: (_) {},
            size: StarBridgePageStateSize.inline,
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      expect(find.byKey(const Key('page-state-empty-action')), findsOneWidget);
      expect(
        find.byKey(const Key('page-state-empty-secondary')),
        findsOneWidget,
      );
    });

    testWidgets('${suite.name}: narrow inline state puts actions under text', (
      t,
    ) async {
      await t.pumpWidget(
        scopedApp(
          SizedBox(
            width: 320,
            child: StarBridgePageState.failed(
              body: '通知服务暂时没有响应，请稍后再试。',
              onAction: (_) {},
              size: StarBridgePageStateSize.inline,
            ),
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      final action = t.getRect(
        find.byKey(const Key('page-state-failed-action')),
      );
      final words = t.getRect(find.textContaining('通知服务'));
      expect(action.top, greaterThanOrEqualTo(words.bottom));
      expect(t.takeException(), isNull);
    });

    testWidgets('${suite.name}: inline empty has no card and no button', (
      t,
    ) async {
      await t.pumpWidget(
        scopedApp(
          const StarBridgePageState.empty(
            title: '暂无消息',
            size: StarBridgePageStateSize.inline,
          ),
          suite,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('暂无消息'), findsOneWidget);
      expect(find.byKey(const Key('page-state-empty-action')), findsNothing);
    });
  }

  for (final size in StarBridgePageStateSize.values) {
    Future<List<Rect>> show(
      WidgetTester t,
      void Function() onTap, {
      Widget? extra,
      String? reason,
    }) async {
      await t.pumpWidget(
        scopedApp(
          StarBridgePageState.empty(
            title: '还没有记录',
            actionLabel: '补录',
            onAction: (_) => onTap(),
            secondaryLabel: '清除筛选',
            onSecondary: (_) {},
            extra: extra,
            actionDisabledReason: reason,
            size: size,
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pumpAndSettle();
      return [
        t.getRect(find.text('还没有记录')),
        t.getRect(find.byKey(const Key('page-state-empty-action'))),
        t.getRect(find.byKey(const Key('page-state-empty-secondary'))),
      ];
    }

    testWidgets('${size.name}: extra adds one control and nothing by default', (
      t,
    ) async {
      final plain = await show(t, () {});
      final state = find.byType(StarBridgePageState);
      Finder inState(Type type) =>
          find.descendant(of: state, matching: find.byType(type));
      expect(t.widgetList<Wrap>(inState(Wrap)).single.children, hasLength(2));
      expect(inState(Tooltip), findsNothing);

      await show(t, () {}, extra: const Text('更多'));
      expect(
        find.descendant(of: state, matching: find.text('更多')),
        findsOneWidget,
      );
      expect(t.widgetList<Wrap>(inState(Wrap)).single.children, hasLength(3));
      expect(await show(t, () {}), plain);
    });

    testWidgets('${size.name}: a greyed action keeps its place and says why', (
      t,
    ) async {
      var taps = 0;
      final plain = await show(t, () => taps++);
      final action = find.byKey(const Key('page-state-empty-action'));
      await t.tap(action);
      await t.pumpAndSettle();
      expect(taps, 1);

      expect(await show(t, () => taps++, reason: '正在读取…'), plain);
      await t.tap(action, warnIfMissed: false);
      await t.pumpAndSettle();
      expect(taps, 1);
      expect(
        find.ancestor(of: action, matching: find.byTooltip('正在读取…')),
        findsOneWidget,
      );
    });
  }

  // The home cards scale the state in a FittedBox, which gives it no height.
  for (final size in StarBridgePageStateSize.values) {
    testWidgets('${size.name}: without a height the actions follow the text', (
      t,
    ) async {
      await t.pumpWidget(
        scopedApp(
          Center(
            child: FittedBox(
              child: SizedBox(
                width: 440,
                child: StarBridgePageState.empty(
                  title: '还没有记录',
                  actionLabel: '补录',
                  onAction: (_) {},
                  secondaryLabel: '清除筛选',
                  onSecondary: (_) {},
                  extra: TextButton(onPressed: () {}, child: const Text('更多')),
                  size: size,
                ),
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final words = t.getRect(find.text('还没有记录'));
      for (final action in [
        find.byKey(const Key('page-state-empty-action')),
        find.byKey(const Key('page-state-empty-secondary')),
        find.widgetWithText(TextButton, '更多'),
      ]) {
        expect(action, findsOneWidget);
        expect(t.getRect(action).top - words.bottom, inInclusiveRange(0, 60));
      }
    });
  }

  testWidgets('loading breathes, and holds still under reduced motion', (
    t,
  ) async {
    await t.pumpWidget(
      scopedApp(const StarBridgePageState.loading(), InteractionSuite.standard),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(t.hasRunningAnimations, isTrue);
    expect(find.bySemanticsLabel('正在读取…'), findsOneWidget);

    await t.pumpWidget(
      scopedApp(
        const StarBridgePageState.loading(),
        InteractionSuite.standard,
        reduce: true,
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('loading holds still when the system disables animations', (
    t,
  ) async {
    await t.pumpWidget(
      scopedApp(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: const StarBridgePageState.loading(),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    expect(t.hasRunningAnimations, isFalse);
  });
}
