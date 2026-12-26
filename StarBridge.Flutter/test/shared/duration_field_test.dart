import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_custom_dialog.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_holiday.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/appearance/appearance_scope.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_choice_chip.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/shared/clock_field.dart';
import 'package:starbridge_flutter/shared/duration_field.dart';

import 'package:starbridge_flutter/features/tools/exec_hangar_monitor_panel.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show SuitePressable;

import '../design_system/interaction/interaction_batch3aa_test.dart'
    show open, select;
import '../features/tools/exec_hangar_presets.dart';
import 'clock_field_test.dart' show pickClock;
import '../features/friends/social_layout_test.dart' show loadFonts;

Future<void> _mount(
  WidgetTester tester, {
  double width = 360,
  double scale = 1,
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode mode = AppearanceMode.dark,
  bool xmas = false,
  InteractionSuite suite = InteractionSuite.standard,
  int? initial,
  bool withClock = false,
  Widget? content,
  ValueChanged<int>? onConfirm,
}) async {
  final layers = menuAppearanceLayers(xmas ? 'xmas' : null);
  expect(layers.holidayActive, xmas);
  final tokens = layers.tokensFor(
    StyleRegistry().resolve(AppPreferences.defaults.designStyleId, mode).tokens,
  );
  final root = AppearanceScope(
    layers: layers,
    child: MaterialApp(
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(tokens, locale, interactionSuite: suite),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: StarBridgeInteractionConfiguration(suite: suite, child: child!),
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (withClock)
                  StarBridgeClockField(
                    keyPrefix: 'clock',
                    value: '03:00',
                    onChanged: (_) {},
                  ),
                Flexible(
                  child:
                      content ??
                      GlobalQuietCustomForm(
                        initial: initial == null
                            ? null
                            : GlobalQuietDuration.minutes(initial),
                        now: () => DateTime(2026, 12, 15, 10),
                        onCancel: () {},
                        onConfirm: (selection) =>
                            onConfirm?.call(selection.duration.minutes!),
                      ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  // Capture diagnostics while the offending render objects are still mounted.
  final previous = FlutterError.onError;
  final errors = <String>[];
  try {
    FlutterError.onError = (details) => errors.add(details.toString());
    await tester.pumpWidget(root);
    await tester.pumpAndSettle();
  } finally {
    FlutterError.onError = previous;
  }
  if (errors.isNotEmpty) fail(errors.join('\n\n'));
}

Finder _field(String part) => find.byKey(ValueKey('quiet-$part'));

void _expectBalancedRows(Iterable<List<Rect>> rows) {
  if (rows.length < 2) return;
  final counts = rows.map((row) => row.length).toList();
  final sorted = counts.toList()..sort();
  expect(sorted.last - sorted.first, lessThanOrEqualTo(1), reason: '$counts');
  expect(counts, orderedEquals(sorted.reversed));
}

void main() {
  setUpAll(loadFonts);

  for (final suite in [InteractionSuite.scan, InteractionSuite.standard]) {
    for (final (width, scale, stacked) in [
      (272.0, 1.6, true),
      (280.0, 1.6, true),
      (360.0, 1.0, false),
    ]) {
      testWidgets('quiet modes at $width scale $scale in $suite', (
        tester,
      ) async {
        await _mount(
          tester,
          width: width + 28,
          scale: scale,
          locale: const Locale('en'),
          suite: suite,
        );
        const labels = ['For a duration', 'Until a time'];
        final form = tester.element(find.byType(GlobalQuietCustomForm));
        final theme = Theme.of(form).textTheme;
        final native = suite == InteractionSuite.standard;
        final style = native ? theme.labelLarge! : theme.bodySmall!;
        final rects = <Rect>[];
        for (final (index, label) in labels.indexed) {
          final text = find.text(label);
          final paragraph = tester.renderObject<RenderParagraph>(text);
          expect(paragraph.text.style!.fontSize, style.fontSize);
          expect(paragraph.textScaler, MediaQuery.textScalerOf(form));
          expect(
            paragraph.textScaler.scale(style.fontSize!),
            closeTo(scale * style.fontSize!, .001),
          );
          // A FittedBox can shrink both axes without changing the text scaler.
          final transform = paragraph.getTransformTo(null);
          expect(transform.entry(0, 0), 1);
          expect(transform.entry(1, 1), 1);
          expect(paragraph.didExceedMaxLines, isFalse);
          final option = find.bySemanticsLabel(label);
          final node = tester.getSemantics(option);
          expect(node.flagsCollection.isInMutuallyExclusiveGroup, isTrue);
          expect(node.value, '${index + 1} / 2');
          expect(
            node.flagsCollection.isSelected,
            index == 0 ? Tristate.isTrue : Tristate.isFalse,
          );
          if (stacked) {
            expect(node.rect.width, closeTo(native ? width : width - 6, .01));
          }
          rects.add(tester.getRect(text));
        }
        if (stacked) {
          expect(rects.first.bottom, lessThanOrEqualTo(rects.last.top));
        } else {
          expect(rects.first.right, lessThanOrEqualTo(rects.last.left));
          expect(rects.first.center.dy, closeTo(rects.last.center.dy, 1));
        }
        Focus.of(tester.element(find.text(labels.first))).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(
          stacked
              ? LogicalKeyboardKey.arrowDown
              : LogicalKeyboardKey.arrowRight,
        );
        await tester.pumpAndSettle();
        expect(_field('deadline'), findsOneWidget);
        expect(
          tester
              .getSemantics(find.bySemanticsLabel(labels.last))
              .flagsCollection
              .isSelected,
          Tristate.isTrue,
        );
        await tester.sendKeyEvent(
          stacked ? LogicalKeyboardKey.arrowUp : LogicalKeyboardKey.arrowLeft,
        );
        await tester.pumpAndSettle();
        expect(find.byType(StarBridgeDurationField), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('duration uses the clock theme and focus ring in $mode', (
      tester,
    ) async {
      await _mount(tester, withClock: true, mode: mode);
      InputDecorator decorator(Finder parent) => tester.widget<InputDecorator>(
        find.descendant(of: parent, matching: find.byType(InputDecorator)),
      );
      final clock = decorator(find.byKey(const Key('clock-hour'))).decoration;
      final tokens = tester.element(_field('hours')).tokens;
      for (final part in ['hours', 'minutes']) {
        final field = _field(part);
        final control = _field('$part-control');
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        tester.widget<SuitePressable>(control).focusNode!.requestFocus();
        await tester.pumpAndSettle();
        final focused = decorator(field);
        expect(focused.isFocused, isTrue);
        final input = focused.decoration;
        expect(input.border, clock.border);
        expect(input.enabledBorder, clock.enabledBorder);
        expect(input.focusedBorder, clock.focusedBorder);
        expect(input.focusedBorder!.borderSide.color, tokens.colors.focusRing);
        expect(input.focusedBorder!.borderSide.width, tokens.stroke.focusWidth);
      }
    });
  }

  for (final (locale, hours, minutes, labels) in [
    (
      const Locale('zh', 'CN'),
      '小时',
      '分钟',
      ['30 分', '1 小时', '3 小时', '4 小时', '8 小时'],
    ),
    (
      const Locale('zh', 'TW'),
      '小時',
      '分鐘',
      ['30 分', '1 小時', '3 小時', '4 小時', '8 小時'],
    ),
    (
      const Locale('en'),
      'Hours',
      'Minutes',
      ['30 min', '1 hr', '3 hr', '4 hr', '8 hr'],
    ),
  ]) {
    final realSuite = interactionSuiteFromName(
      AppPreferences.defaults.interactionStyle.name,
    );
    for (final (width, scale, suite, xmas) in {
      for (final w in [272.0, 300.0, 360.0])
        for (final factor in [1.0, 1.3, 1.6]) ...[
          (w, factor, InteractionSuite.scan, true),
          (w, factor, InteractionSuite.scan, false),
          (w, factor, InteractionSuite.standard, false),
        ],
      for (final w in [300.0, 360.0]) ...[
        (w, 1.0, realSuite, true),
        (w, 1.0, realSuite, false),
      ],
      (300.0, 1.6, realSuite, true),
      for (final w in [336.0, 520.0])
        (w, 1.0, InteractionSuite.standard, false),
    }) {
      testWidgets(
        'equal left-aligned preset faces at $width scale $scale $locale $suite xmas=$xmas',
        (tester) async {
          final semantics = tester.ensureSemantics();
          try {
            await _mount(
              tester,
              width: width,
              scale: scale,
              locale: locale,
              suite: suite,
              xmas: xmas,
            );
            final field = find.byType(StarBridgeDurationField);
            expect(field, findsOneWidget);
            expect(
              tester
                  .widget<StarBridgeSelectFormField<int>>(_field('hours'))
                  .decoration
                  .labelText,
              hours,
            );
            expect(
              tester
                  .widget<StarBridgeSelectFormField<int>>(_field('minutes'))
                  .decoration
                  .labelText,
              minutes,
            );
            for (final unit in [hours, minutes]) {
              expect(find.bySemanticsLabel(RegExp(unit)), findsWidgets);
            }
            if (suite != InteractionSuite.standard || xmas) {
              expect(
                tester
                    .widget<StarBridgeChoiceChip>(_field('preset-180'))
                    .selected,
                isTrue,
              );
              expect(
                find.descendant(
                  of: _field('preset-180'),
                  matching: find.byIcon(Icons.check),
                ),
                findsOneWidget,
              );
            }
            var widest = 0.0;
            final rows = <int, List<Rect>>{};
            final bounds = tester.getRect(field);
            final left = tester.getTopLeft(_field('hours')).dx;
            final gap = tester.element(field).tokens.space.xs;
            for (final label in labels) {
              final chip = find.ancestor(
                of: find.text(label),
                matching: find.byType(StarBridgeChoiceChip),
              );
              expect(chip, findsOneWidget);
              expect(find.bySemanticsLabel(label), findsOneWidget);
              final intrinsic = tester
                  .renderObject<RenderBox>(chip)
                  .getMaxIntrinsicWidth(double.infinity);
              if (intrinsic > widest) widest = intrinsic;
              final paragraph = tester.renderObject<RenderParagraph>(
                find.text(label),
              );
              expect(paragraph.maxLines, 1);
              expect(paragraph.softWrap, isFalse);
              final line = TextPainter(
                text: paragraph.text,
                textDirection: paragraph.textDirection,
                textScaler: paragraph.textScaler,
                locale: paragraph.locale,
                strutStyle: paragraph.strutStyle,
                textHeightBehavior: paragraph.textHeightBehavior,
                maxLines: 1,
              )..layout();
              try {
                expect(
                  paragraph.size.height,
                  lessThanOrEqualTo(line.height + .01),
                );
                if (intrinsic <= bounds.width) {
                  expect(
                    paragraph.size.width,
                    greaterThanOrEqualTo(line.width - .01),
                  );
                } else {
                  expect(paragraph.overflow, TextOverflow.ellipsis);
                }
              } finally {
                line.dispose();
              }
              // The native hit target can be wider than the painted Material.
              final rect = tester.getRect(
                suite == InteractionSuite.standard
                    ? find.descendant(of: chip, matching: find.byType(Material))
                    : chip,
              );
              expect(rect.left, greaterThanOrEqualTo(bounds.left - .01));
              expect(rect.right, lessThanOrEqualTo(bounds.right + .01));
              final row = rows.putIfAbsent(rect.center.dy.round(), () => []);
              expect(
                rect.left,
                closeTo(row.isEmpty ? left : row.last.right + gap, .01),
              );
              row.add(rect);
            }
            final first = rows.values.first;
            bool fits(int n) =>
                n * widest.ceilToDouble() + (n - 1) * gap <=
                bounds.width + .001;
            if (!fits(1)) {
              expect(first, hasLength(1));
              expect(rows, hasLength(labels.length));
            } else {
              expect(fits(first.length), isTrue);
            }
            if (rows.length > 1) {
              // Fewer rows would require more columns than can fit.
              expect(fits((labels.length / (rows.length - 1)).ceil()), isFalse);
            }
            _expectBalancedRows(rows.values);
            if (locale == const Locale('zh', 'CN') &&
                suite == InteractionSuite.scan &&
                xmas &&
                width == 360 &&
                scale == 1) {
              expect(
                rows.values.map((row) => row.length),
                anyOf(equals([5]), equals([3, 2])),
              );
            }
            if (!fits(labels.length)) expect(rows.length, greaterThan(1));
            if (fits(labels.length)) expect(rows.length, 1);
            expect(rows.length, (labels.length / first.length).ceil());
            expect(first.last.right, closeTo(bounds.right, .01));
            final last = rows.values.last;
            for (final row in rows.values) {
              if (row == last && row.length == 1) {
                expect(row.single.width, closeTo(bounds.width, .01));
                expect(row.single.left, closeTo(bounds.left, .01));
                continue;
              }
              for (final rect in row) {
                expect(rect.width, closeTo(first.first.width, .01));
              }
            }
          } finally {
            semantics.dispose();
          }
        },
      );
    }
  }

  testWidgets('English quiet presets at minimum width fill the lone last row', (
    tester,
  ) async {
    // 280 是弹窗最窄时的内容宽度。此条件下一定会折行，预期为 2+2+1。
    await _mount(
      tester,
      width: 280,
      scale: 1.6,
      locale: const Locale('en'),
      suite: InteractionSuite.scan,
      xmas: true,
      initial: 180,
    );
    final grid = find.byType(StarBridgeDurationPresets);
    final bounds = tester.getRect(grid);
    expect(tester.getSize(find.byType(GlobalQuietCustomForm)).width, 280);
    final gap = tester.element(grid).tokens.space.xs;
    final cellWidth = (bounds.width - gap) / 2;
    final rows = <int, List<Rect>>{};
    const labels = {
      30: '30 min',
      60: '1 hr',
      180: '3 hr',
      240: '4 hr',
      480: '8 hr',
    };
    expect(
      tester.widget<StarBridgeDurationPresets>(grid).options,
      hasLength(5),
    );
    for (final entry in labels.entries) {
      final chip = _field('preset-${entry.key}');
      expect(
        tester.widget<StarBridgeChoiceChip>(chip).selected,
        entry.key == 180,
      );
      final rect = tester.getRect(chip);
      final row = rows.putIfAbsent(rect.center.dy.round(), () => []);
      final expectedWidth = entry.key == 480 ? bounds.width : cellWidth;
      expect(rect.width, closeTo(expectedWidth, .01));
      expect(
        rect.left,
        closeTo(bounds.left + row.length * (cellWidth + gap), .01),
      );
      row.add(rect);

      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: chip, matching: find.text(entry.value)),
      );
      expect(paragraph.maxLines, 1);
      expect(paragraph.softWrap, isFalse);
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(
        paragraph.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(paragraph.size.width + .01),
      );
    }
    expect(rows.values.map((row) => row.length), orderedEquals([2, 2, 1]));
    expect(
      rows.values.first.first.bottom,
      lessThanOrEqualTo(rows.values.last.first.top),
    );
    _expectBalancedRows(rows.values);
  });

  for (final (count, fill, expected) in [
    (5, false, [2, 2, 1]),
    (5, true, [2, 2, 1]),
    (7, true, [3, 2, 2]),
    (10, true, [3, 3, 2, 2]),
  ]) {
    testWidgets('$count presets balance with fillLoneLastRow=$fill', (
      tester,
    ) async {
      final presets = StarBridgeDurationPresets(
        fillLoneLastRow: fill,
        options: [
          for (var i = 1; i <= count; i++)
            (key: ValueKey(i), value: Duration(hours: i), label: '$i hr'),
        ],
        value: const Duration(hours: 3),
        onChanged: (_) {},
      );
      await _mount(tester, content: presets);
      final grid = find.byType(StarBridgeDurationPresets);
      final gap = tester.element(grid).tokens.space.xs;
      final widest = tester
          .renderObjectList<RenderBox>(find.byType(StarBridgeChoiceChip))
          .map((chip) => chip.getMaxIntrinsicWidth(double.infinity))
          .reduce((a, b) => a > b ? a : b)
          .ceilToDouble();
      final columns = expected.first;
      final width = columns * widest + (columns - 1) * gap;
      await _mount(tester, content: presets, width: width);
      final bounds = tester.getRect(grid);
      expect(bounds.width, width);
      final rows = <int, List<Rect>>{};
      for (final option in presets.options) {
        final rect = tester.getRect(find.byKey(option.key));
        final row = rows.putIfAbsent(rect.center.dy.round(), () => []);
        final full =
            fill && expected.last == 1 && option == presets.options.last;
        expect(rect.width, closeTo(full ? width : widest, .01));
        expect(
          rect.left,
          closeTo(bounds.left + row.length * (widest + gap), .01),
        );
        row.add(rect);
      }
      _expectBalancedRows(rows.values);
      expect(rows.values.map((row) => row.length), orderedEquals(expected));
    });
  }

  testWidgets('narrow duration fields stack without losing the draft', (
    tester,
  ) async {
    final field = StarBridgeDurationField(
      keyPrefix: 'quiet',
      value: 180,
      hoursLabel: 'Hours',
      minutesLabel: 'Minutes',
      onChanged: (_) {},
    );
    for (final width in [360.0, 120.0]) {
      await _mount(
        tester,
        width: width,
        scale: 1.6,
        locale: const Locale('en'),
        suite: InteractionSuite.scan,
        xmas: true,
        content: field,
      );
      final first = tester.getRect(_field('hours'));
      final second = tester.getRect(_field('minutes'));
      if (width == 360) {
        expect(second.left, greaterThan(first.right));
      } else {
        expect(second.top, closeTo(first.bottom + 8, .01));
        expect(second.width, width);
      }
      expect(_list(tester, 'hours').initialValue, 3);
      expect(_list(tester, 'minutes').initialValue, 0);
    }
  });

  for (final suite in [InteractionSuite.standard, InteractionSuite.scan]) {
    testWidgets('oversized duration uses one full-width column in $suite', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        const label = 'Do not disturb for three hours and thirty minutes';
        const selected = Duration(minutes: 210);
        const key = Key('long-duration');
        const other = Key('short-duration');
        await _mount(
          tester,
          width: 300,
          scale: 1.6,
          locale: const Locale('en'),
          suite: suite,
          xmas: suite == InteractionSuite.scan,
          content: StarBridgeDurationPresets(
            options: const [
              (key: key, value: selected, label: label),
              (key: other, value: Duration(hours: 1), label: '1 hr'),
            ],
            value: selected,
            onChanged: (_) {},
          ),
        );
        final chip = find.byKey(key);
        final first = tester.getRect(chip);
        final second = tester.getRect(find.byKey(other));
        expect(
          tester
              .renderObject<RenderBox>(chip)
              .getMaxIntrinsicWidth(double.infinity),
          greaterThan(300),
        );
        expect(first.width, 300);
        expect(second.width, 300);
        expect(second.left, first.left);
        expect(second.top, greaterThan(first.bottom));
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(label),
        );
        expect(paragraph.maxLines, 1);
        expect(paragraph.softWrap, isFalse);
        expect(paragraph.overflow, TextOverflow.ellipsis);
        expect(paragraph.didExceedMaxLines, isTrue);
        expect(find.bySemanticsLabel(label), findsOneWidget);
        final hint = find.ancestor(
          of: chip,
          matching: find.byType(StarBridgeTooltip),
        );
        expect(tester.widget<StarBridgeTooltip>(hint).message, label);
        if (suite == InteractionSuite.scan) {
          expect(tester.getSize(find.byIcon(Icons.check)).width, 14);
        }
      } finally {
        semantics.dispose();
      }
    });
  }

  for (final suite in [InteractionSuite.scan, InteractionSuite.standard]) {
    for (final locale in [
      const Locale('zh', 'CN'),
      const Locale('zh', 'TW'),
      const Locale('en'),
    ]) {
      testWidgets('quiet lists, keyboard and bounds $suite $locale', (
        tester,
      ) async {
        int? saved;
        await _mount(
          tester,
          initial: 10,
          suite: suite,
          locale: locale,
          onConfirm: (v) => saved = v,
        );
        _expectLists();
        expect(_list(tester, 'minutes').initialValue, 10);
        expect(_values(_list(tester, 'minutes')), [10, 0, 15, 30, 45]);
        await tester.tap(_field('confirm'));
        await tester.pumpAndSettle();
        expect(saved, 10);
        for (final minutes in [30, 60, 180, 240, 480]) {
          await tester.tap(_field('preset-$minutes'));
          await tester.pumpAndSettle();
          expect(_list(tester, 'hours').initialValue, minutes ~/ 60);
          expect(_list(tester, 'minutes').initialValue, minutes % 60);
        }
        expect(_values(_list(tester, 'minutes')), clockMinuteSteps);
        await _keyboard(tester, 'quiet-hours', 0);
        expect(_list(tester, 'hours').initialValue, 0);
        await tester.tap(_field('confirm'));
        await tester.pumpAndSettle();
        expect(saved, 10);
        await pickClock(tester, 'quiet', 'minutes', 30);
        await pickClock(tester, 'quiet', 'hours', 24);
        expect(find.textContaining('00 '), findsWidgets);
        expect(_values(_list(tester, 'minutes')), [0]);
        expect(
          tester
              .widget<StarBridgeDurationField>(
                find.byType(StarBridgeDurationField),
              )
              .value,
          1470,
        );
        await tester.tap(_field('confirm'));
        await tester.pumpAndSettle();
        expect(saved, 10);
        await pickClock(tester, 'quiet', 'minutes', 0);
        await tester.tap(_field('confirm'));
        await tester.pumpAndSettle();
        expect(saved, 1440);
      });

      testWidgets('hangar custom lists, keyboard and bounds $suite $locale', (
        tester,
      ) async {
        int? saved;
        await _mount(
          tester,
          suite: suite,
          locale: locale,
          width: 520,
          content: SingleChildScrollView(
            child: ExecHangarMonitorPanel(
              snapshot: null,
              now: DateTime(2026, 12, 15),
              busy: false,
              canStart: true,
              onCommand: (_, minutes, _) => saved = minutes,
            ),
          ),
        );
        await pickClock(tester, 'exec-monitor', 'mode', 0);
        _expectLists();
        const minutes = 'exec-watch-minutes';
        const hours = 'exec-watch-hours';
        StarBridgeSelectFormField<int> list() =>
            tester.widget(execPreset(minutes));
        expect(_values(list()), [for (var m = 0; m < 60; m += 5) m]);
        await _keyboard(tester, minutes, 5, hangar: true);
        expect(list().initialValue, 5);
        await pickClock(tester, 'exec-monitor', 'mode', 120);
        await pickClock(tester, 'exec-monitor', 'mode', 0);
        expect(list().initialValue, 5);
        await pickExecPreset(tester, hours, 24);
        expect(_values(list()), [0]);
        final start = find.byKey(const Key('exec-start'));
        Future<void> submit() async {
          await tester.ensureVisible(start);
          await tester.tap(start);
          await tester.pumpAndSettle();
        }

        await submit();
        expect(saved, isNull);
        await pickExecPreset(tester, minutes, 0);
        await submit();
        expect(saved, 1440);
      });
    }
  }
  testWidgets('five-minute lists retain a stored off-grid minute', (
    tester,
  ) async {
    await _mount(
      tester,
      content: StarBridgeDurationField(
        keyPrefix: 'quiet',
        value: 67,
        hoursLabel: 'Hours',
        minutesLabel: 'Minutes',
        minuteSteps: [for (var m = 0; m < 60; m += 5) m],
        onChanged: (_) {},
      ),
    );
    expect(_list(tester, 'minutes').initialValue, 7);
    expect(_values(_list(tester, 'minutes')).first, 7);
  });
}

StarBridgeSelectFormField<int> _list(WidgetTester tester, String part) =>
    tester.widget(_field(part));

Iterable<int?> _values(StarBridgeSelectFormField<int> field) =>
    field.items!.map((item) => item.value);

void _expectLists() {
  final field = find.byType(StarBridgeDurationField);
  expect(
    find.descendant(of: field, matching: find.byType(TextField)),
    findsNothing,
  );
  final lists = find.descendant(
    of: field,
    matching: find.byType(StarBridgeSelectFormField<int>),
  );
  expect(lists, findsNWidgets(2));
  expect(
    _values(
      lists.first.evaluate().single.widget as StarBridgeSelectFormField<int>,
    ),
    List.generate(25, (i) => i),
  );
}

Future<void> _keyboard(
  WidgetTester tester,
  String id,
  int value, {
  bool hangar = false,
}) async {
  await open(tester, Key(hangar ? id : '$id-control'), 'keyboard');
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(ValueKey<Object>((id, value))));
  await select(tester, id, value, 'keyboard');
  await tester.pumpAndSettle();
}
