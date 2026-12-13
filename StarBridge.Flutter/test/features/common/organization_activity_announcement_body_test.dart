import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart'
    show chatVisualFile, loadFonts, size;

const _bodyKey = Key('activity-announcement-body');
const _toggleKey = Key('activity-announcement-body-toggle');

String _body(int lines) => List.generate(
  lines,
  (index) => '第${index + 1}段：本周一起练习编队，请提前查看活动安排。',
).join('\n');

Future<Finder> _show(
  WidgetTester tester,
  double width,
  String body, {
  Widget? rallyStart,
  TextScaler? textScaler,
  TextStyle? labelLarge,
  ValueNotifier<String>? bodyUpdates,
}) async {
  size(tester, Size(width, 1100));
  final capture = GlobalKey();
  Widget page(String text) => OrganizationActivityPage(
    title: '活动公告示例',
    announcement: (
      title: '本周活动安排',
      body: text,
      attribution: '活动小组',
      open: null,
    ),
    history: () {},
    rallyStart: rallyStart,
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: capture,
      child: scopedApp(
        Builder(
          builder: (context) {
            Widget child = bodyUpdates == null
                ? page(body)
                : ValueListenableBuilder<String>(
                    valueListenable: bodyUpdates,
                    builder: (context, value, child) => page(value),
                  );
            if (labelLarge != null) {
              final theme = Theme.of(context);
              child = Theme(
                data: theme.copyWith(
                  textTheme: theme.textTheme.copyWith(labelLarge: labelLarge),
                  // The product theme bakes labelLarge into the text button
                  // style, so a larger label must reach the button there too.
                  textButtonTheme: TextButtonThemeData(
                    style: theme.textButtonTheme.style?.copyWith(
                      textStyle: WidgetStatePropertyAll(labelLarge),
                    ),
                  ),
                ),
                child: child,
              );
            }
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child,
            );
          },
        ),
        InteractionSuite.standard,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(
    find.byKey(
      Key(
        'activity-layout-${width < 800
            ? 'stacked'
            : width < 1200
            ? 'compact'
            : 'wide'}',
      ),
    ),
    findsOneWidget,
  );
  expect(tester.takeException(), isNull);
  return find.byKey(capture);
}

// The layout's footer is the decorated box with the top white rule.
Finder _footer() => find.byWidgetPredicate((widget) {
  if (widget is! DecoratedBox || widget.decoration is! BoxDecoration) {
    return false;
  }
  final border = (widget.decoration as BoxDecoration).border;
  return border is Border && border.top.color == Colors.white38;
});

Finder _stageViewport() => find
    .ancestor(
      of: find.byKey(_bodyKey),
      matching: find.byType(SingleChildScrollView),
    )
    .first;

void _expectVisibleAboveFooter(WidgetTester tester, Finder finder) {
  expect(finder, findsOneWidget);
  expect(_footer(), findsOneWidget);
  final rect = tester.getRect(finder);
  final viewport = tester.getRect(_stageViewport());
  expect(rect.top, greaterThanOrEqualTo(viewport.top));
  expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
  expect(rect.bottom, lessThan(tester.getTopLeft(_footer()).dy));
}

void _expectCollapsedVisible(WidgetTester tester, String text) {
  final body = find.byKey(_bodyKey);
  final toggle = find.byKey(_toggleKey);
  final widget = tester.widget<Text>(body);
  expect(widget.data, text);
  expect(widget.maxLines, greaterThanOrEqualTo(1));
  expect(widget.maxLines, lessThan(60));
  expect(widget.overflow, TextOverflow.ellipsis);
  expect(toggle, findsOneWidget);
  expect(
    find.descendant(of: toggle, matching: find.text('展开全文')),
    findsOneWidget,
  );
  expect(toggle.hitTestable(), findsOneWidget);
  // The nearest column contains both the body and toggle, including the
  // Align around the button. Checking only the Text can miss a clipped toggle.
  final collapsed = find
      .ancestor(of: body, matching: find.byType(Column))
      .first;
  expect(find.descendant(of: collapsed, matching: toggle), findsOneWidget);
  _expectVisibleAboveFooter(tester, body);
  _expectVisibleAboveFooter(tester, collapsed);
  _expectVisibleAboveFooter(tester, toggle);
  final scrollable = find
      .descendant(of: _stageViewport(), matching: find.byType(Scrollable))
      .first;
  expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
}

Future<void> _capture(WidgetTester tester, Finder finder, String name) async {
  if ((Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isEmpty) {
    return;
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(finder);
  final written = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = chatVisualFile(name);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      return true;
    } finally {
      image.dispose();
    }
  });
  expect(written, isTrue);
}

void main() {
  setUpAll(loadFonts);

  for (final (width, layout) in [(1450.0, 'wide'), (760.0, 'stacked')]) {
    testWidgets('$layout rally stays visible below a long announcement', (
      tester,
    ) async {
      final text = _body(60);
      final rally = SizedBox(
        height: 120,
        width: double.infinity,
        child: FilledButton(onPressed: () {}, child: const Text('发起召集')),
      );
      await _show(tester, width, text, rallyStart: rally);
      _expectCollapsedVisible(tester, text);
      _expectVisibleAboveFooter(tester, find.byWidget(rally));
      expect(find.text('发起召集').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('$layout medium announcement fits in full without a toggle', (
      tester,
    ) async {
      final text = _body(8);
      final capture = await _show(tester, width, text);
      final body = tester.widget<Text>(find.text(text));
      expect(body.data, text);
      expect(body.maxLines, isNull);
      expect(body.key, _bodyKey);
      expect(find.byKey(_toggleKey), findsNothing);
      if (layout == 'wide') {
        await _capture(tester, capture, 'announce-wide-fit.png');
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
      '$layout long announcement uses space and expands then collapses',
      (tester) async {
        final text = _body(60);
        final capture = await _show(tester, width, text);
        final body = find.text(text);
        final toggle = find.byKey(_toggleKey);
        final collapsed = tester.widget<Text>(body);
        expect(collapsed.data, text);
        expect(collapsed.maxLines, greaterThan(4));
        expect(collapsed.key, _bodyKey);
        expect(collapsed.maxLines, lessThan(60));
        expect(collapsed.overflow, TextOverflow.ellipsis);
        expect(toggle, findsOneWidget);
        expect(
          find.descendant(of: toggle, matching: find.text('展开全文')),
          findsOneWidget,
        );
        expect(toggle.hitTestable(), findsOneWidget);
        final footer = _footer();
        expect(footer, findsOneWidget);
        expect(
          tester.getBottomLeft(body).dy,
          lessThan(tester.getTopLeft(footer).dy),
        );
        // Also check the actual scroll viewport: stacked shelves start above the footer.
        final viewport = find
            .ancestor(of: body, matching: find.byType(SingleChildScrollView))
            .first;
        expect(
          tester.getBottomLeft(body).dy,
          lessThanOrEqualTo(tester.getBottomLeft(viewport).dy),
        );
        await _capture(tester, capture, 'announce-$layout-long.png');

        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(body).maxLines, isNull);
        expect(tester.widget<Text>(body).data, text);
        expect(
          find.descendant(of: toggle, matching: find.text('收起')),
          findsOneWidget,
        );
        if (layout == 'wide') {
          await _capture(tester, capture, 'announce-wide-expanded.png');
        }
        // The expanded body scrolls; reach its collapse button through that scroll view.
        await tester.ensureVisible(toggle);
        await tester.pumpAndSettle();
        expect(toggle.hitTestable(), findsOneWidget);
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(tester.widget<Text>(body).maxLines, collapsed.maxLines);
        expect(tester.widget<Text>(body).overflow, TextOverflow.ellipsis);
        expect(
          find.descendant(of: toggle, matching: find.text('展开全文')),
          findsOneWidget,
        );
        expect(
          tester.getBottomLeft(body).dy,
          lessThan(tester.getTopLeft(footer).dy),
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('scaled announcement keeps toggle and history above the footer', (
    tester,
  ) async {
    final text = _body(60);
    // Cover the product theme and a larger labelLarge whose scaled button
    // exceeds 32px, so fixed-height reservation cannot silently pass.
    for (final labelLarge in [
      null,
      const TextStyle(fontSize: 24, height: 1.5),
    ]) {
      await _show(
        tester,
        1450,
        text,
        textScaler: TextScaler.linear(1.6),
        labelLarge: labelLarge,
      );
      expect(
        MediaQuery.textScalerOf(tester.element(find.byKey(_bodyKey))).scale(10),
        16,
      );
      _expectCollapsedVisible(tester, text);
      final history = find.widgetWithText(TextButton, '全部公告 ›');
      _expectVisibleAboveFooter(tester, history);
      expect(history.hitTestable(), findsOneWidget);
      if (labelLarge != null) {
        expect(tester.getSize(find.byKey(_toggleKey)).height, greaterThan(32));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('compact long announcement and its toggle fit above the footer', (
    tester,
  ) async {
    final text = _body(60);
    await _show(tester, 1000, text);
    _expectCollapsedVisible(tester, text);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an updated announcement collapses the expanded body', (
    tester,
  ) async {
    final updates = ValueNotifier(_body(60));
    addTearDown(updates.dispose);
    await _show(tester, 1450, updates.value, bodyUpdates: updates);
    final pageState = tester.state(find.byType(OrganizationActivityPage));
    _expectCollapsedVisible(tester, updates.value);
    await tester.tap(find.byKey(_toggleKey));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(_bodyKey)).maxLines, isNull);
    expect(
      find.descendant(of: find.byKey(_toggleKey), matching: find.text('收起')),
      findsOneWidget,
    );

    updates.value = _body(60).replaceAll('本周', '下周');
    await tester.pumpAndSettle();
    expect(
      tester.state(find.byType(OrganizationActivityPage)),
      same(pageState),
    );
    expect(find.text(_body(60)), findsNothing);
    _expectCollapsedVisible(tester, updates.value);
    expect(find.text('收起'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
