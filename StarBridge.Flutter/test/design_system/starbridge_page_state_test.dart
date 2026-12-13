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
