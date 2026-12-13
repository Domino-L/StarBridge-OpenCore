import 'package:flutter/material.dart';

import '../../_support/notification_popup_actions.dart';
import '../friends/social_layout_test.dart' show loadFonts;

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_compact_select.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_time.dart';

class _Inbox extends NotificationInboxController {
  _Inbox(List<InboxItem> rows) : super(null) {
    ready = true;
    items = rows;
  }
  final marked = <List<String>>[];
  void replace(List<InboxItem> rows) {
    items = rows;
    notifyListeners();
  }

  @override
  Future<bool> markRead(List<InboxItem> selected) async {
    marked.add([for (final i in selected) i.reference]);
    return true;
  }

  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) async =>
      true;
}

InboxItem _item(String ref, String category, DateTime created, bool read) =>
    InboxItem(
      ref * 32,
      category,
      'normal',
      'Title $ref',
      'Body $ref',
      created,
      read,
      '',
      '',
      true,
    );

Widget _app(Widget child) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.runtimeSupportedLocales(),
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(
    StyleRegistry()
        .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
        .tokens,
    const Locale('zh', 'CN'),
  ),
  home: Scaffold(body: child),
);

void main() {
  setUpAll(loadFonts);
  const zh = Locale('zh', 'CN');
  final now = DateTime(2026, 12, 3, 15, 0);

  testWidgets(
    '340 wide filter selects unread, action and category, then resets when category disappears',
    (t) async {
      t.view.physicalSize = const Size(340, 720);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final today = DateTime.now();
      final a = _item('a', 'system', today, false);
      final b = InboxItem(
        'b' * 32,
        'fleet',
        'action_required',
        'Title b',
        'Body b',
        today,
        true,
        '',
        '',
        true,
      );
      final c = _item('c', 'fleet', today, true);
      final d = InboxItem(
        'd' * 32,
        'system',
        'action_required',
        'Title d',
        'Body d',
        today,
        false,
        '',
        '',
        false,
      );
      final inbox = _Inbox([a, b, c, d]);
      addTearDown(inbox.dispose);
      await t.pumpWidget(_app(NotificationInboxPage(controller: inbox)));
      await t.pumpAndSettle();
      final headerKeys = [
        'notification-popup-filter',
        'notification-popup-unread',
        'notification-mark-all-read',
        'notification-refresh',
      ];
      final centers = [
        for (final key in headerKeys) t.getCenter(find.byKey(Key(key))).dy,
      ];
      for (final center in centers) {
        expect(
          center,
          closeTo(centers.first, 1),
          reason: 'all four controls share one header row',
        );
      }
      expect(t.takeException(), isNull);
      await selectNotificationView(t, 'unread');
      expect(find.text('Title a'), findsOneWidget);
      expect(find.text('Title d'), findsOneWidget);
      expect(find.text('Title b'), findsNothing);
      expect(find.text('Title c'), findsNothing);
      await selectNotificationView(t, 'action');
      expect(find.text('Title b'), findsOneWidget);
      for (final title in ['Title a', 'Title c', 'Title d']) {
        expect(find.text(title), findsNothing);
      }
      await selectNotificationView(t, 'cat:fleet');
      expect(find.text('Title b'), findsOneWidget);
      expect(find.text('Title c'), findsOneWidget);
      expect(find.text('Title a'), findsNothing);
      expect(find.text('Title d'), findsNothing);
      inbox.replace([a, d]);
      await t.pumpAndSettle();
      final select = t.widget<StarBridgeCompactSelect<String>>(
        find.byType(StarBridgeCompactSelect<String>),
      );
      expect(select.value, 'all');
      expect(
        select.options.map((option) => option.value),
        isNot(contains('cat:fleet')),
      );
      expect(find.text('Title a'), findsOneWidget);
      expect(find.text('Title d'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  test('short row times retain calendar boundaries', () {
    expect(noticeTimeText(zh, now, now), '刚刚');
    expect(noticeTimeText(zh, DateTime(2026, 12, 3, 14, 20), now), '40 分钟前');
    expect(noticeTimeText(zh, DateTime(2026, 12, 3, 12, 0), now), '3 小时前');
    expect(noticeTimeText(zh, DateTime(2026, 12, 3, 7, 5), now), '07:05');
    expect(noticeTimeText(zh, DateTime(2026, 12, 2, 18, 20), now), '昨天 18:20');
    expect(noticeTimeText(zh, DateTime(2026, 11, 9), now), '11月9日');
    expect(noticeTimeText(zh, DateTime(2025, 11, 9), now), '2025年11月9日');
    expect(
      noticeTimeText(const Locale('en'), DateTime(2026, 12, 2, 8, 0), now),
      'Yesterday 08:00',
    );
  });

  testWidgets(
    'window select filters categories and unread; mark all read retains scope',
    (t) async {
      t.view.physicalSize = const Size(1200, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final today = DateTime.now();
      final c = _Inbox([
        _item('a', 'system', today, false),
        _item('b', 'fleet', today.subtract(const Duration(days: 1)), false),
        _item('c', 'system', today.subtract(const Duration(days: 9)), true),
      ]);
      addTearDown(c.dispose);
      await t.pumpWidget(_app(NotificationInboxPage(controller: c)));
      await t.pumpAndSettle();
      expect(
        find.byKey(const Key('notification-popup-filter')),
        findsOneWidget,
      );
      await selectNotificationView(t, 'cat:fleet');
      expect(find.text('Title b'), findsOneWidget);
      expect(find.text('Title a'), findsNothing);
      await selectNotificationView(t, 'unread');
      expect(find.text('Title a'), findsOneWidget);
      expect(find.text('Title c'), findsNothing);
      await t.tap(find.byKey(const Key('notification-mark-all-read')));
      await t.pumpAndSettle();
      // Auto-read may record visible rows first; the button sends both unread.
      expect(c.marked, contains(equals(['a' * 32, 'b' * 32])));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('a row with nowhere to go opens to show its whole text', (
    t,
  ) async {
    final long = 'Body ${'long ' * 60}end';
    final c = _Inbox([
      InboxItem(
        'z' * 32,
        'system',
        'normal',
        'Title z',
        long,
        DateTime.now(),
        true,
        '',
        '',
        true,
      ),
    ]);
    addTearDown(c.dispose);
    await t.pumpWidget(_app(NotificationInboxPage(controller: c)));
    await t.pumpAndSettle();
    Text body() => t.widget<Text>(find.text(long));
    expect(body().maxLines, isNotNull);
    expect(find.byKey(const Key('notification-row-expand')), findsOneWidget);
    await t.tap(find.text('Title z'));
    await t.pumpAndSettle();
    expect(body().maxLines, isNull);
    await t.tap(find.text('Title z'));
    await t.pumpAndSettle();
    expect(body().maxLines, isNotNull);
  });

  testWidgets('read failure shows one failed state, not "no notifications"', (
    t,
  ) async {
    final c = _Inbox(const [])..error = 'unavailable';
    addTearDown(c.dispose);
    await t.pumpWidget(_app(NotificationInboxPage(controller: c)));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('page-state-failed')), findsOneWidget);
    expect(find.byKey(const Key('page-state-empty')), findsNothing);
    expect(find.text('这里暂无通知'), findsNothing);
  });
}
