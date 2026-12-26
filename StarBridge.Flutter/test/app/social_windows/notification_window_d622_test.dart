import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/design_system/icons/window_control_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_caption_action.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'social_window_test.dart' as social;

class _HistoryLimitInbox extends NotificationInboxController {
  _HistoryLimitInbox() : super(null) {
    ready = true;
    scmHistoryLimit = true;
  }

  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) async =>
      true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  test(
    'window inbox reads and clears the history limit from replies',
    () async {
      var historyLimit = true;
      final controller = WindowInboxController(
        (_, _) async => {
          'ready': true,
          'items': <Object?>[],
          'scmHistoryLimit': historyLimit,
        },
      );
      addTearDown(controller.dispose);
      expect(controller.scmHistoryLimit, isFalse);
      expect(await controller.refresh(), isTrue);
      expect(controller.scmHistoryLimit, isTrue);
      historyLimit = false;
      expect(await controller.refresh(), isTrue);
      expect(controller.scmHistoryLimit, isFalse);
    },
  );

  test(
    'notification binding includes the history limit in its RPC reply',
    () async {
      const channel = MethodChannel('starbridge/notifications-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'show',
      );
      final port = social.Port();
      final inbox = _HistoryLimitInbox();
      final binding = SocialWindowBinding(
        kind: 'notifications',
        messages: port,
        inbox: inbox,
        navigate: (_) async {},
        channel: channel,
      );
      addTearDown(() async {
        binding.dispose();
        inbox.dispose();
        await port.close();
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect(await binding.open(), isTrue);
      Future<Map> refresh() async {
        return await social.native(channel.name, 'rpc', {
          'opening': binding.snapshot['opening'],
          'scope': binding.scope,
          'op': 'refresh',
        }) as Map;
      }

      final reply = await refresh();
      expect(reply, containsPair('scmHistoryLimit', true));
      inbox.scmHistoryLimit = false;
      expect(await refresh(), containsPair('scmHistoryLimit', false));
    },
  );

  testWidgets('ready empty popup keeps load-more below its empty state', (
    t,
  ) async {
    size(t, const Size(392, 640));
    const channel = MethodChannel('starbridge/notifications-surface');
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'view': jsonEncode({'scope': 'fixture'}),
        };
      }
      if (call.method == 'rpc') {
        return {
          'ready': true,
          'error': null,
          'scmHasMore': (call.arguments as Map)['op'] == 'refresh',
          'items': <Object?>[],
        };
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(const SocialWindowApp(kind: 'notifications'));
    await t.pumpAndSettle();
    final empty = find.text('这里暂无通知');
    expect(
      find.descendant(
        of: find.byKey(const Key('page-state-empty')),
        matching: empty,
      ),
      findsOneWidget,
    );
    final more = find.byKey(const Key('notification-load-more'));
    expect(empty, findsOneWidget);
    expect(more, findsOneWidget);
    expect(
      find.descendant(of: find.byType(ListView), matching: more),
      findsOneWidget,
    );
    expect(t.getTopLeft(more).dy, greaterThan(t.getBottomLeft(empty).dy));
    await t.ensureVisible(more);
    await t.tap(more);
    await t.pumpAndSettle();
    expect(
      calls.where(
        (call) =>
            call.method == 'rpc' && (call.arguments as Map)['op'] == 'loadMore',
      ),
      hasLength(1),
    );
    expect(empty, findsOneWidget);
    expect(more, findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('popup shows the history limit after the last notification', (
    t,
  ) async {
    size(t, const Size(392, 640));
    const channel = MethodChannel('starbridge/notifications-surface');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'view': jsonEncode({'scope': 'fixture'}),
        };
      }
      if (call.method == 'rpc') {
        return {
          'ready': true,
          'error': null,
          'scmHasMore': false,
          'scmHistoryLimit': true,
          'items': [
            encodeInbox(
              InboxItem(
                'a' * 32,
                'system',
                'normal',
                'Last notice',
                'Fixture',
                DateTime(2026, 12, 2),
                true,
                '',
                '',
                true,
              ),
            ),
          ],
        };
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(const SocialWindowApp(kind: 'notifications'));
    await t.pumpAndSettle();
    final limit = find.text('已到历史上限');
    expect(limit, findsOneWidget);
    expect(
      find.descendant(of: find.byType(ListView), matching: limit),
      findsOneWidget,
    );
    expect(
      t.getTopLeft(limit).dy,
      greaterThan(t.getBottomLeft(find.text('Last notice')).dy),
    );
    expect(find.byKey(const Key('notification-load-more')), findsNothing);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('D622 notification caption and list-end history actions', (
    t,
  ) async {
    size(t, const Size(392, 640));
    const channel = MethodChannel('starbridge/notifications-surface');
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'view': jsonEncode({'scope': 'fixture'}),
        };
      }
      if (call.method == 'rpc') {
        final args = call.arguments as Map;
        if (args['op'] == 'refresh' || args['op'] == 'loadMore') {
          return {
            'ready': true,
            'error': null,
            'scmHasMore': args['op'] == 'refresh',
            'items': [
              encodeInbox(
                InboxItem(
                  'a' * 32,
                  'system',
                  'normal',
                  'Last notice',
                  'Fixture',
                  DateTime(2026, 12, 2),
                  true,
                  '',
                  '',
                  true,
                ),
              ),
            ],
          };
        }
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(const SocialWindowApp(kind: 'notifications'));
    await t.pumpAndSettle();

    Finder caption(String label) => find.byWidgetPredicate(
      (w) => w is StarBridgeCaptionAction && w.label == label,
    );
    final captionBar = find.byKey(const ValueKey('social-window-caption'));
    expect(
      find.descendant(
        of: captionBar,
        matching: find.byType(StarBridgeCaptionAction),
      ),
      findsNWidgets(2),
    );
    expect(caption('最大化'), findsNothing);
    expect(caption('在主窗口打开'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (w) => w is WindowControlIcon && w.glyph == WindowGlyph.openMain,
      ),
      findsNothing,
    );
    for (final label in ['最小化', '关闭通知窗口']) {
      expect(t.getSize(caption(label)), const Size(44, 34));
    }
    expect(t.getTopLeft(caption('最小化')).dx, 392 - 88);
    expect(
      find.byWidgetPredicate(
        (w) => w is WindowControlIcon && w.glyph == WindowGlyph.maximize,
      ),
      findsNothing,
    );
    await t.tap(caption('最小化'));
    await t.pumpAndSettle();
    expect(
      calls.lastWhere((call) => call.method == 'windowControl').arguments,
      'minimize',
    );

    final more = find.byKey(const Key('notification-load-more'));
    expect(more, findsOneWidget);
    expect(find.byKey(const Key('notification-open-main')), findsNothing);
    expect(find.text('Esc 收起'), findsNothing);
    final list = find.byType(ListView);
    expect(find.descendant(of: list, matching: more), findsOneWidget);
    expect(
      t.getTopLeft(more).dy,
      greaterThan(t.getBottomLeft(find.text('Last notice')).dy),
    );
    await t.tap(more);
    await t.pumpAndSettle();
    expect(
      calls.where(
        (call) =>
            call.method == 'rpc' && (call.arguments as Map)['op'] == 'loadMore',
      ),
      hasLength(1),
    );
    expect(more, findsNothing);

    expect(
      calls.where(
        (call) =>
            call.method == 'rpc' && (call.arguments as Map)['op'] == 'navigate',
      ),
      isEmpty,
    );
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
