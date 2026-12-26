import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

Widget _app(Widget child, [Locale locale = const Locale('zh', 'CN')]) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      home: Scaffold(body: child),
    );

void main() {
  final action = find.byKey(const Key('page-state-failed-action'));
  final note = find.byKey(const Key('page-state-note'));

  for (final (locale, minutes, seconds) in const [
    (Locale('zh', 'CN'), '约 3 分钟后可重试', '40 秒后可重试'),
    (Locale('zh', 'TW'), '約 3 分鐘後可重試', '40 秒後可重試'),
    (Locale('en', 'US'), 'Try again in about 3 min', 'Try again in 40 s'),
  ]) {
    testWidgets('$locale: counts down and enables retry', (tester) async {
      var calls = 0;
      await tester.pumpWidget(
        _app(
          StarBridgePageState.failed(
            body: '读取失败',
            retryAfter: const Duration(seconds: 150),
            onAction: (_) => calls++,
          ),
          locale,
        ),
      );
      await tester.pump();
      expect(action, findsOneWidget);
      expect(
        tester
            .widget<StarBridgeActionButton>(find.byType(StarBridgeActionButton))
            .onActivate,
        isNull,
      );
      expect(find.text(minutes), findsOneWidget);
      await tester.tap(action, warnIfMissed: false);
      await tester.pump(const Duration(seconds: 110));
      expect(calls, 0);
      expect(find.text(seconds), findsOneWidget);
      await tester.pump(const Duration(seconds: 40));
      expect(note, findsNothing);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(calls, 1);
    });
  }

  testWidgets('only a changed delay restarts the inline countdown', (
    tester,
  ) async {
    Widget app(int seconds, {bool visible = true}) => _app(
      TickerMode(
        enabled: visible,
        child: StarBridgePageState.failed(
          size: StarBridgePageStateSize.inline,
          body: '读取失败',
          retryAfter: Duration(seconds: seconds),
          onAction: (_) {},
        ),
      ),
    );
    await tester.pumpWidget(app(60));
    await tester.pump();
    expect(find.text('约 1 分钟后可重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(app(60, visible: false));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpWidget(app(60));
    expect(find.text('59 秒后可重试'), findsOneWidget);
    await tester.pumpWidget(app(10));
    expect(find.text('10 秒后可重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('9 秒后可重试'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('blocked retry keeps the reason without a countdown', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        StarBridgePageState.failed(
          body: '读取失败',
          retryBlocked: true,
          note: '等待服务恢复',
          onAction: (_) => fail('blocked retry'),
        ),
      ),
    );
    await tester.pump();
    expect(action, findsOneWidget);
    expect(
      tester
          .widget<StarBridgeActionButton>(find.byType(StarBridgeActionButton))
          .onActivate,
      isNull,
    );
    await tester.tap(action, warnIfMissed: false);
    await tester.pump(const Duration(seconds: 5));
    expect(tester.widget<Text>(note).data, '等待服务恢复');
  });
}
