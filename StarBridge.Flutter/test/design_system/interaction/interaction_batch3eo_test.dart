import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';

import '../../features/achievements/achievement_hall_test_helpers.dart';

import 'package:starbridge_flutter/features/achievements/achievements_page.dart';
import 'package:starbridge_flutter/features/communities/community_creation_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_creation_port.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/achievements/achievement_collection_controller_test.dart'
    show achievementTestAccount;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'draft_dialog_test_support.dart';
import 'interaction_batch3ae_test.dart' show action;
import 'interaction_batch3ai_test.dart' show fill;
import 'interaction_batch3i_test.dart' show scopedApp;

class CatalogProbe implements AchievementCollectionPort {
  var reads = 0;
  @override
  Future<AchievementCollection> read({required int generation}) async {
    reads++;
    return AchievementCollection(
      generation: generation,
      status: AchievementCollectionStatus.ready,
      earnedAt: {
        for (var i = 0; i < 30; i++) 'future-$i': DateTime.utc(2026, 10, 1),
      },
    );
  }
}

bool _inside(Finder target) {
  final wanted = target.evaluate().single;
  final context = FocusManager.instance.primaryFocus?.context;
  var found = identical(context, wanted);
  context?.visitAncestorElements((element) {
    found |= identical(element, wanted);
    return !found;
  });
  return found;
}

Future<void> activate(WidgetTester t, Finder target, String source) async {
  await t.ensureVisible(target);
  if (source == 'keyboard') {
    for (var i = 0; !_inside(target) && i < 64; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
    }
    expect(_inside(target), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
  } else if (source == 'reader') {
    final node = t.getSemantics(target);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      node.id,
      SemanticsAction.tap,
    );
  } else {
    await t.tap(target);
  }
  await t.pump();
}

Finder key(String name) {
  if (name.startsWith('achievement-entry-')) {
    return hallCard(name.substring('achievement-entry-'.length));
  }
  return find.byKey(
    Key(name.replaceFirst('achievement-group-', 'achievement-hall-group-')),
  );
}

Future<void> settleAchievementHall(WidgetTester tester) async {
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    testWidgets(
      '$suite account invalidation retires only its draft and late result',
      (t) async {
        size(t, const Size(1100, 950));
        final port = draftPort()
          ..pending = Completer<CommunityCreationOutcome>();
        try {
          await t.pumpWidget(scopedApp(draftPage(port), suite));
          await t.pumpAndSettle();
          await action(t, draftOpen, 'pointer');
          await fill(t);
          await sendDraft(t, 'pointer');
          expect(port.writes.single['name'], 'Motion Fleet');
          port.changes.add(null);
          await t.pumpAndSettle();
          expect(find.byType(CommunityCreationDialog), findsNothing);
          port.pending!.complete(port.result);
          await t.pumpAndSettle();
          expect(find.byType(CommunityCreationDialog), findsNothing);
          expect(port.writes, hasLength(1));
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      '$suite reduce changes preserve the native draft editor and selection',
      (t) async {
        size(t, const Size(1100, 950));
        final port = draftPort();
        final page = draftPage(port);
        var reduce = false;
        late StateSetter update;
        try {
          await t.pumpWidget(
            StatefulBuilder(
              builder: (_, setState) {
                update = setState;
                return scopedApp(page, suite, reduce: reduce);
              },
            ),
          );
          await t.pumpAndSettle();
          await action(t, draftOpen, 'pointer');
          await typeDraft(t, 'description', 'Unsent voyage');
          final controller = draftController(t, 'description');
          final value = controller.value;
          update(() => reduce = true);
          await t.pump();
          await t.pump();
          expect(draftController(t, 'description'), same(controller));
          expect(controller.value, value);
          update(() => reduce = false);
          await t.pumpAndSettle();
          expect(controller.value, value);
          expect(port.writes, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets(
      '$suite directory choices retain the original read-only collection',
      (t) async {
        size(t, const Size(1100, 950));
        final account = ValueNotifier(achievementTestAccount(9));
        final port = CatalogProbe();
        final catalog = List.generate(
          30,
          (i) => AchievementDefinition(
            id: 'future-$i',
            nameKey: 'Future $i',
            conditionKey: 'Requirement $i',
            memoryKey: achievementCatalog.first.memoryKey,
            earnedAsset: achievementCatalog.first.earnedAsset,
            lockedAsset: achievementCatalog.first.lockedAsset,
            groupId: 'g${i % 4}',
            groupNameKey: 'Group ${i % 4}',
            target: 100,
          ),
        );
        try {
          await t.pumpWidget(
            scopedApp(
              AchievementsPage(account: account, port: port, catalog: catalog),
              suite,
            ),
          );
          await t.pumpAndSettle();
          await settleAchievementHall(t);
          expect(await allHallCardIds(t), hasLength(30));
          await chooseHallOption(t, 'achievement-hall-filter', '尚未收藏');
          expect(hallCardIds(), isEmpty);
          await chooseHallOption(t, 'achievement-hall-filter', '全部');
          expect(await allHallCardIds(t), hasLength(30));
          size(t, const Size(380, 950));
          await t.pumpAndSettle();
          await activate(
            t,
            key('achievement-hall-group-bridge:g0'),
            'keyboard',
          );
          await t.pumpAndSettle();
          expect(await allHallCardIds(t), hasLength(8));
          expect(
            port.reads,
            1,
            reason: 'Browsing must not synchronize or write awards.',
          );
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          account.dispose();
        }
      },
    );

    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '$suite $source draft retry and discard remain authoritative',
        (t) async {
          size(t, const Size(1100, 950));
          final semantics = t.ensureSemantics();
          final port = draftPort()
            ..pending = Completer<CommunityCreationOutcome>();
          const rejected = CommunityCreationOutcome(
            'rejected',
            error: 'codeUnavailable',
          );
          StarBridgeActionButton submit() => t.widget(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeActionButton && w.controlKey == draftSubmit,
            ),
          );
          try {
            await t.pumpWidget(scopedApp(draftPage(port), suite));
            await t.pumpAndSettle();
            await action(t, draftOpen, source);
            expect(find.byType(CommunityCreationDialog), findsOneWidget);
            await fill(t);
            await sendDraft(t, source);
            expect(port.writes.single['name'], 'Motion Fleet');
            expect(port.writes.single['code'], 'MOTION');
            await t.sendKeyEvent(LogicalKeyboardKey.escape);
            await t.pump();
            expect(find.byType(CommunityCreationDialog), findsOneWidget);
            expect(submit().onActivate, isNull);
            port.pending!.complete(rejected);
            await t.pumpAndSettle();
            expect(draftController(t, 'name').text, '  Motion Fleet  ');
            await action(t, draftLeave, source);
            await action(t, draftKeep, source);
            expect(draftController(t, 'code').text, ' motion ');
            port.pending = Completer();
            await sendDraft(t, source);
            expect(port.writes, hasLength(2));
            expect(port.writes.last, port.writes.first);
            port.pending!.complete(rejected);
            await t.pumpAndSettle();
            await action(t, draftLeave, source);
            await action(t, draftDiscard, source);
            expect(find.byType(CommunityCreationDialog), findsNothing);
            await action(t, draftOpen, source);
            expect(draftController(t, 'name').text, isEmpty);
            await action(t, draftLeave, source);
            expect(find.byType(CommunityCreationDialog), findsNothing);
            expect(port.writes, hasLength(2));
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            semantics.dispose();
          }
        },
      );

      testWidgets('$suite $source signed-out entry keeps sign-in owner', (
        t,
      ) async {
        size(t, const Size(1100, 900));
        final semantics = t.ensureSemantics();
        final account = ValueNotifier(
          achievementTestAccount(8, signedIn: false),
        );
        var signs = 0;
        try {
          await t.pumpWidget(
            scopedApp(
              AchievementsPage(account: account, onSignIn: () => signs++),
              suite,
            ),
          );
          await t.pumpAndSettle();
          await settleAchievementHall(t);
          await activate(t, key('achievement-sign-in'), source);
          expect(signs, 1);
          expect(key('achievement-contribute'), findsNothing);
          expect(t.takeException(), isNull);
        } finally {
          await t.pumpWidget(const SizedBox());
          account.dispose();
          semantics.dispose();
        }
      });
    }
  }
}
