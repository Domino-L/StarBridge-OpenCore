import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/features/notifications/points_notice_copy.dart';

Map<String, Object?> _record({
  String reference = 'e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0',
  String kind = 'gift',
  String sourceKey = 'welfare:20261202',
  int delta = 250,
  int balance = 8700,
}) => {
  'reference': reference,
  'category': 'system',
  'source': 'local',
  'priority': 'normal',
  'title': '',
  'body': '',
  'createdAt': '2026-12-02T10:00:00Z',
  'read': true,
  'actionTarget': 'points_shop',
  'actionLabel': '',
  'isAvailable': true,
  'pointsEntryId': 41,
  'pointsKind': kind,
  'pointsSourceKey': sourceKey,
  'pointsDelta': delta,
  'pointsBalanceAfter': balance,
};

void main() {
  test('a points notice parses and reads like the shop records', () {
    final item = InboxItem.parse(_record());
    expect(item.points?.delta, 250);
    expect(item.category, 'system');
    expect(
      pointsNoticeCopy(AppStrings.resolve(const Locale('zh', 'CN')), item),
      ('点数到账 +250', '获得 · 余额 8,700'),
    );
    final gift = InboxItem.parse(
      _record(sourceKey: 'test-grant:20261201', delta: 12000),
    );
    expect(
      pointsNoticeCopy(AppStrings.resolve(const Locale('en', 'US')), gift).$1,
      'Points received +12,000',
    );
  });

  test('a broken points notice is refused', () {
    for (final change in <void Function(Map<String, Object?>)>[
      (r) => r['pointsDelta'] = 0,
      (r) => r['pointsDelta'] = -10,
      (r) => r['pointsEntryId'] = 0,
      (r) => r['pointsKind'] = '',
      (r) => r['pointsBalanceAfter'] = '8700',
      (r) => r['read'] = false,
    ]) {
      final record = _record();
      change(record);
      expect(() => InboxItem.parse(record), throwsFormatException);
    }
  });

  for (final (locale, title, category) in [
    (const Locale('zh', 'CN'), '点数到账 +250', '系统'),
    (const Locale('zh', 'TW'), '點數到帳 +250', '系統'),
    (const Locale('en', 'US'), 'Points received +250', 'System'),
  ]) {
    testWidgets('inbox shows a points notice for $locale', (tester) async {
      final c = NotificationInboxController(null)
        ..ready = true
        ..items = [InboxItem.parse(_record())];
      addTearDown(c.dispose);
      final tokens = StyleRegistry()
          .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
          .tokens;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: buildStarBridgeTheme(tokens, locale),
          home: Scaffold(body: NotificationInboxPage(controller: c)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      expect(find.text(category), findsWidgets);
      expect(
        find.byKey(
          const ValueKey((
            'notification-destination',
            'e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0e0',
          )),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
