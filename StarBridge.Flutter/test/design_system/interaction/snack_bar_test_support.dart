import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar_readout.dart';

final snackBarSurface = find.byWidgetPredicate(
  (widget) => widget is Material && widget.shape is StarBridgeSnackBarBrackets,
);

Color snackBarBracketColor(WidgetTester tester) =>
    (tester.widget<Material>(snackBarSurface).shape!
            as StarBridgeSnackBarBrackets)
        .color;

Future<void> expectTimedReadout(
  WidgetTester tester, {
  required ActionTone tone,
  Duration duration = const Duration(seconds: 4),
}) async {
  final icon = find.byType(StarBridgeSnackBarStatusIcon);
  expect(icon, findsOneWidget);
  expect(
    snackBarBracketColor(tester),
    starBridgeSnackBarColor(Theme.of(tester.element(icon)), tone),
  );
  expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, duration);
  await tester.pump(duration - const Duration(milliseconds: 350));
  expect(snackBarSurface, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  expect(snackBarSurface, findsNothing);
}
