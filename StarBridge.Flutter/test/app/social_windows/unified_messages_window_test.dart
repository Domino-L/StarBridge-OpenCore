import 'package:starbridge_flutter/app/routing/chat_window_entry.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/app_home_data.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/routing/open_group_chat_intent.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../message_reception_bridge_test.dart' show Host;
import '../shell_test.dart' show shellHint;
import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'social_window_test.dart' as social;

class ReminderHost extends Host {
  ReminderHost({this.group = false, this.trade = false});
  final bool group, trade;
  @override
  Future<void> reply(BridgeEnvelope request) {
    if (request.name != 'notificationSettings.consumeActivation') {
      return super.reply(request);
    }
    return connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        status: 'ok',
        payload: {
          'schemaVersion': 1,
          'destination': trade
              ? 'tradeChat'
              : group
              ? 'groupChat'
              : 'directMessages',
          'ref': trade
              ? 'cccccccccccccccccccccccccccccccc'
              : group
              ? 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'
              : '00000000000000000000000000000001',
        },
      ),
    );
  }
}

class TradePort extends social.Port implements DirectMessageTradePort {
  DirectOrderContext? received;
  @override
  bool get coreEnabled => true;
  @override
  bool get supportsTradeContext => true;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String id, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) async {
    received = order;
    return const DirectSendResult('unknown');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  test('order target codec keeps context and accepts legacy payloads', () {
    final target = Conversation(
      'partner',
      'Partner',
      '',
      DateTime(2026),
      0,
      'trade',
      orderContext: const DirectOrderContext('order-1', 'Order'),
    );
    final decoded = decodeConversation(encodeConversation(target));
    expect(decoded.orderContext?.reference, 'order-1');
    expect(decoded.orderContext?.label, 'Order');
    expect(
      decodeConversation(encodeConversation(social.row)).orderContext,
      isNull,
    );
  });

  testWidgets('primary relays order send once and rejects malformed context', (
    tester,
  ) async {
    const channel = MethodChannel('starbridge/messages-primary');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'show' ? true : null,
    );
    final port = TradePort(), inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: port,
      inbox: inbox,
      navigate: (_) async {},
    );
    try {
      await binding.open();
      final request = {
        'op': 'sendTrade',
        'scope': binding.scope,
        'opening': 1,
        'ref': social.row.ref,
        'text': 'Order',
        'id': 'a' * 32,
        'order': {'kind': 'ORDER', 'reference': 'order-1', 'label': 'Order'},
      };
      final result = await social.native(channel.name, 'rpc', request) as Map;
      expect(result['status'], 'unknown');
      expect(port.received?.reference, 'order-1');
      await expectLater(
        social.native(channel.name, 'rpc', {
          ...request,
          'order': {'kind': 'ORDER', 'reference': '../invalid'},
        }),
        throwsA(isA<PlatformException>()),
      );
    } finally {
      binding.dispose();
      inbox.dispose();
      await port.close();
      messenger.setMockMethodCallHandler(channel, null);
      await tester.pump();
    }
  });

  for (final entry in [
    'top bar',
    'profile target',
    'friend target',
    'home target',
    'trade target',
    'notification route',
    'direct reminder',
    'trade reminder',
    'group reminder',
    'group intent',
    'order card',
  ]) {
    testWidgets(
      'unified Windows $entry opens window and keeps workspace',
      variant: windows,
      (tester) async {
        final host = ReminderHost(
          group: entry == 'group reminder',
          trade: entry == 'trade reminder',
        );
        host.session.acceptHostCapabilities([
          'directMessages.read',
          if (entry != 'trade reminder') 'directMessages.core',
          'notificationSettings.consumeActivation',
        ]);
        final preferences = InMemoryAppPreferences();
        final composition = AppComposition.forConnectedProduct(
          nativeHost: host,
          preferences: preferences,
          windowChrome: InMemoryWindowChrome(),
        );
        final shows = <Map>[];
        const channel = MethodChannel('starbridge/messages-primary');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'show') {
            shows.add(
              jsonDecode((call.arguments as Map)['view'] as String) as Map,
            );
            return true;
          }
          return null;
        });
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          await tester.runAsync(host.close);
          preferences.dispose();
          messenger.setMockMethodCallHandler(channel, null);
          await tester.pump();
        });
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          StarBridgeApp(
            composition: composition,
            now: () => DateTime(2026, 7, 1),
          ),
        );
        await tester.pumpAndSettle();
        expect(composition.unifiedDirectEnabled, entry != 'trade reminder');
        if (entry == 'trade target') {
          expect(
            composition.tradeChat!.onUnifiedOpen!({
              'ref': social.row.ref,
              'name': social.row.name,
              'state': 'trade',
              'orderNumber': 'order-1',
            }, const MarketChatAttachment('order-1', 'Order')),
            isTrue,
          );
        } else if (entry == 'profile target') {
          final context = tester.element(shellHint('消息'));
          unawaited(
            ChatWindowScope.open(
              context,
              OpenChatWindowIntent(target: social.row),
            ),
          );
        } else if (entry == 'home target') {
          composition.friends.snapshot = FriendsSnapshot(
            groups: {
              FriendsSection.friends: [
                FriendRow(
                  'Home peer',
                  'Peer',
                  'friend',
                  DateTime(2026),
                  targetRef: social.row.ref,
                  chatTargetRef: social.row.ref,
                  shared: const {'presence': 'AppOnline'},
                ),
              ],
            },
            results: [],
          );
          final home = appHomeFriends(composition.friends);
          home.rows!.single.message!(tester.element(shellHint('消息')));
        } else if (entry == 'friend target') {
          composition.openMessagesWindow!(social.row);
        } else if (entry == 'group intent') {
          Actions.invoke(
            tester.element(shellHint('消息')),
            const OpenGroupChatIntent('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
          );
        } else if (entry == 'direct reminder' ||
            entry == 'group reminder' ||
            entry == 'trade reminder') {
          await host.connection.send(
            BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'event',
              name: 'notificationSettings.activated',
              sessionGeneration: 4,
              sequence: 100,
              payload: {'schemaVersion': 1, 'activationId': 'a' * 32},
            ),
          );
        } else if (entry == 'notification route') {
          Actions.invoke(
            tester.element(shellHint('消息')),
            const OpenDestinationIntent('/messages'),
          );
        } else {
          await tester.tap(shellHint('消息'));
        }
        await tester.pumpAndSettle();
        expect(shows, hasLength(1));
        expect(
          tester
              .widget<StarBridgeNavigationPane>(
                find.byType(StarBridgeNavigationPane),
              )
              .selected
              .route,
          isNot('/messages'),
        );
        expect(
          shows.single['tradeChat'],
          entry == 'trade reminder' ? isTrue : isNot(true),
        );
        if (entry == 'trade reminder') {
          expect(shows.single['section'], 'trade');
          expect((shows.single['tradeRequest'] as Map)['ref'], 'cccccccccccccccccccccccccccccccc');
        }
        if (entry == 'order card') {
          final opened = <String>[];
          composition.tradeChat!.openOrderDetail = (_, ref) async {
            opened.add(ref);
          };
          await social.native(channel.name, 'rpc', {
            'opening': 1,
            'scope': shows.single['scope'],
            'op': 'openOrder',
            'reference': 'order-1',
          });
          expect(opened, ['order-1']);
        }
        if (entry == 'direct reminder') {
          expect(
            (shows.single['target'] as Map)['ref'],
            '00000000000000000000000000000001',
          );
        }
        if (entry == 'group reminder' || entry == 'group intent') {
          expect(
            shows.single['groupTarget'],
            'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
          );
        }
        if (entry == 'profile target') {
          expect((shows.single['target'] as Map)['ref'], social.row.ref);
        }
        if (entry == 'trade target') {
          expect((shows.single['target'] as Map)['orderContext'], {
            'reference': 'order-1',
            'label': 'Order',
          });
        }
      },
    );
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    for (final groupReminder in [false, true]) {
      testWidgets(
        'unified messages stays window-only on $platform without a usable window; group reminder=$groupReminder',
        variant: TargetPlatformVariant.only(platform),
        (tester) async {
          final host = ReminderHost(group: groupReminder);
          host.session.acceptHostCapabilities([
            'directMessages.read',
            'directMessages.core',
            'notificationSettings.consumeActivation',
          ]);
          final preferences = InMemoryAppPreferences();
          final composition = AppComposition.forConnectedProduct(
            nativeHost: host,
            preferences: preferences,
            windowChrome: InMemoryWindowChrome(),
          );
          const channel = MethodChannel('starbridge/messages-primary');
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          var shows = 0;
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'show') shows++;
            return false;
          });
          addTearDown(() async {
            await tester.pumpWidget(const SizedBox());
            await tester.pump();
            await tester.runAsync(host.close);
            preferences.dispose();
            messenger.setMockMethodCallHandler(channel, null);
          });
          tester.view.physicalSize = const Size(1280, 720);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            StarBridgeApp(
              composition: composition,
              now: () => DateTime(2026, 7, 1),
            ),
          );
          await tester.pumpAndSettle();
          if (groupReminder) {
            await host.connection.send(
              BridgeEnvelope(
                protocolVersion: 1,
                messageType: 'event',
                name: 'notificationSettings.activated',
                sessionGeneration: 4,
                sequence: 100,
                payload: {'schemaVersion': 1, 'activationId': 'a' * 32},
              ),
            );
          } else {
            Actions.invoke(
              tester.element(find.byType(StarBridgeNavigationPane)),
              const OpenDestinationIntent('/messages'),
            );
          }
          await tester.pumpAndSettle();
          expect(find.byType(DirectMessagesPage), findsNothing);
          expect(
            tester
                .widget<StarBridgeNavigationPane>(
                  find.byType(StarBridgeNavigationPane),
                )
                .selected
                .route,
            isNot('/messages'),
          );
          expect(shows, platform == TargetPlatform.windows ? 1 : 0);
        },
      );
    }
  }

  testWidgets(
    'window order card tap dispatches openOrder to primary authority',
    (tester) async {
      const channel = MethodChannel('starbridge/messages-surface');
      final calls = <Map>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') {
          return {
            'opening': 1,
            'revision': 1,
            'view': jsonEncode({
              'scope': 'fixture',
              'targetVersion': 1,
              'coreEnabled': true,
              'supportsSending': true,
              'supportsTradeContext': true,
              'target': encodeConversation(
                Conversation(
                  social.row.ref,
                  social.row.name,
                  '',
                  DateTime(2026),
                  0,
                  'friend',
                  orderContext: const DirectOrderContext('order-1', 'Order'),
                ),
              ),
            }),
          };
        }
        if (call.method == 'rpc') {
          final args = call.arguments as Map;
          calls.add(args);
          if (args['op'] == 'sendTrade') {
            return {'status': 'unknown'};
          }
          if (args['op'] == 'directory') {
            return [encodeConversation(social.row)];
          }
          if (args['op'] == 'history') {
            return {
              'ref': social.row.ref,
              'messages': [
                encodeMessage(
                  DirectMessage(
                    1,
                    'order-card',
                    true,
                    '',
                    DateTime(2026),
                    'trade_order',
                    tradeContext: const DirectOrderContext('order-1', 'Order'),
                  ),
                ),
              ],
              'oldest': 1,
              'latest': 1,
              'hasOlder': false,
              'state': 'friend',
              'canSend': true,
            };
          }
        }
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await tester.pumpAndSettle();
      final page = tester.widget<DirectMessagesPage>(
        find.byType(DirectMessagesPage),
      );
      expect(page.sharedModule!.pendingOrder?.reference, 'order-1');
      final port = page.sharedModule!.port as DirectMessageTradePort;
      // The secondary engine must retain the trade sender capability too.
      expect(port.supportsTradeContext, isTrue);
      await port.sendTrade(
        social.row.ref,
        'Order',
        'a' * 32,
        order: const DirectOrderContext('order-1', 'Order'),
      );
      expect(calls.last['order'], {
        'kind': 'ORDER',
        'reference': 'order-1',
        'label': 'Order',
      });
      await tester.tap(find.widgetWithText(ActionChip, 'Order · #order-1'));
      await tester.pump();
      final opened = calls.where((call) => call['op'] == 'openOrder').single;
      expect(opened['reference'], 'order-1');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
