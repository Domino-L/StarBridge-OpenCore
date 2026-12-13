import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../_support/organization_activity_visibility.dart';

// The visibility checks used by the activity page tests must really fail when
// text is cut off, or a passing test proves nothing.
void main() {
  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: KeyedSubtree(key: const Key('area'), child: child),
        ),
      ),
    ),
  );

  testWidgets('a paragraph cut short by its own line limit fails', (
    tester,
  ) async {
    await pump(
      tester,
      const SizedBox(
        width: 80,
        child: Text('一二三四五六七八九十一二三四五六七八九十', maxLines: 1),
      ),
    );
    await expectLater(
      expectPaintedText(
        tester,
        find.byKey(const Key('area')),
        '一二三四五六七八九十一二三四五六七八九十',
      ),
      throwsA(isA<TestFailure>()),
    );
  });

  testWidgets('a paragraph clipped by a short box fails', (tester) async {
    await pump(
      tester,
      const ClipRect(
        child: SizedBox(width: 80, height: 12, child: Text('一二三四五六七八九十')),
      ),
    );
    await expectLater(
      expectPaintedText(tester, find.byKey(const Key('area')), '一二三四五六七八九十'),
      throwsA(isA<TestFailure>()),
    );
  });

  testWidgets('field text cut off vertically fails', (tester) async {
    final controller = TextEditingController(text: '派罗货运');
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await pump(
      tester,
      SizedBox(
        width: 200,
        height: 8,
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            maxHeight: 8,
            child: EditableText(
              controller: controller,
              focusNode: focus,
              style: const TextStyle(fontSize: 18),
              cursorColor: Colors.white,
              backgroundCursorColor: Colors.grey,
            ),
          ),
        ),
      ),
    );
    await expectLater(
      expectFieldText(
        tester,
        find.byKey(const Key('area')),
        find.byKey(const Key('area')),
      ),
      throwsA(isA<TestFailure>()),
    );
  });

  testWidgets('fully visible text passes', (tester) async {
    await pump(tester, const SizedBox(width: 300, child: Text('派罗货运')));
    await expectPaintedText(tester, find.byKey(const Key('area')), '派罗货运');
  });
}
