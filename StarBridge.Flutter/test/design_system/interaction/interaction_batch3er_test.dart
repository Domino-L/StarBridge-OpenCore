import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/communities/community_creation_dialog.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/achievements/achievement_collection_controller_test.dart'
    show achievementTestAccount;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'interaction_batch3eo_test.dart'
    show CatalogProbe, activate, key, settleAchievementHall;
import 'draft_dialog_test_support.dart';
import 'interaction_batch3ae_test.dart' show action;
import 'interaction_batch3i_test.dart' show scopedApp;

Future<void> _openFirstEntry(WidgetTester t, String source) async {
  // Browse the locked object through its hall category.
  for (final name in [
    'achievement-group-bridge:journey',
    'achievement-entry-first-entry',
  ]) {
    final target = key(name);
    await t.ensureVisible(target);
    // Scrolling rebuilds the exposed semantics tree on the following frame.
    await t.pumpAndSettle();
    await activate(t, target, source);
    await t.pumpAndSettle();
  }
}

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '$suite locked entry is reachable through directory $source',
        (t) async {
          size(t, const Size(1100, 950));
          final semantics = t.ensureSemantics();
          final account = ValueNotifier(achievementTestAccount(7));
          final port = CatalogProbe();
          try {
            await t.pumpWidget(
              scopedApp(AchievementsPage(account: account, port: port), suite),
            );
            await t.pumpAndSettle();
            await settleAchievementHall(t);
            expect(key('achievement-group-bridge:contract'), findsOneWidget);
            expect(key('achievement-group-control'), findsNothing);
            expect(key('achievement-entry-first-entry'), findsOneWidget);
            await _openFirstEntry(t, source);
            await t.pumpAndSettle();
            expect(find.byType(AchievementDetail), findsOneWidget);
            expect(port.reads, 1);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            account.dispose();
            semantics.dispose();
          }
        },
      );
    }
    for (final closing in [false, true]) {
      testWidgets(
        '$suite account invalidation keeps unrelated top route closing=$closing',
        (t) async {
          size(t, const Size(1100, 950));
          final port = draftPort();
          try {
            await t.pumpWidget(scopedApp(draftPage(port), suite));
            await t.pumpAndSettle();
            await action(t, draftOpen, 'pointer');
            await typeDraft(t, 'name', 'Old draft');
            await action(t, draftLeave, 'pointer');
            final navigator = Navigator.of(t.element(find.byKey(draftKeep)));
            if (closing) {
              await action(t, draftKeep, 'pointer', settle: false);
              await t.pump(const Duration(milliseconds: 25));
            }
            final other = PageRouteBuilder<void>(
              transitionDuration: Duration.zero,
              reverseTransitionDuration: Duration.zero,
              pageBuilder: (_, _, _) =>
                  const Scaffold(body: Text('Unrelated route')),
            );
            navigator.push(other);
            await t.pump();
            port.changes.add(null);
            await t.pumpAndSettle();
            expect(other.isCurrent, isTrue);
            expect(find.text('Unrelated route'), findsOneWidget);
            expect(find.byKey(draftKeep, skipOffstage: false), findsNothing);
            expect(
              find.byType(CommunityCreationDialog, skipOffstage: false),
              findsNothing,
            );
            navigator.pop();
            await t.pumpAndSettle();
            await action(t, draftOpen, 'keyboard');
            expect(draftController(t, 'name').text, isEmpty);
            expect(port.writes, isEmpty);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
          }
        },
      );

      testWidgets(
        '$suite page detach retires detail including exit closing=$closing',
        (t) async {
          size(t, const Size(1100, 950));
          final account = ValueNotifier(achievementTestAccount(7));
          final visible = ValueNotifier(true);
          final port = CatalogProbe();
          try {
            await t.pumpWidget(
              scopedApp(
                ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, show, _) => show
                      ? AchievementsPage(account: account, port: port)
                      : const Text('Other destination'),
                ),
                suite,
              ),
            );
            await t.pumpAndSettle();
            await settleAchievementHall(t);
            await _openFirstEntry(t, 'pointer');
            await t.pumpAndSettle();
            final route =
                ModalRoute.of(t.element(find.byType(AchievementDetail)))!
                    as StarBridgeDialogRoute<void>;
            var detached = false;
            route.completed.then((_) => detached = true);
            if (closing) {
              await activate(t, key('achievement-detail-close'), 'pointer');
              await t.pump(const Duration(milliseconds: 25));
            }
            visible.value = false;
            await t.pump();
            await t.pump();
            expect(find.byType(AchievementDetail), findsNothing);
            expect(detached, isTrue);
            expect(find.text('Other destination'), findsOneWidget);
            expect(port.reads, 1);
            retireStarBridgeDialog(route, includeClosing: true);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            visible.dispose();
            account.dispose();
          }
        },
      );
    }

    for (final closing in [false, true]) {
      testWidgets(
        '$suite replacing account listenable retires owned routes closing=$closing',
        (t) async {
          size(t, const Size(1100, 950));
          final first = ValueNotifier(achievementTestAccount(7)),
              second = ValueNotifier(achievementTestAccount(8));
          var account = first;
          final port = CatalogProbe();
          late StateSetter update;
          try {
            await t.pumpWidget(
              StatefulBuilder(
                builder: (_, setState) {
                  update = setState;
                  return scopedApp(
                    AchievementsPage(account: account, port: port),
                    suite,
                  );
                },
              ),
            );
            await t.pumpAndSettle();
            await settleAchievementHall(t);
            await _openFirstEntry(t, 'pointer');
            await t.pumpAndSettle();
            if (closing) {
              await activate(t, key('achievement-detail-close'), 'pointer');
              await t.pump(const Duration(milliseconds: 25));
            }
            update(() => account = second);
            await t.pump();
            await t.pump();
            expect(find.byType(AchievementDetail), findsNothing);
            expect(port.reads, 2);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            first.dispose();
            second.dispose();
          }
        },
      );
    }
    testWidgets(
      '$suite changing generation retires a reversing detail while page stays mounted',
      (t) async {
        size(t, const Size(1100, 950));
        final account = ValueNotifier(achievementTestAccount(7));
        final port = CatalogProbe();
        try {
          await t.pumpWidget(
            scopedApp(AchievementsPage(account: account, port: port), suite),
          );
          await t.pumpAndSettle();
          await settleAchievementHall(t);
          await _openFirstEntry(t, 'pointer');
          await t.pumpAndSettle();
          await activate(t, key('achievement-detail-close'), 'pointer');
          await t.pump(const Duration(milliseconds: 25));
          account.value = achievementTestAccount(8);
          await t.pump();
          await t.pump();
          expect(find.byType(AchievementDetail), findsNothing);
          expect(find.byType(AchievementsPage), findsOneWidget);
          expect(port.reads, 2);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          account.dispose();
        }
      },
    );
    for (final closing in [false, true]) {
      for (final leave in [false, true]) {
        testWidgets(
          '$suite confirmation cleanup closing=$closing leave=$leave',
          (t) async {
            size(t, const Size(1100, 950));
            final visible = ValueNotifier(true);
            final port = draftPort();
            final page = draftPage(port);
            try {
              await t.pumpWidget(
                scopedApp(
                  ValueListenableBuilder<bool>(
                    valueListenable: visible,
                    builder: (_, show, _) =>
                        show ? page : const Text('Other destination'),
                  ),
                  suite,
                ),
              );
              await t.pumpAndSettle();
              await action(t, draftOpen, 'pointer');
              await typeDraft(t, 'name', 'Unsent old generation');
              await action(t, draftLeave, 'pointer');
              final route =
                  ModalRoute.of(t.element(find.byKey(draftKeep)))!
                      as StarBridgeDialogRoute<bool>;
              var detached = false;
              route.completed.then((_) => detached = true);
              if (closing) {
                await action(t, draftKeep, 'pointer', settle: false);
                expect(route.animation!.status, AnimationStatus.reverse);
                await t.pump(const Duration(milliseconds: 25));
              }
              if (leave) {
                visible.value = false;
              } else {
                port.changes.add(null);
              }
              await t.pumpAndSettle();
              expect(find.byKey(draftKeep), findsNothing);
              expect(find.byKey(draftDiscard), findsNothing);
              expect(find.byType(CommunityCreationDialog), findsNothing);
              expect(detached, isTrue);
              retireStarBridgeDialog(route, includeClosing: true);
              route.finishKeyboardExit();
              expect(port.writes, isEmpty);
              expect(t.takeException(), isNull);
            } finally {
              await t.pumpWidget(const SizedBox());
              visible.dispose();
            }
          },
        );
      }
    }
  }
}
