import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/help_support_strings.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_caps.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_layouts.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_page.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'key_bindings_sample.dart';

Finder byId(String id) => find.byKey(Key(id));

Future<void> showPage(WidgetTester tester, Size window) async {
  size(tester, window);
  await tester.pumpWidget(app(KeyBindingsPage(port: SampleKeyBindings())));
  await tester.pumpAndSettle();
}

Finder shortLabels() => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('key-short-'),
);

void checkLabels(WidgetTester tester) {
  final labels = shortLabels();
  expect(labels.evaluate().length, greaterThan(10));
  for (final text in tester.widgetList<Text>(labels)) {
    final token = (text.key! as ValueKey<String>).value.substring(
      'key-short-'.length,
    );
    final cap = tester.getRect(byId('key-cap-$token')).inflate(.5);
    final paragraph = tester.renderObject<RenderParagraph>(
      find.byKey(text.key!),
    );
    expect(text.maxLines, 1);
    expect(text.softWrap, false);
    expect(paragraph.didExceedMaxLines, isFalse, reason: token);
    final value = text.data!;
    expect(value.runes.length, inInclusiveRange(2, 4), reason: value);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: value.length),
    );
    expect(boxes, isNotEmpty);
    for (final box in boxes) {
      final glyphs = box.toRect();
      expect(
        cap.contains(paragraph.localToGlobal(glyphs.topLeft)),
        isTrue,
        reason: value,
      );
      expect(
        cap.contains(paragraph.localToGlobal(glyphs.bottomRight)),
        isTrue,
        reason: value,
      );
    }
  }
}

void main() {
  test('export and write disclosures stay separate', () {
    expect(keyBindingsNoticeZhCnExport, contains('星海舰桥不写入游戏文件夹'));
    expect(keyBindingsNoticeZhCnWrite, contains('写之前会把原文件备份到同一文件夹'));
    expect(keyBindingsNoticeZhCnWriteLimit, contains('只改 actionmaps.xml 里的按键'));
    expect(rsiToolNoticeZhCnBody, contains(keyBindingsNoticeZhCnRead));
    expect(rsiToolNoticeZhCnBody, isNot(contains(keyBindingsNoticeZhCnWrite)));
  });
  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en', 'US'),
  ]) {
    test('physical legends and localized single-key labels $locale', () {
      final strings = AppStrings.resolve(locale);
      for (final layout in keyboardLayouts.values) {
        for (final spec in layout.keys) {
          expect(
            keyCapLegend(strings, spec.token),
            matches(RegExp(r'^[ -~←↑→↓]+$')),
            reason: spec.token,
          );
        }
      }
      expect(keyCapLegend(strings, 'backspace'), 'Backspace');
      expect(keyCapLegend(strings, 'lshift'), 'LShift');
      expect(keyCapLegend(strings, 'apps'), 'Menu');
      expect(
        keyBindingCapLabel(strings, 'v_toggle_landing_system'),
        locale.languageCode == 'en' ? 'Gear' : '起落架',
      );
    });
  }
  for (final window in const [Size(1920, 1080), Size(1600, 800)]) {
    testWidgets('keyboard, sticky headings and six visible rows $window', (
      tester,
    ) async {
      await showPage(tester, window);
      expect(tester.takeException(), isNull);
      expect(
        find.descendant(
          of: byId('key-bindings-channel'),
          matching: find.text('LIVE'),
        ),
        findsWidgets,
      );
      final list = byId('key-bindings-list');
      final board = byId('key-bindings-keyboard');
      expect(tester.getRect(list).right, lessThan(tester.getRect(board).left));
      checkLabels(tester);
      await tester.tap(byId('key-bindings-expand'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final rect = tester.getRect(list);
      expect(rect.width, closeTo(640, 1));
      expect(rect.bottom, lessThanOrEqualTo(window.height + .5));
      expect(tester.getRect(board).bottom, lessThan(rect.top));
      expect(tester.getRect(board).center.dx, closeTo(window.width / 2, 1));
      final key = tester.getSize(byId('key-cap-g'));
      expect(key.width, closeTo(key.height, .1));
      for (final id in [
        'v_toggle_landing_system',
        'v_toggle_all_doors',
        'v_flightready',
        'v_space_brake',
        'v_vtol_toggle',
        'v_autoland',
      ]) {
        final row = tester.getRect(byId('key-binding-$id'));
        expect(row.top, greaterThanOrEqualTo(rect.top - .5));
        expect(row.bottom, lessThanOrEqualTo(rect.bottom + .5));
      }
      final top = tester.getTopLeft(find.text('动作'));
      await tester.drag(list, const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('动作')), top);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('1600×800 expanded keyboard leaves actions in the list', (
    tester,
  ) async {
    await showPage(tester, const Size(1600, 800));
    await tester.tap(byId('key-bindings-expand'));
    await tester.pumpAndSettle();
    expect(byId('key-legend-g'), findsOneWidget);
    expect(shortLabels(), findsNothing);
    expect(
      find.descendant(
        of: byId('key-bindings-list'),
        matching: find.textContaining('起落架'),
      ),
      findsWidgets,
    );
  });
  testWidgets('1920×1080 expanded keyboard shows action names on keys', (
    tester,
  ) async {
    await showPage(tester, const Size(1920, 1080));
    await tester.tap(byId('key-bindings-expand'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: byId('key-cap-g'), matching: find.text('起落架')),
      findsOneWidget,
    );
    checkLabels(tester);
  });
  testWidgets('search rows and details use the same keyboard legends', (
    tester,
  ) async {
    await showPage(tester, const Size(1920, 1080));
    await tester.tap(byId('key-bindings-expand'));
    await tester.pumpAndSettle();
    for (final (id, legend, old) in const [
      ('v_space_brake', 'Space', '空格'),
      ('v_afterburner', 'LShift', '左 Shift'),
      ('v_atc_request', 'LAlt + N', '左 Alt + N'),
    ]) {
      await tester.enterText(byId('key-bindings-search'), legend);
      await tester.pumpAndSettle();
      final row = byId('key-binding-$id');
      expect(
        find.descendant(of: row, matching: find.text(legend)),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      final detail = byId('key-bindings-detail');
      expect(
        find.descendant(of: detail, matching: find.text(legend)),
        findsNWidgets(2),
      );
      for (final area in [row, detail]) {
        expect(
          find.descendant(of: area, matching: find.textContaining(old)),
          findsNothing,
        );
      }
    }
  });
  testWidgets('selection, sharing, trigger and group folding', (tester) async {
    await showPage(tester, const Size(1920, 1080));
    await tester.tap(byId('key-bindings-expand'));
    await tester.pumpAndSettle();
    final title = byId('key-bindings-detail-name');
    await tester.tap(byId('key-binding-v_toggle_landing_system'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, '收放起落架');
    expect(
      tester.getTopLeft(title).dx,
      greaterThan(tester.getRect(byId('key-bindings-list')).right),
    );
    expect(find.textContaining('「放下物品」也使用 G'), findsOneWidget);
    expect(find.textContaining('「使用物品」也使用'), findsNothing);
    Finder detailText(String value) => find.descendant(
      of: byId('key-bindings-detail'),
      matching: find.text(value),
    );
    expect(detailText('未知'), findsNothing);
    expect(detailText('单击'), findsOneWidget);
    expect(
      tester.getCenter(detailText('N')).dx,
      lessThan(tester.getCenter(detailText('G')).dx),
    );
    await tester.tap(byId('key-binding-v_space_brake'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, '空间刹车');
    expect(detailText('Space'), findsNWidgets(2));
    expect(detailText('空格'), findsNothing);
    expect(
      find.descendant(
        of: byId('key-bindings-detail'),
        matching: find.text('按住'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('「放下物品」'), findsNothing);
    await tester.tap(byId('key-group-spaceship_movement'));
    await tester.pumpAndSettle();
    expect(byId('key-binding-v_space_brake'), findsNothing);
  });
  testWidgets('help names the settings page', (tester) async {
    size(tester, const Size(1600, 1000));
    await tester.pumpWidget(app(keyBindingsHelp()));
    await tester.pumpAndSettle();
    expect(find.textContaining('2. 按键设置'), findsOneWidget);
  });
}
