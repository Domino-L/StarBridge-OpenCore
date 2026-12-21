import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/features/settings/service_version_notice.dart';

void main() {
  final now = DateTime.utc(2026, 12, 9);
  Widget notice({
    bool blocked = true,
    int? days,
    String? reason,
    VoidCallback? update,
  }) => ServiceVersionNotice(
    currentVersionBlocked: blocked,
    now: now,
    endOfServiceAt: days == null ? null : now.add(Duration(days: days)),
    unavailableReason: reason,
    onUpdate: update ?? () {},
  );

  testWidgets(
    'blocked notice cannot be dismissed and update invokes existing flow callback',
    (tester) async {
      var updates = 0;
      await tester.pumpWidget(app(notice(update: () => updates++)));
      await tester.pumpAndSettle();
      expect(find.text('这个版本已停止服务，请更新到最新版本'), findsOneWidget);
      expect(find.byKey(const Key('service-version-dismiss')), findsNothing);
      await tester.tap(find.text('立即更新'));
      await tester.pump();
      expect(updates, 1);
    },
  );

  for (final reason in [
    'offline',
    'network-disabled',
    'update-failed',
    'unavailable',
    'busy',
  ]) {
    testWidgets(
      '$reason disables update with an explanation without hiding notice',
      (tester) async {
        var updates = 0;
        await tester.pumpWidget(
          app(notice(reason: reason, update: () => updates++)),
        );
        await tester.pumpAndSettle();
        final button = tester.widget<StarBridgeActionButton>(
          find.byKey(const Key('service-version-update')),
        );
        expect(button.onActivate, isNull);
        expect(
          find.text(serviceVersionNoticeStrings[reason]![0]),
          findsOneWidget,
        );
        expect(
          find.text(serviceVersionNoticeStrings['blocked']![0]),
          findsOneWidget,
        );
        expect(updates, 0);
      },
    );
  }

  testWidgets(
    'notice appears at 21 days, dismisses for this run and returns on remount',
    (tester) async {
      await tester.pumpWidget(app(notice(blocked: false, days: 21)));
      await tester.pumpAndSettle();
      expect(find.textContaining('这个版本将于'), findsOneWidget);
      await tester.tap(find.byKey(const Key('service-version-dismiss')));
      await tester.pump();
      expect(find.textContaining('这个版本将于'), findsNothing);
      await tester.pumpWidget(app(notice(blocked: false, days: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('这个版本将于'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(app(notice(blocked: false, days: 20)));
      await tester.pumpAndSettle();
      expect(find.textContaining('这个版本将于'), findsOneWidget);
    },
  );

  testWidgets('more than 21 days or no date does not show notice', (
    tester,
  ) async {
    await tester.pumpWidget(app(notice(blocked: false, days: 22)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('service-version-update')), findsNothing);
    await tester.pumpWidget(app(notice(blocked: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('service-version-update')), findsNothing);
  });

  testWidgets(
    'blocked conclusion overrides announcement even after dismissal',
    (tester) async {
      await tester.pumpWidget(app(notice(blocked: false, days: 10)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('service-version-dismiss')));
      await tester.pumpWidget(app(notice(days: 10)));
      await tester.pumpAndSettle();
      expect(
        find.text(serviceVersionNoticeStrings['blocked']![0]),
        findsOneWidget,
      );
      expect(find.textContaining('这个版本将于'), findsNothing);
      expect(find.byKey(const Key('service-version-dismiss')), findsNothing);
    },
  );

  for (var i = 0; i < 3; i++) {
    final locale = AppStrings.supportedLocales[i];
    testWidgets('blocked and scheduled copy in $locale', (tester) async {
      await tester.pumpWidget(app(notice(), locale));
      await tester.pumpAndSettle();
      expect(
        find.text(serviceVersionNoticeStrings['blocked']![i]),
        findsOneWidget,
      );
      expect(
        find.text(serviceVersionNoticeStrings['update']![i]),
        findsOneWidget,
      );
      await tester.pumpWidget(app(notice(blocked: false, days: 10), locale));
      await tester.pumpAndSettle();
      final prefix = serviceVersionNoticeStrings['notice']![i]
          .split('{date}')
          .first;
      expect(find.textContaining(prefix), findsOneWidget);
    });
  }

  testWidgets('Windows small-window geometry keeps the action reachable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(app(notice(reason: 'offline')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const Key('service-version-update'))).right,
      lessThanOrEqualTo(640),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

Widget app(Widget child, [Locale locale = const Locale('zh', 'CN')]) =>
    MaterialApp(
      locale: locale,
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Scaffold(body: child),
    );
