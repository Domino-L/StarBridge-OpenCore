import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

/// One of the cards is only listed while game telemetry is on.
class _TelemetryOn implements GameTelemetryPort {
  @override
  final ValueNotifier<GameTelemetryState> state = ValueNotifier(
    const GameTelemetryState(gameTelemetryKnownOn: true),
  );

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Everything on the page that can be read: drawn text, tooltips and what a
/// screen reader gets.
Set<String> _readable(WidgetTester tester) {
  final words = <String>{};
  for (final widget in tester.allWidgets) {
    if (widget is RichText) words.add(widget.text.toPlainText());
    if (widget is EditableText) words.add(widget.controller.text);
    if (widget is Tooltip) words.add(widget.message ?? '');
  }
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    words.addAll([data.label, data.value, data.hint, data.tooltip]);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return words..remove('');
}

/// User, D1903 and 12-23: a hidden achievement gives no clue until it is earned.
void main() {
  final hidden = [
    for (final d in achievementCatalog)
      if (d.hidden && d.source == AchievementSource.bridge) d,
  ];

  test('the pearl and the four hidden adventures are covered', () {
    expect(
      hidden.map((d) => d.id),
      containsAll([
        'collection-irradiated-pearl',
        'journey-fatal-collision',
        'journey-narrow-escape',
        'journey-last-drink',
        'journey-first-death',
        'collection-mind-mushrooms',
        'collection-botanist',
      ]),
    );
  });

  for (final locale in AppStrings.supportedLocales) {
    testWidgets('$locale hidden cards give no clue in list, detail or speech', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      sizeAchievementPageTest(tester, const Size(1200, 900));
      final strings = AppStrings.resolve(locale);
      final sameWords = strings.text('achievements.hiddenCondition');
      final account = ValueNotifier(achievementTestAccount(1));
      addTearDown(account.dispose);
      Set<String>? firstDetail;
      for (final d in hidden) {
        final clues = {
          for (final key in [d.nameKey, d.conditionKey, d.memoryKey, ?d.noteKey])
            strings.text(key),
          ?d.signature,
          // The clue the pearl used to give.
          '有样东西',
          '发绿光',
          '有樣東西',
          '發綠光',
          'glows green',
        };
        void noClue(String where) {
          for (final words in _readable(tester)) {
            for (final clue in clues) {
              expect(
                words.toLowerCase(),
                isNot(contains(clue.toLowerCase())),
                reason: '${d.id} $where',
              );
            }
          }
        }

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          achievementPageTestApp(
            account: account,
            catalog: [d],
            port: PageTestRecords(const {}),
            locale: locale,
            telemetry: _TelemetryOn(),
          ),
        );
        await settleAchievementHall(tester);
        final card = hallCard(d.id);
        expect(card, findsOneWidget, reason: d.id);
        expect(
          find.descendant(of: card, matching: find.text(sameWords)),
          findsOneWidget,
          reason: d.id,
        );
        expect(
          _readable(tester).where((w) => w.contains('. $sameWords')),
          isNotEmpty,
          reason: '${d.id} spoken card',
        );
        noClue('list');

        await tester.tap(card);
        await tester.pumpAndSettle();
        final detail = find.byType(AchievementDetail);
        expect(detail, findsOneWidget);
        expect(
          find.descendant(of: detail, matching: find.text(sameWords)),
          findsOneWidget,
          reason: d.id,
        );
        noClue('detail');
        // Nothing in the detail tells one hidden achievement from another.
        final drawn = {
          for (final text in tester.widgetList<RichText>(
            find.descendant(of: detail, matching: find.byType(RichText)),
          ))
            text.text.toPlainText(),
        };
        firstDetail ??= drawn;
        expect(drawn, firstDetail, reason: d.id);
      }
      semantics.dispose();
    });
  }
}
