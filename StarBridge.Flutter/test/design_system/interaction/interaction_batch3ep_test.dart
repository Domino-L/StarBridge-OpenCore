import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';

import '../../features/achievements/achievement_hall_test_helpers.dart';

import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/communities/community_creation_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_creation_port.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/achievements/achievement_collection_controller_test.dart'
    show achievementTestAccount;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'draft_dialog_test_support.dart';
import 'interaction_batch3ae_test.dart' show action;
import 'interaction_batch3i_test.dart' show scopedApp;
import 'interaction_batch3eo_test.dart'
    show CatalogProbe, activate, key, settleAchievementHall;

const _catalog = [
  AchievementDefinition(
    id: 'future-0',
    nameKey: 'achievements.firstEntry.name',
    conditionKey: 'achievements.firstEntry.condition',
    memoryKey: 'achievements.firstEntry.memory',
    earnedAsset: 'assets/achievements/first-entry-earned.png',
    lockedAsset: 'assets/achievements/first-entry-locked.png',
  ),
  AchievementDefinition(
    id: 'future-1',
    nameKey: 'achievements.home.name',
    conditionKey: 'achievements.home.condition',
    memoryKey: 'achievements.home.memory',
    earnedAsset: 'assets/achievements/home-1-192.webp',
    lockedAsset: 'assets/achievements/home-locked-192.webp',
  ),
];

StarBridgeDialogRoute<void> detailRoute(WidgetTester t) =>
    ModalRoute.of(t.element(find.byType(AchievementDetail)))!
        as StarBridgeDialogRoute<void>;

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final finalSource in ['keyboard', 'reader', 'pointer']) {
      testWidgets('$suite discard final activation source wins: $finalSource', (
        t,
      ) async {
        size(t, const Size(1100, 950));
        final semantics = t.ensureSemantics();
        final port = draftPort();
        try {
          await t.pumpWidget(scopedApp(draftPage(port), suite));
          await t.pumpAndSettle();
          await action(t, draftOpen, 'pointer');
          final outer = ModalRoute.of(
            t.element(find.byType(CommunityCreationDialog)),
          )!;
          await typeDraft(t, 'name', 'Unsent voyage');
          await action(
            t,
            draftLeave,
            finalSource == 'pointer' ? 'keyboard' : 'pointer',
          );
          await action(t, draftDiscard, finalSource, settle: false);
          if (finalSource == 'pointer') {
            expect(find.byType(CommunityCreationDialog), findsOneWidget);
            expect(outer.animation!.status, AnimationStatus.reverse);
          } else {
            expect(find.byType(CommunityCreationDialog), findsNothing);
          }
          await t.pumpAndSettle();
          expect(find.byType(CommunityCreationDialog), findsNothing);
          expect(port.writes, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          semantics.dispose();
        }
      });
    }

    for (final confirmation in [false, true]) {
      testWidgets(
        '$suite draft route follows live settings confirmation=$confirmation',
        (t) async {
          size(t, const Size(1100, 950));
          final port = draftPort();
          final page = draftPage(port);
          var reduce = false, light = false;
          late StateSetter update;
          try {
            await t.pumpWidget(
              StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return scopedApp(page, suite, reduce: reduce, light: light);
                },
              ),
            );
            await t.pumpAndSettle();
            await action(t, draftOpen, 'pointer', settle: false);
            if (confirmation) {
              await t.pumpAndSettle();
              await typeDraft(t, 'name', 'Keep this draft');
              await action(t, draftLeave, 'pointer', settle: false);
            }
            await t.pump(const Duration(milliseconds: 30));
            final context = t.element(
              confirmation
                  ? key('community-create-discard-cancel')
                  : find.byType(CommunityCreationDialog),
            );
            final route = ModalRoute.of(context)!;
            expect(route, isA<StarBridgeDialogRoute>());
            update(() {
              reduce = true;
              light = true;
            });
            await t.pump();
            await t.pump();
            expect(route.animation!.value, 1);
            expect(InteractionScope.of(context).reduceMotion, isTrue);
            expect(InteractionScope.of(context).palette.isDark, isFalse);
            if (confirmation) {
              await action(t, draftKeep, 'keyboard');
              expect(find.byKey(draftKeep), findsNothing);
              expect(draftController(t, 'name').text, 'Keep this draft');
            } else {
              await action(t, draftLeave, 'keyboard');
              expect(find.byType(CommunityCreationDialog), findsNothing);
            }
            expect(port.writes, isEmpty);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
          }
        },
      );
    }

    testWidgets(
      '$suite detail keeps safe area and instant keyboard focus loop',
      (t) async {
        size(t, const Size(380, 900));
        t.view.padding = const FakeViewPadding(top: 52, bottom: 36);
        addTearDown(t.view.resetPadding);
        final account = ValueNotifier(achievementTestAccount(7));
        try {
          await t.pumpWidget(
            scopedApp(
              AchievementsPage(
                account: account,
                port: CatalogProbe(),
                catalog: _catalog,
              ),
              suite,
            ),
          );
          await t.pumpAndSettle();
          await settleAchievementHall(t);
          await activate(t, key('achievement-entry-future-0'), 'keyboard');
          await t.pumpAndSettle();
          final dialog = t.getRect(find.byType(Dialog));
          expect(dialog.top, greaterThanOrEqualTo(52));
          expect(dialog.bottom, lessThanOrEqualTo(864));
          for (var i = 0; i < 10; i++) {
            await t.sendKeyEvent(LogicalKeyboardKey.tab);
            await t.pump();
            var inside = false;
            FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
              e,
            ) {
              inside |= e.widget is Dialog;
              return true;
            });
            expect(inside, isTrue);
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
          expect(find.byType(AchievementDetail), findsNothing);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          account.dispose();
        }
      },
    );

    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '$suite $source achievement card retains focus and opens suite route',
        (t) async {
          size(t, const Size(1100, 950));
          final semantics = t.ensureSemantics();
          final account = ValueNotifier(achievementTestAccount(7));
          try {
            await t.pumpWidget(
              scopedApp(
                AchievementsPage(
                  account: account,
                  port: CatalogProbe(),
                  catalog: _catalog,
                ),
                suite,
              ),
            );
            await t.pumpAndSettle();
            await settleAchievementHall(t);
            final first = key('achievement-entry-future-0');
            final original = hallFocus(t, first);
            final rect = t.getRect(first);
            final target = source == 'reader'
                ? find.descendant(
                    of: first,
                    matching: find.byType(SuitePressable),
                    matchRoot: true,
                  )
                : first;
            await activate(t, target, source);
            final route = detailRoute(t);
            expect(route.instant, source != 'pointer');
            expect(route.requestFocus, isTrue);
            expect(
              route.traversalEdgeBehavior,
              TraversalEdgeBehavior.closedLoop,
            );
            await t.pumpAndSettle();
            await activate(t, key('achievement-detail-next'), source);
            await t.pumpAndSettle();
            await activate(t, key('achievement-detail-close'), source);
            if (source != 'pointer') {
              expect(find.byType(AchievementDetail), findsNothing);
            }
            await t.pumpAndSettle();
            expect(hallFocus(t, first), same(original));
            expect(
              hallFocus(t, key('achievement-entry-future-1')).hasFocus,
              isTrue,
            );
            expect(t.getRect(first), rect);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            semantics.dispose();
            account.dispose();
          }
        },
      );

      testWidgets(
        '$suite $source draft and discard use suite routes without losing text',
        (t) async {
          size(t, const Size(1100, 950));
          final semantics = t.ensureSemantics();
          final port = draftPort();
          try {
            await t.pumpWidget(scopedApp(draftPage(port), suite));
            await t.pumpAndSettle();
            await action(t, draftOpen, source, settle: false);
            final route =
                ModalRoute.of(
                      t.element(find.byType(CommunityCreationDialog)),
                    )!
                    as StarBridgeDialogRoute<CommunityCreationOutcome>;
            expect(route.instant, source != 'pointer');
            expect(route.barrierDismissible, isFalse);
            expect(route.requestFocus, isTrue);
            await t.pumpAndSettle();
            await typeDraft(t, 'name', 'My voyage');
            final editor = draftController(t, 'name');
            final value = editor.value;
            await action(t, draftLeave, source, settle: false);
            final confirm =
                ModalRoute.of(t.element(find.byKey(draftKeep)))!
                    as StarBridgeDialogRoute<bool>;
            expect(confirm.instant, source != 'pointer');
            await t.pumpAndSettle();
            await action(t, draftKeep, source);
            expect(draftController(t, 'name'), same(editor));
            expect(editor.value, value);
            await action(t, draftLeave, source);
            await action(t, draftDiscard, source);
            expect(find.byType(CommunityCreationDialog), findsNothing);
            expect(port.writes, isEmpty);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            semantics.dispose();
          }
        },
      );
    }

    for (final duringEntrance in [false, true]) {
      testWidgets(
        '$suite live settings settle detail and scrim within two frames entrance=$duringEntrance',
        (t) async {
          size(t, const Size(1100, 950));
          final account = ValueNotifier(achievementTestAccount(7));
          final port = CatalogProbe();
          var reduce = false, light = false;
          late StateSetter update;
          try {
            await t.pumpWidget(
              StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return scopedApp(
                    AchievementsPage(
                      account: account,
                      port: port,
                      catalog: _catalog,
                    ),
                    suite,
                    reduce: reduce,
                    light: light,
                  );
                },
              ),
            );
            await t.pumpAndSettle();
            await settleAchievementHall(t);
            await activate(t, key('achievement-entry-future-0'), 'pointer');
            if (duringEntrance) {
              await t.pump(const Duration(milliseconds: 35));
            } else {
              await t.pumpAndSettle();
            }
            final route = detailRoute(t);
            update(() {
              reduce = true;
              light = true;
            });
            await t.pump();
            await t.pump();
            expect(route.animation!.value, 1);
            final live = InteractionScope.of(
              t.element(find.byType(AchievementDetail)),
            );
            expect(live.reduceMotion, isTrue);
            expect(live.palette.isDark, isFalse);
            final scrims = t
                .widgetList<ModalBarrier>(find.byType(ModalBarrier))
                .where((b) => b.color != null);
            expect(
              scrims.any((b) => b.color == const Color(0x66000000)),
              isTrue,
            );
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pump();
            expect(find.byType(AchievementDetail), findsNothing);
            expect(port.reads, 1);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            account.dispose();
          }
        },
      );
    }
  }
}
