import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_control_label.dart';

void main() {
  testWidgets(
    'reserved labels keep bounds but only visible text is discoverable',
    (tester) async {
      const label = Key('control-label');
      const reason = '仅可复制一条';
      const hidden = '隐藏的预留文案';

      for (final scale in [1.0, 1.5]) {
        for (final width in [80.0, 240.0]) {
          Widget app(String text) => MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: width),
                    child: MarketControlLabel(
                      text,
                      key: label,
                      reserve: const [reason, hidden],
                    ),
                  ),
                ),
              ),
            ),
          );

          await tester.pumpWidget(app(''));
          await tester.pumpAndSettle();
          final rect = tester.getRect(find.byKey(label));
          expect(rect.width, greaterThan(0));
          expect(rect.height, greaterThan(0));
          expect(find.text(reason, skipOffstage: false), findsNothing);
          expect(find.bySemanticsLabel(RegExp(reason)), findsNothing);

          await tester.pumpWidget(app(reason));
          await tester.pumpAndSettle();
          expect(find.text(reason, skipOffstage: false), findsOneWidget);
          expect(tester.getSemantics(find.text(reason)).label, reason);
          expect(find.bySemanticsLabel(RegExp(hidden)), findsNothing);
          expect(tester.getRect(find.byKey(label)), rect);

          await tester.pumpWidget(app(''));
          await tester.pumpAndSettle();
          expect(find.text(reason, skipOffstage: false), findsNothing);
          expect(find.bySemanticsLabel(RegExp(reason)), findsNothing);
          expect(tester.getRect(find.byKey(label)), rect);
          expect(find.text(hidden, skipOffstage: false), findsNothing);
          expect(find.bySemanticsLabel(RegExp(hidden)), findsNothing);
          expect(tester.takeException(), isNull);
        }
      }
    },
    // Let testWidgets release its handle before its end-of-test leak check;
    // addTearDown runs after that check and is too late for a manual handle.
    semanticsEnabled: true,
  );
}
