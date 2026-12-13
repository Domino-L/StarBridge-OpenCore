import 'dart:async';
import 'dart:convert';

import '../../support/text_fit_assertions.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/app/composition/menu_social_notice_source.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_notice_banner.dart';
import 'package:starbridge_flutter/features/settings/bridge_notification_settings_adapter.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_models.dart';
import 'package:starbridge_flutter/platform/window/menu_notice.dart';
import 'package:starbridge_flutter/platform/window/menu_live_presentation_feeds.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts, capture;

NotificationSettingsProjection projection(
  NotificationPreviewMode mode, {
  bool enabled = true,
}) {
  final value = NotificationSettingsValue.reviewDefaults(sourceRules: []);
  return NotificationSettingsProjection.fromSnapshot(
    NotificationSettingsSnapshot.available(
      settings: value.copyWith(
        previewMode: mode,
        channels: value.channels.copyWith(inAppEnabled: enabled),
      ),
      revision: 4,
    ),
  );
}

const event = LocalRoomReminder(
  4,
  1,
  0,
  kind: 'direct',
  senderName: 'Fixture Sender',
  messagePreview: 'Synthetic private body',
);

void main() {
  for (final action in [
    'hold',
    'stale',
    'quiet',
    'authorization',
    'settings',
    'invalidation',
    'clear',
  ]) {
    testWidgets('held notice lifecycle: $action', (tester) async {
      final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
      final invalidations = StreamController<void>.broadcast(sync: true);
      final settings = ValueNotifier(
        projection(NotificationPreviewMode.fullContent),
      );
      final auth = ValueNotifier(true);
      final quiet = ValueNotifier(const GlobalQuietState());
      final source = MenuSocialNoticeSource(
        events: events.stream,
        invalidations: invalidations.stream,
        settings: settings,
        authorization: auth,
        quiet: quiet,
        isCurrent: () => auth.value,
        strings: () => AppStrings.resolve(const Locale('en')),
      );
      events.add(event);
      final first = source.value!;
      await tester.pump(const Duration(seconds: 3));
      source.hold(first.sequence);
      await tester.pump(const Duration(seconds: 5));
      expect(source.value, same(first));
      switch (action) {
        case 'stale':
          events.add(event);
          expect(source.value!.sequence, greaterThan(first.sequence));
          source.hold(first.sequence);
          await tester.pump(const Duration(seconds: 3));
          expect(source.value, isNotNull);
          await tester.pump(const Duration(seconds: 1));
          expect(source.value, isNull);
        case 'quiet':
          quiet.value = const GlobalQuietState(active: true);
        case 'authorization':
          auth.value = false;
        case 'settings':
          settings.value = projection(NotificationPreviewMode.hiddenDetails);
        case 'invalidation':
          invalidations.add(null);
        case 'clear':
          source.clear();
      }
      if (action != 'hold' && action != 'stale') {
        expect(source.value, isNull);
      }
      await tester.pump(const Duration(seconds: 5));
      expect(source.value, action == 'hold' ? same(first) : isNull);
      source.dispose();
      await events.close();
      await invalidations.close();
      settings.dispose();
      auth.dispose();
      quiet.dispose();
    });
  }

  testWidgets('same-body replacement resets expansion and expires', (
    tester,
  ) async {
    Widget banner(int sequence) => app(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 320,
          child: MenuNoticeBanner(
            notice: MenuNotice('通知', textFitLongBody, sequence: sequence),
          ),
        ),
      ),
    );
    await tester.pumpWidget(banner(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    await tester.pumpWidget(banner(2));
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    expect(find.text('收起'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(textFitLongBody), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('通知正文展开五秒仍显示，收起和关闭仍可用', (tester) async {
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 320,
            child: MenuNoticeBanner(notice: MenuNotice('通知', textFitLongBody)),
          ),
        ),
      ),
    );
    await expectTextFitBody(tester, textFitLongBody, collapsedLines: 4);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(textFitLongBody), findsOneWidget);
    expect(find.text('收起'), findsOneWidget);
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(find.text('展开全文'), findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-notice-close')));
    await tester.pumpAndSettle();
    expect(find.text(textFitLongBody), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('展开的整条通知（含标题和关闭）不超过屏高四成', (tester) async {
    size(tester, const Size(420, 600));
    await tester.pumpWidget(
      app(
        Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 320,
            child: MenuNoticeBanner(
              notice: MenuNotice('通知', textFitVeryLongBody),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('展开全文'));
    await tester.pumpAndSettle();
    final banner = tester.getRect(find.byType(MenuNoticeBanner));
    expect(banner.height, lessThanOrEqualTo(600 * .4 + 0.01));
    // Title, close and "show less" stay inside the capped notice.
    for (final finder in [
      find.text('通知'),
      find.byKey(const Key('menu-notice-close')),
      find.text('收起'),
    ]) {
      final rect = tester.getRect(finder);
      expect(rect.top, greaterThanOrEqualTo(banner.top));
      expect(rect.bottom, lessThanOrEqualTo(banner.bottom + 0.01));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final height in [400.0, 340.0]) {
    testWidgets('矮窗口 $height：三行标题加长正文，收起和展开都不溢出', (tester) async {
      size(tester, Size(420, height));
      const title = '舰队召集：今晚九点在新巴贝奇集合，准备跑货与护航，请提前检查舰船补给与弹药';
      await tester.pumpWidget(
        app(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: MenuNoticeBanner(
                notice: MenuNotice(title, textFitVeryLongBody),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      Rect banner() => tester.getRect(find.byType(MenuNoticeBanner));
      void inside(Finder finder) {
        final rect = tester.getRect(finder);
        expect(rect.top, greaterThanOrEqualTo(banner().top - 0.01));
        expect(rect.bottom, lessThanOrEqualTo(banner().bottom + 0.01));
      }

      expect(banner().height, lessThanOrEqualTo(height * .4 + 0.01));
      final expand = find.text('展开全文');
      expect(expand, findsOneWidget);
      inside(expand);
      expect(expand.hitTestable(), findsOneWidget);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(banner().height, lessThanOrEqualTo(height * .4 + 0.01));
      inside(find.text('收起'));
      await tester.tap(find.text('收起'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      inside(find.text('展开全文'));
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('短通知没有展开按钮，四秒后照常消失', (tester) async {
    await tester.pumpWidget(
      app(
        const SizedBox(
          width: 320,
          child: MenuNoticeBanner(notice: MenuNotice('通知', textFitShortBody)),
        ),
      ),
    );
    await expectTextFitBody(
      tester,
      textFitShortBody,
      collapsedLines: 4,
      long: false,
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.text(textFitShortBody), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('global quiet clears and discards menu notices without replay', (
    tester,
  ) async {
    final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
    final settings = ValueNotifier(
      projection(NotificationPreviewMode.sourceOnly),
    );
    final auth = ValueNotifier(true);
    final quiet = ValueNotifier(const GlobalQuietState());
    final source = MenuSocialNoticeSource(
      events: events.stream,
      settings: settings,
      authorization: auth,
      isCurrent: () => true,
      strings: () => AppStrings.resolve(const Locale('en')),
      quiet: quiet,
    );
    events.add(event);
    expect(source.value, isNotNull);
    quiet.value = const GlobalQuietState(active: true);
    expect(source.value, isNull);
    events.add(event);
    expect(source.value, isNull);
    quiet.value = const GlobalQuietState();
    expect(source.value, isNull);
    events.add(event);
    expect(source.value, isNotNull);
    source.dispose();
    await events.close();
    auth.dispose();
    settings.dispose();
    quiet.dispose();
  });

  setUpAll(loadFonts);
  testWidgets(
    'feed binds live reading identity without dropping other senders',
    (tester) async {
      final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
      final settings = ValueNotifier(
        projection(NotificationPreviewMode.sourceOnly),
      );
      final auth = ValueNotifier(true);
      final source = MenuSocialNoticeSource(
        events: events.stream,
        settings: settings,
        authorization: auth,
        isCurrent: () => true,
        strings: () => AppStrings.resolve(const Locale('en')),
      );
      String? visible = 'reading';
      final feeds = MenuLivePresentationFeeds();
      feeds.start(
        notices: () => source,
        visibleConversationKey: () => visible,
        isCurrent: () => true,
        publish: (_, _) {},
      );
      void emit(List<String> keys) => events.add(
        LocalRoomReminder(4, 1, 0, kind: 'direct', conversationKeys: keys),
      );
      emit(['reading']);
      expect(source.value, isNull);
      emit(['reading', 'other']);
      expect(source.value, isNotNull);
      emit([]);
      expect(source.value, isNotNull);
      visible = null;
      emit(['reading']);
      expect(source.value, isNotNull);
      feeds.stop();
      await events.close();
      settings.dispose();
      auth.dispose();
    },
  );
  test('wire payload contains only bounded presentation text and sequence', () {
    expect(
      MenuNotice.parse(jsonEncode(const MenuNotice('Title', 'Body').toMap()))!
          .message,
      'Body',
    );
    for (final raw in [
      null,
      '{',
      jsonEncode({
        'title': 'T',
        'message': 'M',
        'sequence': 1,
        'account': 'forbidden',
      }),
      jsonEncode({'title': 'x' * 1025, 'message': '', 'sequence': 1}),
      jsonEncode({'title': '', 'message': 3, 'sequence': 1}),
      jsonEncode({'title': '', 'message': 'x' * 8193, 'sequence': 1}),
      jsonEncode({'title': 'T', 'message': 'M'}),
      for (final sequence in [-1, 1.5, '1', null, true])
        jsonEncode({'title': 'T', 'message': 'M', 'sequence': sequence}),
    ]) {
      expect(MenuNotice.parse(raw), isNull);
    }
    final boundary = MenuNotice.parse(
      jsonEncode(MenuNotice('T' * 1024, 'M' * 8192, sequence: 7).toMap()),
    );
    expect(boundary!.sequence, 7);
    expect(boundary.title.length, 1024);
    expect(boundary.message.length, 8192);
  });
  testWidgets('saved menu policy changes apply without restarting the stream', (
    tester,
  ) async {
    final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
    final settings = ValueNotifier(
      projection(NotificationPreviewMode.fullContent),
    );
    final auth = ValueNotifier(true);
    final source = MenuSocialNoticeSource(
      events: events.stream,
      settings: settings,
      authorization: auth,
      isCurrent: () => true,
      strings: () => AppStrings.resolve(const Locale('en')),
    );
    Map policy(bool enabled, String preview) => {
      'social': {
        'friendSort': 'onlineFirst',
        'notifications': enabled,
        'preview': preview,
      },
    };
    final feeds = MenuLivePresentationFeeds();
    feeds.start(
      notices: () => source,
      settings: policy(true, 'fullContent'),
      isCurrent: () => true,
      publish: (_, _) {},
    );
    events.add(event);
    expect(source.value!.message, contains('Synthetic private body'));
    source.hold(source.value!.sequence);
    feeds.updateSettings(policy(false, 'fullContent'));
    expect(source.value, isNull);
    events.add(event);
    expect(source.value, isNull);
    feeds.updateSettings(policy(true, 'sourceOnly'));
    expect(source.value, isNull);
    events.add(event);
    expect(source.value!.message, isNot(contains('Synthetic private body')));
    settings.value = projection(NotificationPreviewMode.hiddenDetails);
    feeds.updateSettings(policy(true, 'fullContent'));
    events.add(event);
    expect(
      jsonEncode(source.value!.toMap()),
      isNot(contains('Fixture Sender')),
    );
    feeds.stop();
    await events.close();
    settings.dispose();
    auth.dispose();
  });
  for (final global in NotificationPreviewMode.values) {
    for (final local in NotificationPreviewMode.values) {
      testWidgets('privacy cannot broaden global=$global local=$local', (
        tester,
      ) async {
        final events = StreamController<LocalRoomReminder?>.broadcast(
          sync: true,
        );
        final settings = ValueNotifier(projection(global));
        final auth = ValueNotifier(true);
        final source = MenuSocialNoticeSource(
          events: events.stream,
          settings: settings,
          authorization: auth,
          isCurrent: () => auth.value,
          strings: () => AppStrings.resolve(const Locale('en')),
          preview: () => local,
        );
        events.add(event);
        final text = jsonEncode(source.value!.toMap());
        final hidden =
            global == NotificationPreviewMode.hiddenDetails ||
            local == NotificationPreviewMode.hiddenDetails;
        final full =
            global == NotificationPreviewMode.fullContent &&
            local == NotificationPreviewMode.fullContent;
        expect(text.contains('Fixture Sender'), !hidden);
        expect(text.contains('Synthetic private body'), full);
        settings.value = projection(global, enabled: false);
        expect(source.value, isNull);
        events.add(event);
        expect(source.value, isNull);
        source.dispose();
        settings.dispose();
        auth.dispose();
        await events.close();
      });
    }
  }
  testWidgets(
    'expiry revocation null events and disposal never replay content',
    (tester) async {
      final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
      final invalidations = StreamController<void>.broadcast(sync: true);
      final settings = ValueNotifier(
        projection(NotificationPreviewMode.fullContent),
      );
      final auth = ValueNotifier(true);
      final source = MenuSocialNoticeSource(
        events: events.stream,
        settings: settings,
        invalidations: invalidations.stream,
        authorization: auth,
        isCurrent: () => auth.value,
        strings: () => AppStrings.resolve(const Locale('en')),
      );
      events.add(event);
      expect(source.value, isNotNull);
      expect(source.value!.message, isNot(contains('Synthetic private body')));
      await tester.pump(const Duration(seconds: 4));
      expect(source.value, isNull);
      events.add(event);
      events.add(null);
      expect(source.value, isNull);
      events.add(const LocalRoomReminder(3, 1, 0, kind: 'direct'));
      expect(source.value, isNull);
      events.add(
        const LocalRoomReminder(4, 1, 0, kind: 'direct', overlayHandled: true),
      );
      expect(source.value, isNull);
      events.add(
        const LocalRoomReminder(4, 1, 0, kind: 'direct', desktopEligible: true),
      );
      expect(source.value, isNull);
      events.add(event);
      invalidations.add(null);
      expect(source.value, isNull);
      events.add(event);
      expect(source.value, isNull);
      source.dispose();
      events.add(event);
      expect(source.value, isNull);
      settings.dispose();
      auth.dispose();
      await events.close();
      await invalidations.close();
    },
  );
  testWidgets(
    'visible-opening feed stops subscription and refuses late publication',
    (tester) async {
      final events = StreamController<LocalRoomReminder?>.broadcast(sync: true);
      final settings = ValueNotifier(
            projection(NotificationPreviewMode.fullContent),
          ),
          auth = ValueNotifier(true);
      final feeds = MenuLivePresentationFeeds();
      final published = <Map<String, Object?>>[];
      var current = true;
      feeds.start(
        notices: () => MenuSocialNoticeSource(
          events: events.stream,
          settings: settings,
          authorization: auth,
          isCurrent: () => auth.value,
          strings: () => AppStrings.resolve(const Locale('en')),
        ),
        isCurrent: () => current,
        publish: (value, method) {
          expect(method, 'noticeView');
          published.add(value);
        },
      );
      expect(feeds.hasNotices, true);
      events.add(event);
      final count = published.length;
      current = false;
      events.add(event);
      expect(published.length, count);
      feeds.stop();
      expect(feeds.hasNotices, false);
      expect(events.hasListener, false);
      events.add(event);
      expect(published.length, count);
      settings.dispose();
      auth.dispose();
      await events.close();
    },
  );
  testWidgets(
    'banner fits narrow large text and expires without primary reply',
    (tester) async {
      size(tester, const Size(320, 900));
      final key = GlobalKey();
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.8)),
            child: RepaintBoundary(
              key: key,
              child: const MenuNoticeBanner(
                notice: MenuNotice('新的好友申请', '你有新的社交消息，请前往对应页面查看。'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'menu-social-notice-narrow');
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('新的好友申请'), findsNothing);
    },
  );
}
