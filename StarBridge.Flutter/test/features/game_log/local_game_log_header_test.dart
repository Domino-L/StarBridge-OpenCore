import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_header_strip.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/game_log/game_log_header_cells.dart';
import 'package:starbridge_flutter/features/game_log/game_session_overview.dart';
import 'package:starbridge_flutter/features/game_log/local_game_log_setup_panel.dart';

import '../gameplay_time/gameplay_time_test.dart' as support;
import 'game_log_test.dart' show Harness;

void main() {
  for (final scenario in [
    (
      local: true,
      confirmed: false,
      enabled: true,
      path: null,
      label: '已选择，开游戏后自动识别呼号',
      known: false,
    ),
    (
      local: true,
      confirmed: true,
      enabled: true,
      path: null,
      label: 'PTU 已连接',
      known: true,
    ),
    (
      local: true,
      confirmed: false,
      enabled: false,
      path: null,
      label: '未选择',
      known: false,
    ),
    (
      local: false,
      confirmed: null,
      enabled: true,
      path: 'C:/synthetic/Game.log',
      label: 'PTU 已连接',
      known: true,
    ),
    (
      local: false,
      confirmed: null,
      enabled: true,
      path: null,
      label: '未选择',
      known: false,
    ),
    (
      local: false,
      confirmed: null,
      enabled: false,
      path: null,
      label: '已停止',
      known: false,
    ),
  ]) {
    testWidgets('header and version reflect $scenario', (tester) async {
      final h = Harness()
        ..includeLocalIdentityConfirmed = scenario.local
        ..localIdentityConfirmed = scenario.confirmed
        ..enabled = scenario.enabled
        ..path = scenario.path
        ..channel = 'PTU'
        ..state = scenario.local && !scenario.enabled
            ? 'notSelected'
            : 'waiting';
      if (scenario.local) {
        h.account.value = h.account.value.copyWith(
          sessionState: AccountSessionState.signedOut,
        );
      }
      await tester.pump();
      await tester.pumpWidget(
        support.app(
          SingleChildScrollView(
            child: Column(
              children: [
                GameLogHeaderCell.log(controller: h.controller),
                GameSessionOverview(controller: h.controller),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(h.controller.value.error, isNull);
      expect(h.controller.value.localIdentityConfirmed, scenario.confirmed);
      expect(find.text(scenario.label), findsOneWidget);
      if (scenario.local && scenario.enabled && scenario.confirmed == false) {
        final cell = tester.widget<AccountHeaderCell>(
          find.byKey(const Key('account-header-log')),
        );
        expect(
          cell.color,
          tester
              .element(find.byType(GameLogHeaderCell))
              .tokens
              .colors
              .textSecondary,
        );
      }
      expect(
        find.text('等待版本信息'),
        scenario.known ? findsNothing : findsOneWidget,
      );
      if (scenario.known) expect(find.textContaining('PTU'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const Key('account-header-log')),
          matching: find.byType(InkWell),
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await h.close(tester);
    });
  }

  for (final condition in ['stopped', 'error', 'mismatch']) {
    testWidgets('$condition takes priority over pending identity', (
      tester,
    ) async {
      final h = Harness()
        ..includeLocalIdentityConfirmed = true
        ..localIdentityConfirmed = false
        ..enabled = condition != 'stopped'
        ..state = 'waiting'
        ..match = condition == 'mismatch' ? 'mismatch' : 'unknown';
      await tester.pump();
      if (condition == 'error') {
        h.error = 'gameLog.storage';
        final read = h.controller.run();
        await tester.pump();
        await read;
      }
      var tapped = false;
      await tester.pumpWidget(
        support.app(
          GameLogHeaderCell.log(
            controller: h.controller,
            onPendingIdentity: () => tapped = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(condition == 'stopped' ? '已停止' : '需要处理'),
        findsOneWidget,
      );
      expect(find.byType(InkWell), findsNothing);
      expect(tapped, isFalse);
      await tester.pumpWidget(const SizedBox());
      await h.close(tester);
    });
  }

  for (final invalid in <Object?>[null, 'true', 1]) {
    testWidgets('local confirmation rejects $invalid', (tester) async {
      final h = Harness()
        ..includeLocalIdentityConfirmed = true
        ..localIdentityConfirmed = invalid;
      await tester.pump();
      expect(h.controller.value.error, 'unavailable');
      await h.close(tester);
    });
  }

  for (final blocked in [null, 'handleChanged', 'confirmRequired']) {
    testWidgets(
      'pending header scrolls to the local confirmation panel: $blocked',
      (tester) async {
        final h = Harness()
          ..includeLocalIdentityConfirmed = true
          ..localIdentityConfirmed = false
          ..localIdentityBlocked = blocked
          ..enabled = true
          ..state = 'waiting';
        h.account.value = h.account.value.copyWith(
          sessionState: AccountSessionState.signedOut,
        );
        await tester.pump();
        final target = GlobalKey();
        final scroll = ScrollController();
        await tester.pumpWidget(
          support.app(
            SizedBox(
              height: 500,
              child: SingleChildScrollView(
                controller: scroll,
                child: Column(
                  children: [
                    GameLogHeaderCell.log(
                      controller: h.controller,
                      onPendingIdentity: () => Scrollable.ensureVisible(
                        target.currentContext!,
                        duration: const Duration(milliseconds: 250),
                      ),
                    ),
                    const SizedBox(height: 1200),
                    LocalGameLogSetupPanel(key: target, session: h.session),
                    const SizedBox(height: 600),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(h.controller.value.localIdentityBlocked, blocked);
        expect(scroll.offset, 0);
        final label = blocked == 'handleChanged'
            ? '呼号有变化，点击确认'
            : blocked == 'confirmRequired'
            ? '请确认呼号'
            : '已选择，开游戏后自动识别呼号';
        final cell = tester.widget<AccountHeaderCell>(
          find.byKey(const Key('account-header-log')),
        );
        final colors = tester
            .element(find.byType(GameLogHeaderCell))
            .tokens
            .colors;
        expect(
          cell.color,
          blocked != null ? colors.warning : colors.textSecondary,
        );
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(0));
        final top = tester.getTopLeft(find.byKey(target)).dy;
        expect(top, greaterThanOrEqualTo(0));
        expect(
          top,
          lessThan(
            tester.view.physicalSize.height / tester.view.devicePixelRatio,
          ),
        );
        await tester.pumpWidget(const SizedBox());
        scroll.dispose();
        await h.close(tester);
      },
    );
  }

  for (final invalid in <Object?>[
    null,
    'other',
    true,
    1,
    ['handleChanged'],
    {'reason': 'handleChanged'},
  ]) {
    testWidgets('unknown blocked reason becomes null: $invalid', (
      tester,
    ) async {
      final h = Harness()
        ..includeLocalIdentityConfirmed = true
        ..localIdentityConfirmed = false
        ..localIdentityBlocked = invalid
        ..enabled = true
        ..state = 'waiting';
      await tester.pump();
      expect(h.controller.value.error, isNull);
      expect(h.controller.value.localIdentityBlocked, isNull);
      await tester.pumpWidget(
        support.app(GameLogHeaderCell.log(controller: h.controller)),
      );
      await tester.pumpAndSettle();
      expect(find.text('已选择，开游戏后自动识别呼号'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await h.close(tester);
    });
  }

  testWidgets('confirmed header hides a stale blocked reason', (tester) async {
    final h = Harness()
      ..includeLocalIdentityConfirmed = true
      ..localIdentityConfirmed = true
      ..localIdentityBlocked = 'handleChanged'
      ..enabled = true
      ..state = 'waiting';
    await tester.pump();
    await tester.pumpWidget(
      support.app(GameLogHeaderCell.log(controller: h.controller)),
    );
    await tester.pumpAndSettle();
    expect(find.text('LIVE 已连接'), findsOneWidget);
    expect(find.text('呼号有变化，点击确认'), findsNothing);
    expect(find.text('已选择，开游戏后自动识别呼号'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await h.close(tester);
  });
}
