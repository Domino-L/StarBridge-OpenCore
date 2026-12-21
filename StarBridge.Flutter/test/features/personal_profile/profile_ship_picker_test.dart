import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_picker_widgets.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'profile_picker_test_support.dart';

Finder order(String id, int number) =>
    find.descendant(of: favorite(id), matching: find.text('$number'));
Finder inSlot(int i, String name) =>
    find.descendant(of: slot(i), matching: find.text(name));
Future<void> focusCard(WidgetTester t, String id) async {
  Focus.of(
    t.element(
      find.descendant(of: favorite(id), matching: find.byType(Text)).first,
    ),
  ).requestFocus();
  await t.pump();
}

Future<void> keyPress(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  testWidgets(
    'X leaves a gap, clicking fills it first and cancel discards edits',
    (t) async {
      final dialog = await openShips(t);
      for (final id in ['carrack', 'black', 'vulture', 'black']) {
        await tap(t, favorite(id));
      }
      expect(order('black', 2), findsOneWidget);
      expect(inSlot(1, '弯刀黑'), findsOneWidget);
      await tap(t, slot(1));
      expect(inSlot(1, '弯刀黑'), findsOneWidget);
      await tap(t, favorite('slot-remove-1'));
      expect(inSlot(1, '点下方舰船放进来'), findsOneWidget);
      expect(inSlot(2, '秃鹫'), findsOneWidget);
      expect(order('vulture', 3), findsOneWidget);
      expect(find.text('2 / 4'), findsOneWidget);
      await tap(t, favorite('zeus'));
      expect(order('zeus', 2), findsOneWidget);
      expect(order('vulture', 3), findsOneWidget);
      await tap(t, keyed('profile-favorites-cancel'));
      expect(await dialog.result, isNull);
    },
  );

  testWidgets(
    'drag to slot five keeps two gaps until apply returns slots 1, 2, 5',
    (t) async {
      final dialog = await openShips(
        t,
        selected: ['black', 'carrack'],
        capacity: 5,
      );
      final drag = await carry(t, favorite('zeus'), slot(4));
      expect(favorite('target-2'), findsNothing);
      expect(favorite('target-4'), findsOneWidget);
      await drop(t, drag);
      for (final i in [2, 3]) {
        expect(inSlot(i, '点下方舰船放进来'), findsOneWidget);
      }
      expect(inSlot(4, '宙斯 Mk II MR'), findsOneWidget);
      expect(find.text('3 / 5'), findsOneWidget);
      await tap(t, keyed('profile-favorites-apply'));
      final result = await dialog.result;
      expect(result, ['black', 'carrack', 'zeus']);
      expect(() => result!.clear(), throwsUnsupportedError);
    },
  );

  testWidgets(
    'replace, swap, move to an empty slot and drag out keep other slots fixed',
    (t) async {
      final dialog = await openShips(
        t,
        selected: ['black', 'carrack', 'zeus'],
        capacity: 5,
      );
      await drop(t, await carry(t, favorite('vulture'), slot(0)));
      expect(order('black', 1), findsNothing);
      expect(inSlot(0, '秃鹫'), findsOneWidget);
      await drop(t, await carry(t, slot(0), slot(2)));
      expect(inSlot(0, '宙斯 Mk II MR'), findsOneWidget);
      expect(inSlot(2, '秃鹫'), findsOneWidget);
      await drop(t, await carry(t, slot(0), slot(4)));
      expect(inSlot(0, '点下方舰船放进来'), findsOneWidget);
      expect(inSlot(4, '宙斯 Mk II MR'), findsOneWidget);
      final out = await carry(t, slot(1), favorite('black'));
      expect(find.text('松手拿出'), findsOneWidget);
      await drop(t, out);
      expect(inSlot(1, '点下方舰船放进来'), findsOneWidget);
      expect(order('vulture', 3), findsOneWidget);
      expect(order('zeus', 5), findsOneWidget);
      await tap(t, keyed('profile-favorites-apply'));
      final result = await dialog.result;
      expect(result, ['vulture', 'zeus']);
      expect(() => result!.clear(), throwsUnsupportedError);
    },
  );

  testWidgets('Enter Space arrows Delete Backspace follow the picked item', (
    t,
  ) async {
    await openShips(t);
    await focusCard(t, 'black');
    await keyPress(t, LogicalKeyboardKey.enter);
    await focusCard(t, 'carrack');
    await keyPress(t, LogicalKeyboardKey.space);
    expect(inSlot(1, '克拉克'), findsOneWidget);
    await tap(t, slot(1));
    await keyPress(t, LogicalKeyboardKey.arrowLeft);
    expect(inSlot(0, '克拉克'), findsOneWidget);
    await keyPress(t, LogicalKeyboardKey.arrowRight);
    expect(inSlot(0, '弯刀黑'), findsOneWidget);
    await keyPress(t, LogicalKeyboardKey.arrowRight);
    expect(inSlot(2, '克拉克'), findsOneWidget);
    await tap(t, slot(0));
    await keyPress(t, LogicalKeyboardKey.delete);
    expect(inSlot(0, '点下方舰船放进来'), findsOneWidget);
    expect(order('carrack', 3), findsOneWidget);
    await tap(t, slot(2));
    await keyPress(t, LogicalKeyboardKey.backspace);
    expect(find.text('0 / 4'), findsOneWidget);
  });

  testWidgets(
    'reserved and duplicate model have disabled cards and focus reasons',
    (t) async {
      await openShips(t, selected: ['carrack']);
      for (final (id, reason) in [
        ('gladius', '已在其他模块中选择'),
        ('again', '本模块已选同型号'),
      ]) {
        if (id == 'again') await revealLastRow(t);
        await t.ensureVisible(favorite(id));
        await t.pumpAndSettle();
        final card = t.widget<ProfilePickerCard>(
          find.ancestor(
            of: favorite(id),
            matching: find.byType(ProfilePickerCard),
          ),
        );
        expect(card.enabled, isFalse);
        expect(card.reason, reason);
        await tap(t, favorite(id));
        expect(find.text('1 / 4'), findsOneWidget);
        // The disabled InkWell skips traversal. Its enclosing Focus explains why.
        Focus.of(t.element(favorite(id))).requestFocus();
        await t.pumpAndSettle();
        expect(find.text(reason), findsWidgets);
      }
    },
  );

  testWidgets(
    'search and manufacturer filter intersect, more and empty results',
    (t) async {
      await openShips(t);
      await tap(t, favorite('maker-Anvil'));
      expect(favorite('vulture'), findsNothing);
      await t.enterText(favorite('search'), ' CuTLAss ');
      await t.pumpAndSettle();
      expect(find.text('没有找到“CuTLAss”'), findsOneWidget);
      await tap(t, favorite('maker-all'));
      expect(favorite('black'), findsOneWidget);
      for (final term in ['归途', '彎刀黑', '德雷克']) {
        await t.enterText(favorite('search'), term);
        await t.pumpAndSettle();
        expect(favorite(term == '归途' ? 'blue' : 'black'), findsOneWidget);
      }
      await t.enterText(favorite('search'), '');
      await t.pumpAndSettle();
      await tap(t, favorite('more'));
      await tap(t, favorite('maker-RSI'));
      expect(favorite('zeus'), findsOneWidget);
      expect(favorite('black'), findsNothing);
    },
  );

  testWidgets(
    'unavailable and retained instances remain removable without a hangar',
    (t) async {
      final dialog = await openShips(
        t,
        selected: ['missing', 'carrack'],
        retained: [fleet.first],
        available: false,
      );
      expect(inSlot(0, '舰船暂不可用（可取消选择）'), findsOneWidget);
      expect(find.textContaining('请先在个人机库'), findsOneWidget);
      await tap(t, slot(0));
      await tap(t, favorite('slot-remove-0'));
      expect(inSlot(1, '克拉克'), findsOneWidget);
      await tap(t, keyed('profile-favorites-apply'));
      expect(await dialog.result, ['carrack']);
    },
  );

  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets(
      '800x600 $mode no overflow, full blocks click but allows replacement',
      (t) async {
        await openShips(
          t,
          size: const Size(800, 600),
          mode: mode,
          selected: fullShips,
        );
        expect(find.text('已选满。先拿出一艘，才能放新的。'), findsOneWidget);
        expect(keyed('profile-favorites-cancel').hitTestable(), findsOneWidget);
        expect(keyed('profile-favorites-apply').hitTestable(), findsOneWidget);
        await t.ensureVisible(favorite('arrow'));
        await t.pumpAndSettle();
        await tap(t, favorite('arrow'));
        expect(order('arrow', 1), findsNothing);
        await drop(t, await carry(t, favorite('arrow'), slot(0)));
        expect(inSlot(0, '箭矢'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  }
}
