import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_expandable_text.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

final textFitLongBody = List.generate(
  12,
  (i) => '第${i + 1}行正文，继续阅读这段说明。',
).join('\n');
const textFitShortBody = '简短说明。';

/// Long enough to fold even where a page gives the body a share of the
/// window.
final textFitVeryLongBody = List.generate(
  60,
  (i) => '第${i + 1}行正文，继续阅读这段说明。',
).join('\n');

Widget textFitApp(Widget child) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('zh', 'CN'),
  ),
  home: Scaffold(body: child),
);

/// Checks the rendered Text contract: merely finding the string also finds
/// an ellipsized Text, so it cannot establish that the whole body is shown.
Future<void> expectTextFitBody(
  WidgetTester tester,
  String body, {
  required int collapsedLines,
  bool long = true,
  bool roomy = false,
  Finder? within,
}) async {
  // Localizations load asynchronously; the first frame can be empty.
  await tester.pumpAndSettle();
  final component = find.byWidgetPredicate(
    (widget) => widget is StarBridgeExpandableText && widget.text == body,
  );
  final target = within == null
      ? component
      : find.descendant(of: within, matching: component);
  expect(target, findsOneWidget);
  final text = find.descendant(of: target, matching: find.text(body));
  final expand = find.descendant(of: target, matching: find.text('展开全文'));
  final collapse = find.descendant(of: target, matching: find.text('收起'));
  if (!long) {
    expect(tester.widget<Text>(text).maxLines, isNull);
    expect(expand, findsNothing);
    expect(collapse, findsNothing);
    return;
  }
  final folded = tester.widget<Text>(text).maxLines;
  // A roomy body (viewportShare) folds at no fewer lines than the default,
  // and more when the window has room.
  roomy
      ? expect(folded, greaterThan(collapsedLines))
      : expect(folded, collapsedLines);
  expect(expand, findsOneWidget);
  await tester.ensureVisible(expand);
  await tester.tap(expand);
  await tester.pumpAndSettle();
  expect(tester.widget<Text>(text).maxLines, isNull);
  expect(tester.widget<Text>(text).overflow, isNull);
  expect(collapse, findsOneWidget);
  expect(expand, findsNothing);
  expect(tester.takeException(), isNull);
}
