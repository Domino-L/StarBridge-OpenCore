import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

// 0.7.4 TODO 42 R1: the scan ▲/▼ overlay option of SuiteCounter. With the
// option the mark takes no layout width, so the label after the number stays
// put; without it the inline mark and the held brackets keep their original
// geometry (every existing caller, e.g. chat unread counts).

const _palette = InteractionPalette(
  brightness: Brightness.dark,
  accent: Color(0xFF4CB2F5),
  accentBright: Color(0xFF87CEFF),
  onAccent: Color(0xFF071925),
  selectedFill: Color(0xFF173348),
  surface: Color(0xFF0B1217),
  raised: Color(0xFF18242C),
  border: Color(0xFF4C616E),
  textPrimary: Color(0xFFE7EEF2),
  textSecondary: Color(0xFF93A4AE),
  textDisabled: Color(0xFF5A6A74),
  focusRing: Color(0xFF87CEFF),
  success: Color(0xFF3ED59A),
  onSuccess: Color(0xFF06261A),
  danger: Color(0xFFF26D75),
  onDanger: Color(0xFF2A0709),
  warning: Color(0xFFF5B544),
);

const _counter = ValueKey('counter');
const _label = ValueKey('label');

Widget _host(
  int value, {
  required bool overlay,
  TextDirection direction = TextDirection.ltr,
}) => MaterialApp(
  home: Directionality(
    textDirection: direction,
    child: Scaffold(
      body: InteractionScope(
        data: const InteractionData(
          suite: InteractionSuite.scan,
          palette: _palette,
        ),
        child: Align(
          alignment: AlignmentDirectional.topStart,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SuiteCounter(
                key: _counter,
                value: value,
                coalesceDataUpdates: true,
                markerOverlay: overlay,
                style: const TextStyle(fontSize: 20),
              ),
              const Text('online', key: _label),
            ],
          ),
        ),
      ),
    ),
  ),
);

Rect _rect(WidgetTester tester, Finder finder) => tester.getRect(finder);

void main() {
  for (final direction in TextDirection.values) {
    testWidgets('overlay ($direction): same-width update keeps the label and '
        'the counter width; the mark sits after the logical end', (
      tester,
    ) async {
      await tester.pumpWidget(_host(12, overlay: true, direction: direction));
      await tester.pumpAndSettle();
      final label = _rect(tester, find.byKey(_label));
      final counter = _rect(tester, find.byKey(_counter));
      await tester.pumpWidget(_host(13, overlay: true, direction: direction));
      await tester.pump(const Duration(milliseconds: 100));
      final mark = find.byKey(const ValueKey('suite-counter-mark'));
      expect(mark, findsOneWidget);
      expect(find.byIcon(Icons.arrow_drop_up), findsNothing);
      expect(_rect(tester, find.byKey(_label)), label);
      expect(_rect(tester, find.byKey(_counter)), counter);
      final number = _rect(tester, find.text('13'));
      final markRect = _rect(tester, mark);
      expect(markRect.size, const Size(6, 5));
      if (direction == TextDirection.ltr) {
        expect(markRect.left, greaterThanOrEqualTo(number.right));
      } else {
        expect(markRect.right, lessThanOrEqualTo(number.left));
      }
      await tester.pumpAndSettle();
    });
  }

  testWidgets('without the option: inline mark 4 px after the number, 18 px '
      'icon, counter as wide as number + mark (single and held)', (
    tester,
  ) async {
    await tester.pumpWidget(_host(12, overlay: false));
    await tester.pumpAndSettle();
    final settled = _rect(tester, find.byKey(_counter));
    expect(find.byKey(const ValueKey('suite-counter-mark')), findsNothing);

    Future<void> expectInline(String text) async {
      final number = _rect(tester, find.text(text));
      final icon = _rect(tester, find.byIcon(Icons.arrow_drop_up));
      expect(icon.size, const Size(18, 18));
      expect(icon.left - number.right, moreOrLessEquals(4));
      final counter = _rect(tester, find.byKey(_counter));
      expect(counter.width, moreOrLessEquals(number.width + 4 + 18));
      expect(
        _rect(tester, find.byKey(_label)).left,
        moreOrLessEquals(counter.right),
      );
    }

    // A single change.
    await tester.pumpWidget(_host(13, overlay: false));
    await tester.pump(const Duration(milliseconds: 100));
    await expectInline('13');
    await tester.pumpAndSettle();
    expect(_rect(tester, find.byKey(_counter)), settled);

    // A held run (several changes in a row) keeps the same inline geometry.
    for (var value = 14; value < 18; value++) {
      await tester.pumpWidget(_host(value, overlay: false));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await expectInline('17');
    await tester.pumpAndSettle();
  });
}
