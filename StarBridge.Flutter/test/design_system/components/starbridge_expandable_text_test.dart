import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_expandable_text.dart';

import '../../support/text_fit_assertions.dart';

const _box = Key('text-fit-box');
const _body = Key('text-fit-body');
const _toggle = Key('text-fit-toggle');

Widget _surface(Widget child) => textFitApp(
  Align(
    alignment: Alignment.topLeft,
    child: SizedBox(width: 260, child: child),
  ),
);

void main() {
  testWidgets('短文本整段显示，没有按钮', (tester) async {
    await tester.pumpWidget(
      _surface(const StarBridgeExpandableText(textFitShortBody)),
    );
    await tester.pumpAndSettle();
    await expectTextFitBody(
      tester,
      textFitShortBody,
      collapsedLines: 3,
      long: false,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('自然高度长文展开、收起', (tester) async {
    await tester.pumpWidget(
      _surface(StarBridgeExpandableText(textFitLongBody)),
    );
    await tester.pumpAndSettle();
    await expectTextFitBody(tester, textFitLongBody, collapsedLines: 3);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(textFitLongBody)).maxLines, 3);
    expect(find.text('展开全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('200 高度自适应，字号 $scale 按钮仍在框内', (tester) async {
      await tester.pumpWidget(
        _surface(
          MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(
              key: _box,
              height: 200,
              child: StarBridgeExpandableText(
                textFitLongBody,
                fitHeight: true,
                textKey: _body,
                toggleKey: _toggle,
                style: const TextStyle(fontSize: 14, height: 1.2),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (scale == 1) {
        expect(tester.widget<Text>(find.byKey(_body)).maxLines, greaterThan(3));
      }
      expect(find.text('展开全文'), findsOneWidget);
      final bounds = tester.getRect(find.byKey(_box));
      final button = tester.getRect(find.byKey(_toggle));
      expect(button.bottom, lessThanOrEqualTo(bounds.bottom));
      expect(button.top, greaterThanOrEqualTo(bounds.top));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('换新文本后恢复截断', (tester) async {
    Widget surface(String body) => _surface(StarBridgeExpandableText(body));
    await tester.pumpWidget(surface(textFitLongBody));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    final next = '$textFitLongBody\n新的末行';
    await tester.pumpWidget(surface(next));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(next)).maxLines, 3);
    expect(find.text('展开全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('详情回调只打开详情，不原地展开', (tester) async {
    var opened = 0;
    final changes = <bool>[];
    await tester.pumpWidget(
      _surface(
        StarBridgeExpandableText(
          textFitLongBody,
          onOpenDetails: () => opened++,
          onExpandedChanged: changes.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(opened, 1);
    expect(changes, isEmpty);
    expect(tester.widget<Text>(find.text(textFitLongBody)).maxLines, 3);
    expect(find.text('收起'), findsNothing);
  });

  testWidgets('展开后总高度不超过 maxExpandedHeight', (tester) async {
    await tester.pumpWidget(
      _surface(
        StarBridgeExpandableText(
          textFitLongBody,
          key: _box,
          maxExpandedHeight: 120,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(_box)).height, lessThanOrEqualTo(120));
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('展开状态依次回调 true 和 false', (tester) async {
    final changes = <bool>[];
    await tester.pumpWidget(
      _surface(
        StarBridgeExpandableText(
          textFitLongBody,
          onExpandedChanged: changes.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(changes, [true, false]);
  });

  testWidgets('fitHeight 有空间也不超过 maxFitLines', (tester) async {
    await tester.pumpWidget(
      _surface(
        SizedBox(
          height: 400,
          child: StarBridgeExpandableText(
            textFitVeryLongBody,
            fitHeight: true,
            maxFitLines: 4,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(textFitVeryLongBody)).maxLines, 4);
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('一行都放不下时只显示展开按钮，不溢出', (tester) async {
    await tester.pumpWidget(
      _surface(
        SizedBox(
          height: 34,
          child: StarBridgeExpandableText(textFitLongBody, fitHeight: true),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(textFitLongBody), findsNothing);
    expect(find.text('展开全文'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    // Expanded inside the same 34px: the text scrolls, nothing overflows.
    expect(find.text(textFitLongBody), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fitHeight 整段放得下时不受 maxFitLines 限制', (tester) async {
    final six = List.generate(6, (i) => '第${i + 1}行。').join('\n');
    await tester.pumpWidget(
      _surface(
        SizedBox(
          height: 400,
          child: StarBridgeExpandableText(six, fitHeight: true, maxFitLines: 4),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.text(six)).maxLines, isNull);
    expect(find.text('展开全文'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
