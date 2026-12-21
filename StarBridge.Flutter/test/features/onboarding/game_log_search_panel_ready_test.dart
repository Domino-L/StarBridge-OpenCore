import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/account/account_header_strip.dart';
import 'package:starbridge_flutter/features/onboarding/game_log_search_panel.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_models.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

// Merge-line notes t22/t38/t37 (0.7.4.2).
void main() {
  final copy = OnboardingCopy(const Locale('zh', 'CN'));
  const found = [OnboardingLogCandidate(r'C:\Games\LIVE\Game.log', 'LIVE')];

  Future<void> pumpPanel(
    WidgetTester tester, {
    required bool logReady,
    List<OnboardingLogCandidate>? candidates = found,
  }) async {
    Future<void> none() async {}
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: GameLogSearchPanel(
            copy: copy,
            candidates: candidates,
            busy: false,
            enabled: true,
            logReady: logReady,
            onSelect: (_) async {},
            onManual: none,
            onSearch: none,
            manualKey: const Key('manual'),
            searchKey: const Key('search'),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a chosen log is stated once; found logs are offered as a switch',
    (tester) async {
      await pumpPanel(tester, logReady: true);
      expect(find.text(copy.text('logReady')), findsOneWidget);
      expect(find.text(copy.text('logSearch.found')), findsNothing);
      expect(find.text(copy.text('logSearch.foundOthers')), findsOneWidget);
      expect(find.text(copy.text('logSearch.switch')), findsOneWidget);
      expect(find.text(copy.text('logSearch.use')), findsNothing);
    },
  );

  testWidgets('a chosen log with no new search shows only that it is chosen', (
    tester,
  ) async {
    await pumpPanel(tester, logReady: true, candidates: null);
    expect(find.text(copy.text('logReady')), findsOneWidget);
    expect(find.text(copy.text('logSearch.foundOthers')), findsNothing);
  });

  testWidgets('nothing chosen yet keeps the found / use wording', (
    tester,
  ) async {
    await pumpPanel(tester, logReady: false);
    expect(find.text(copy.text('logSearch.found')), findsOneWidget);
    expect(find.text(copy.text('logSearch.use')), findsOneWidget);
    expect(find.text(copy.text('logReady')), findsNothing);
  });

  testWidgets(
    'a clickable header cell shows the focus ring only for keyboard',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: Center(
              child: AccountHeaderCell(
                key: const Key('cell'),
                label: '游戏日志',
                value: '请确认呼号',
                color: Colors.amber,
                onTap: () => taps++,
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      BoxDecoration? ring() {
        final box = tester.widget<Container>(
          find
              .descendant(
                of: find.byKey(const Key('cell')),
                matching: find.byType(Container),
              )
              .first,
        );
        return box.foregroundDecoration as BoxDecoration?;
      }

      await tester.tap(find.byKey(const Key('cell')));
      await tester.pump();
      expect(taps, 1);
      expect(ring(), isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final context = tester.element(find.byKey(const Key('cell')));
      final border = ring()?.border as Border?;
      expect(border?.top.color, context.tokens.colors.focusRing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(taps, 2);
    },
  );
}
