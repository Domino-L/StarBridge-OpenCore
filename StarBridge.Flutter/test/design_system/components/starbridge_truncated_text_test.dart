import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_truncated_text.dart';

import '../../support/text_fit_assertions.dart';

import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';

Widget _surface(Widget child) => textFitApp(
  Align(
    alignment: Alignment.topLeft,
    child: SizedBox(width: 200, child: child),
  ),
);

// The original Text remains in the tree even when clipped. Only an unbounded
// RichText with the same content proves the tooltip's full-text overlay exists.
Finder _fullTextOverlay(String text) => find.byWidgetPredicate(
  (widget) =>
      widget is RichText &&
      widget.text.toPlainText() == text &&
      widget.maxLines == null,
);

/// The suite hint carrying [message] (StarBridgeTooltip, not Material's).
Finder _hint(String message) => find.byWidgetPredicate(
  (widget) => widget is StarBridgeTooltip && widget.message == message,
);

void main() {
  testWidgets('短文本没有提示和焦点停靠，保留指定行数', (tester) async {
    await tester.pumpWidget(
      _surface(const StarBridgeTruncatedText(textFitShortBody, maxLines: 2)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(StarBridgeTooltip), findsNothing);
    expect(tester.widget<Text>(find.text(textFitShortBody)).maxLines, 2);
    expect(
      find.descendant(
        of: find.byType(StarBridgeTruncatedText),
        matching: find.byType(Focus),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('长文本悬停后浮层显示全文', (tester) async {
    await tester.pumpWidget(
      _surface(StarBridgeTruncatedText(textFitLongBody, maxLines: 2)),
    );
    await tester.pumpAndSettle();
    expect(_hint(textFitLongBody), findsOneWidget);
    expect(tester.widget<Text>(find.text(textFitLongBody)).maxLines, 2);
    expect(_fullTextOverlay(textFitLongBody), findsNothing);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(700, 500));
    await mouse.moveTo(tester.getCenter(find.text(textFitLongBody)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(_fullTextOverlay(textFitLongBody), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab 进入截断正文显示全文，离开后收起', (tester) async {
    final before = FocusNode();
    final after = FocusNode();
    addTearDown(before.dispose);
    addTearDown(after.dispose);
    await tester.pumpWidget(
      _surface(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              focusNode: before,
              onPressed: () {},
              child: const Text('前一项'),
            ),
            StarBridgeTruncatedText(textFitLongBody, maxLines: 2),
            TextButton(
              focusNode: after,
              onPressed: () {},
              child: const Text('后一项'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    before.requestFocus();
    await tester.pumpAndSettle();
    expect(before.hasFocus, isTrue);
    expect(_fullTextOverlay(textFitLongBody), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    // The open hint shows the same text (in an overlay portal under the
    // same widget); the body is the one still cut to two lines.
    final textContext = tester.element(
      find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.data == textFitLongBody &&
            widget.maxLines == 2,
      ),
    );
    expect(Focus.of(textContext).hasPrimaryFocus, isTrue);
    expect(_fullTextOverlay(textFitLongBody), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(after.hasPrimaryFocus, isTrue);
    expect(_fullTextOverlay(textFitLongBody), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('文字放大到 1.6 后由完整显示变成截断提示', (tester) async {
    const body = '这段说明在正常字号下可以完整显示。';
    Widget surface(double scale) => _surface(
      MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: const StarBridgeTruncatedText(
          body,
          maxLines: 2,
          style: TextStyle(fontSize: 16),
        ),
      ),
    );
    await tester.pumpWidget(surface(1));
    await tester.pumpAndSettle();
    expect(find.byType(StarBridgeTooltip), findsNothing);
    expect(tester.widget<Text>(find.text(body)).maxLines, 2);
    expect(
      tester.renderObject<RenderParagraph>(find.text(body)).didExceedMaxLines,
      isFalse,
    );

    await tester.pumpWidget(surface(1.6));
    await tester.pumpAndSettle();
    expect(_hint(body), findsOneWidget);
    expect(tester.widget<Text>(find.text(body)).maxLines, 2);
    expect(
      tester.renderObject<RenderParagraph>(find.text(body)).didExceedMaxLines,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });
}
