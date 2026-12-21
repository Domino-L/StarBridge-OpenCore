import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/achievements/achievement_art.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_showcase.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_editor.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_snapshot_wire.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'profile_picker_test_support.dart';

Future<void> _preview(Future<void> Function() body) async {
  final previous = debugDisableShadows;
  try {
    debugDisableShadows = false;
    await body();
  } finally {
    debugDisableShadows = previous;
  }
}

Future<void> _openMedals(WidgetTester t, AppearanceMode mode, int count) async {
  final context = await mountPicker(t, mode: mode);
  if (!context.mounted) fail('Missing picker host');
  showProfileAchievementPicker(
    context,
    collection: collection(),
    selected: earned.take(count).toList(),
  );
  await t.pumpAndSettle();
}

Future<void> _page(
  WidgetTester t,
  AppearanceMode mode, {
  bool visitor = false,
  bool recent = false,
  int count = 6,
}) async {
  final snapshot = parsePersonalProfileSnapshot({
    'schemaVersion': 1,
    'editable': !visitor,
    'profile': {
      'revision': 3,
      'isPublic': true,
      'visibility': 'everyone',
      'identity': {'callSign': '展柜预览', 'gameHandle': 'Showcase'},
      'content': {
        'modules': <Object>[],
        'showcases': [
          {'id': 'achievements', 'isVisible': true},
        ],
        if (!recent) 'achievementShowcase': earned.take(count).toList(),
      },
      if (visitor)
        'publicAchievements': [
          for (final id in earned.take(count))
            {'id': id, 'earnedAt': '2026-11-15T00:00:00Z'},
        ],
    },
  });
  final module = createPersonalProfileModule(
    InMemoryPersonalProfileAdapter(initial: snapshot),
  );
  addTearDown(module.dispose);
  await t.runAsync(module.initialize);
  final data = collection();
  final current = ValueNotifier<AchievementCollection>(
    recent
        ? AchievementCollection(
            generation: 1,
            status: AchievementCollectionStatus.ready,
            catalog: data.catalog,
            earnedAt: {
              for (final id in earned.take(count)) id: data.dateFor(id)!,
            },
          )
        : data,
  );
  addTearDown(current.dispose);
  await mountPicker(
    t,
    mode: mode,
    body: ProfileAchievementsScope(
      collection: current,
      activate: () async {},
      child: PersonalProfilePage(module: module, isVisitor: visitor),
    ),
  );
}

Future<void> _openFromPage(
  WidgetTester t,
  AppearanceMode mode,
  int index,
) async {
  await _page(t, mode, count: 2);
  final empty = find.byKey(ValueKey(('achievement-empty', index)));
  await Scrollable.ensureVisible(t.element(empty), alignment: .56);
  await t.pumpAndSettle();
  await tap(t, empty);
  expect(achievement('target-$index'), findsOneWidget);
}

void main() {
  setUpAll(loadFonts);
  final empty = find.byKey(const ValueKey(('achievement-empty', 6)));
  testWidgets(
    'visitor page shows only named achievements without empty actions',
    (t) async {
      await _page(t, AppearanceMode.dark, visitor: true);
      expect(keyed('profile-achievement-hero'), findsOneWidget);
      expect(empty, findsNothing);
      expect(keyed('profile-achievement-picker'), findsNothing);
    },
  );
  testWidgets('Enter from an automatic empty slot retains visible recents', (
    t,
  ) async {
    await _page(t, AppearanceMode.dark, recent: true);
    await t.ensureVisible(empty);
    await t.pumpAndSettle();
    final ink = find.descendant(of: empty, matching: find.byType(InkWell));
    final target = find
        .descendant(of: ink, matching: find.byType(SizedBox))
        .last;
    Focus.of(t.element(target)).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(achievement('target-6'), findsOneWidget);
    expect(find.text('6 / 9'), findsWidgets);
    expect(achievement('slot-5'), findsOneWidget);
  });
  testWidgets('a distant empty slot takes the first click only', (t) async {
    await _openFromPage(t, AppearanceMode.dark, 4);
    await tap(t, medal(earned[2]));
    expect(
      find.descendant(of: medal(earned[2]), matching: find.text('5')),
      findsOneWidget,
    );
    expect(achievement('target-4'), findsNothing);
    await tap(t, medal(earned[3]));
    expect(
      find.descendant(of: medal(earned[3]), matching: find.text('3')),
      findsOneWidget,
    );
    await tap(t, medal(earned[4]));
    expect(find.text('保存时会按顺序往前排'), findsNothing);
  });

  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final dark = mode == AppearanceMode.dark;
    final theme = mode.name;
    testWidgets(
      'owner opens seventh position from own page and edits draft $theme',
      (t) => _preview(() async {
        await _page(t, mode);
        expect(find.byType(PersonalProfileEditorPanel), findsNothing);
        await Scrollable.ensureVisible(t.element(empty), alignment: .56);
        await t.pumpAndSettle();
        final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer();
        await mouse.moveTo(t.getCenter(empty));
        await t.pumpAndSettle();
        await capturePicker(t, 'achievement-picker/from-empty-slot-$theme');
        await mouse.removePointer();
        await tap(t, empty);
        expect(achievement('target-6'), findsOneWidget);
        await capturePicker(
          t,
          'achievement-picker/from-empty-slot-open-$theme',
        );
        await tap(t, medal(earned[6]));
        final art = find.descendant(
          of: achievement('slot-6'),
          matching: find.byType(AchievementArt),
        );
        expect(t.widget<AchievementArt>(art).definition.id, earned[6]);
        expect(achievement('target-6'), findsNothing);
        await tap(t, achievement('apply'));
        expect(find.byType(PersonalProfileEditorPanel), findsOneWidget);
        expect(find.text('7 / 9'), findsOneWidget);
        expect(keyed('profile-achievement-${earned[6]}'), findsOneWidget);
      }),
    );

    testWidgets(
      'empty first slot keeps achievements 2–4 in place $theme',
      (t) => _preview(() async {
        await _openMedals(t, mode, 4);
        await tap(t, achievement('slot-0'));
        await tap(t, achievement('slot-remove-0'));
        expect(find.text('保存时会按顺序往前排'), findsOneWidget);
        expect(find.text('3 / 9'), findsOneWidget);
        for (var i = 0; i < 4; i++) {
          final art = find.descendant(
            of: achievement('slot-$i'),
            matching: find.byType(AchievementArt),
          );
          if (i == 0) {
            expect(art, findsNothing);
          } else {
            expect(t.widget<AchievementArt>(art).definition.id, earned[i]);
          }
        }
        await capturePicker(t, 'achievement-picker/gap-first-$theme');
      }),
    );
    if (visualEnabled) {
      testWidgets(
        'ship browser states $theme',
        (t) => _preview(() async {
          Future<void> shot(String name) =>
              capturePicker(t, 'ship-picker/ships-$name-$theme');
          await openShips(t, mode: mode, pictures: true);
          await shot('empty');
          await openShips(t, mode: mode, selected: fullShips, pictures: true);
          await shot('full');
          await openShips(
            t,
            mode: mode,
            selected: ['long', 'vulture'],
            pictures: true,
          );
          await revealLastRow(t);
          expect(favorite('long').hitTestable(), findsOneWidget);
          await t.pumpAndSettle();
          await shot('long-name');
          await t.enterText(favorite('search'), 'cutlass');
          await t.pumpAndSettle();
          await shot('search');
          await t.enterText(favorite('search'), '星际快车');
          await t.pumpAndSettle();
          await shot('no-match');
          if (dark) {
            await openShips(
              t,
              size: const Size(800, 600),
              selected: fullShips,
              pictures: true,
            );
            await capturePicker(t, 'ship-picker/ships-full-800x600-dark');
            await openShips(
              t,
              locale: const Locale('en', 'US'),
              selected: fullShips,
              pictures: true,
            );
            await capturePicker(t, 'ship-picker/ships-full-en-dark');
            await _openMedals(t, mode, 9);
            await capturePicker(t, 'achievement-picker/full-dark');
          }
        }),
      );
    }
    for (final ships in [true, false]) {
      final folder = ships ? 'ship-picker' : 'achievement-picker';
      testWidgets(
        '$folder destination, swap, explicit remove and outside feedback $theme',
        (t) => _preview(() async {
          Future<void> shot(String name) =>
              capturePicker(t, '$folder/$name-$theme');
          Finder place(int i) => ships ? slot(i) : achievement('slot-$i');
          Finder card(int i) =>
              ships ? favorite(fullShips[i]) : medal(earned[i]);
          if (ships) {
            await openShips(
              t,
              mode: mode,
              selected: fullShips.take(2).toList(),
              pictures: visualEnabled,
            );
          } else {
            await _openMedals(t, mode, 2);
          }

          final drag = await carry(
            t,
            card(2),
            place(2),
            offset: ships ? const Offset(36, 14) : const Offset(16, 16),
          );
          expect(
            ships ? favorite('target-2') : achievement('target-2'),
            findsOneWidget,
          );
          await shot('drag-over');
          await drop(t, drag);
          expect(find.text(ships ? '3 / 4' : '3 / 9'), findsOneWidget);
          await shot('drag-dropped');
          await drop(t, await carry(t, place(0), place(2)));
          expect(
            find.descendant(of: card(2), matching: find.text('1')),
            findsOneWidget,
          );
          await shot('drag-swap');
          await tap(t, place(0));
          expect(
            ships ? favorite('slot-remove-0') : achievement('slot-remove-0'),
            findsOneWidget,
          );
          await shot('slot-remove');
          final out = await carry(t, place(0), card(1));
          expect(find.text('松手拿出'), findsOneWidget);
          await shot('drag-out');
          await drop(t, out);
          expect(find.text(ships ? '2 / 4' : '2 / 9'), findsOneWidget);
        }),
      );
      testWidgets(
        '$folder keeps a gap until saving $theme',
        (t) => _preview(() async {
          Future<void> shot(String name) =>
              capturePicker(t, '$folder/$name-$theme');
          final ids = ships ? fullShips : earned;
          final card = ships ? favorite(ids[2]) : medal(ids[2]);
          // Ships hold at most 4 (3 + 1 extra), achievements 9.
          final last = ships ? 3 : 4;
          final fifth = ships ? slot(last) : achievement('slot-$last');
          Finder target(int i) =>
              ships ? favorite('target-$i') : achievement('target-$i');
          late final Future<List<String>?> applied;
          if (ships) {
            final dialog = await openShips(
              t,
              mode: mode,
              capacity: 4,
              selected: ids.take(2).toList(),
              pictures: visualEnabled,
            );
            applied = dialog.result;
          } else {
            await _openFromPage(t, mode, 2);
          }
          final far = await carry(
            t,
            card,
            fifth,
            offset: ships ? const Offset(36, 14) : const Offset(22, 22),
          );
          expect(target(2), findsNothing);
          expect(target(last), findsOneWidget);
          await shot('drag-far');
          await drop(t, far);
          expect(
            find.descendant(of: card, matching: find.text('${last + 1}')),
            findsOneWidget,
          );
          expect(find.text(ships ? '3 / 4' : '3 / 9'), findsOneWidget);
          if (ships) {
            expect(keyed('profile-favorites-compact-hint'), findsOneWidget);
          }
          await shot('gap-placed');
          if (ships) {
            await tap(t, keyed('profile-favorites-apply'));
            final result = await applied;
            expect(result, ids.take(3).toList());
            await openShips(
              t,
              mode: mode,
              selected: result!,
              capacity: 4,
              pictures: visualEnabled,
            );
            for (var i = 0; i < 3; i++) {
              expect(
                find.descendant(
                  of: favorite(ids[i]),
                  matching: find.text('${i + 1}'),
                ),
                findsOneWidget,
              );
            }
          } else {
            await tap(t, achievement('apply'));
            final showcase = find.byType(ProfileAchievementShowcase);
            expect(
              t
                  .widget<ProfileAchievementShowcase>(showcase)
                  .items
                  .map((item) => item.definition.id),
              orderedEquals(ids.take(3)),
            );
            await Scrollable.ensureVisible(t.element(showcase), alignment: .5);
            await t.pumpAndSettle();
          }
          await shot('saved-compact');
        }),
      );
    }
  }
}
