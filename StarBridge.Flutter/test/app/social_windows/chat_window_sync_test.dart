import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/direct_message_refresh.dart';
import 'package:starbridge_flutter/app/composition/messages_unread.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/app/social_windows/window_message_groups.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'social_window_test.dart' as social;
import '../message_reception_bridge_test.dart' show Host;

class GroupHost extends Host {
  @override
  Future<void> reply(BridgeEnvelope request) {
    if (!request.name.startsWith('socialSpaces.')) return super.reply(request);
    return connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: request.accountContext,
        status: 'ok',
        payload: {
          'schemaVersion': 1,
          'data': request.payload['operation'] == 'markRead'
              ? request.payload['through'] ?? request.payload['throughSequence']
              : {'items': [], 'nextAfter': null},
        },
      ),
    );
  }
}

class ReceiptPort extends social.Port
    implements
        DirectMessageReadScopePort,
        DirectReadReceiptPort,
        DirectMessageTradePort {
  ReceiptPort(this.scope, this.state);
  final DirectMessageReadScope scope;
  final List<int> state;
  @override
  DirectMessageReadScope get readScope => scope;
  @override
  void Function() observeReadScope(void Function(bool) changed) => () {};
  @override
  bool get coreEnabled => true;
  @override
  bool get supportsTradeContext => true;
  @override
  bool get supportsReadReceipts => true;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String id, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) async => const DirectSendResult('unknown');
  @override
  Future<List<Conversation>> directory() async => [
    Conversation(
      social.row.ref,
      'Peer',
      '',
      DateTime(2026),
      state.single,
      'friend',
      conversationKey: 'peer-key',
    ),
  ];
  @override
  Future<DirectReadReceipt> markRead(String ref, int through) async {
    state[0] = 0;
    return DirectReadReceipt(through, 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const primary = MethodChannel('starbridge/messages-primary');
  const surface = MethodChannel('starbridge/messages-surface');

  testWidgets(
    'primary group channel reuses owner port and refuses non-group or arbitrary operations',
    (t) async {
      final host = GroupHost();
      host.session.acceptHostCapabilities(['socialSpaces.core']);
      final inbox = NotificationInboxController(null);
      messenger.setMockMethodCallHandler(primary, (_) async => true);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: social.Port(),
        groups: BridgeSocialSpaces(host.session),
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open(groupTarget: 'a' * 32);
      Future<Object?> request(String operation, Map fields) =>
          social.native(primary.name, 'rpc', {
            'opening': 1,
            'scope': binding.scope,
            'op': 'groups',
            'operation': operation,
            'fields': fields,
          });
      expect((await request('list', {'kind': 'GROUP'})) as Map, {
        'items': [],
        'nextAfter': null,
      });
      final call = host.requests.singleWhere(
        (r) => r.name == 'socialSpaces.read',
      );
      expect(call.payload['kind'], 'GROUP');
      expect(call.payload['operation'], 'list');
      expect(call.accountContext, isNotNull);
      expect(
        binding.snapshot['view'] as String,
        isNot(contains('accountContext')),
      );
      await expectLater(
        request('list', {'kind': 'PARTY'}),
        throwsA(isA<PlatformException>()),
      );
      await expectLater(
        request('account.getCurrent', {}),
        throwsA(isA<PlatformException>()),
      );
      binding.invalidate();
      expect(
        jsonDecode(binding.snapshot['view'] as String)['groupTarget'],
        isNull,
      );
      binding.dispose();
      inbox.dispose();
      await t.pump();
      await t.runAsync(host.close);
      messenger.setMockMethodCallHandler(primary, null);
    },
  );

  testWidgets(
    'window receipt synchronizes unified main badge and taskbar immediately',
    (t) async {
      final scope = DirectMessageReadScope(Object(), 1, 0);
      final account = ValueNotifier(
        const AccountProjection.loading().copyWith(
          generation: 1,
          sessionState: AccountSessionState.signedIn,
        ),
      );
      final state = [2];
      final source = DirectMessageRefresh(ReceiptPort(scope, state), account);
      final view = source.borrow(ReceiptPort(scope, state));
      final inbox = NotificationInboxController(null);
      final badge = composeMessagesUnread(source.unread, null)!;
      final publications = <Map<String, Object?>>[];
      final attention = TaskbarAttentionBinding(
        scope: TaskbarAttentionScope(),
        changes: [source.unread],
        pending: () => source.unread.value > 0,
        reduceMotion: () => false,
        publish: (value) async => publications.add(value),
      );
      messenger.setMockMethodCallHandler(primary, (_) async => true);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: view,
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open();
      await view.directory();
      await t.pump();
      expect(badge.value, 2);
      expect(publications.last['pending'], isTrue);
      final proxy = WindowMessagesPort(
        (op, args) => social.native(primary.name, 'rpc', {
          ...args,
          'op': op,
          'opening': 1,
          'scope': binding.scope,
        }),
        () => {'supportsRead': true, 'coreEnabled': true},
      );
      await proxy.markRead(social.row.ref, 2);
      await t.pump(); // No timer advancement or activity hint.
      expect(badge.value, 0);
      expect(publications.last['pending'], isFalse);
      await proxy.close();
      attention.dispose();
      binding.dispose();
      source.dispose();
      inbox.dispose();
      account.dispose();
      messenger.setMockMethodCallHandler(primary, null);
      await t.pump();
    },
  );

  for (final retireIdentity in [false, true]) {
    testWidgets(
      'window group list, target and draft; identity retirement=$retireIdentity',
      (t) async {
        t.view.physicalSize = const Size(1100, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        final operations = <String>[];
        var blocked = false;
        messenger.setMockMethodCallHandler(surface, (call) async {
          if (call.method == 'ready') {
            return {
              'opening': 1,
              'revision': 1,
              'view': jsonEncode({
                'scope': 'groups-fixture',
                'targetVersion': 1,
                'groups': true,
                'groupGeneration': 1,
                'groupTarget': 'g1',
                'identityLosses': 0,
              }),
            };
          }
          if (call.method != 'rpc') return null;
          final a = call.arguments as Map;
          if (a['op'] == 'directory') return [];
          if (a['op'] != 'groups') return true;
          final op = a['operation'] as String;
          operations.add(op);
          return switch (op) {
            'list' => {
              'items': [
                if (!blocked)
                  {
                    'kind': 'GROUP',
                    'spaceKey': 'g1',
                    'name': 'Window group',
                    'joinMode': 'INVITE_ONLY',
                    'capacity': 20,
                  },
              ],
              'nextAfter': null,
            },
            'invitations' => {'items': [], 'nextAfter': null},
            'history' => {
              'generation': 1,
              'latestSequence': 0,
              'lastReadSequence': 0,
              'messages': [],
            },
            'members' => [],
            _ => true,
          };
        });
        await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
        await t.pump();
        await social.native(surface.name, 'viewportActive', true);
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
        final context = t.element(find.byType(DirectMessagesPage));
        final groups = MessageGroupsScope.maybeOf(context);
        expect(groups, isNotNull);
        expect(groups!.groups.single.name, 'Window group');
        expect(groups.selected?.ref.key, 'g1');
        expect(find.text('Window group'), findsWidgets);
        expect(operations, containsAll(['list', 'history', 'members']));
        await t.enterText(
          find.byKey(const Key('social-spaces-draft')),
          'group draft',
        );
        final captured =
            await social.native(surface.name, 'captureIdleState', null) as Map;
        expect(
          captured['canReclaim'],
          isFalse,
          reason:
              'The same group composer must not be discarded on idle reclaim',
        );
        if (retireIdentity) {
          blocked = true;
          await social.native(surface.name, 'snapshot', {
            'opening': 1,
            'revision': 2,
            'view': jsonEncode({
              'scope': 'groups-fixture',
              'targetVersion': 2,
              'groups': true,
              'groupGeneration': 1,
              'identityLosses': 1,
            }),
          });
          for (var i = 0; i < 6; i++) {
            await t.pump();
          }
          final current = MessageGroupsScope.maybeOf(
            t.element(find.byType(DirectMessagesPage)),
          )!;
          expect(current.selected, isNull);
          expect(current.groups, isEmpty);
        } else {
          for (final discard in [false, true]) {
            await social.native(surface.name, 'snapshot', {
              'opening': 1,
              'revision': discard ? 3 : 2,
              'view': jsonEncode({
                'scope': 'groups-fixture',
                'targetVersion': discard ? 3 : 2,
                'groups': true,
                'groupGeneration': 1,
                'identityLosses': 0,
                'target': encodeConversation(social.row),
              }),
            });
            await t.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('group-leave-keep')),
              findsOneWidget,
            );
            expect(groups.selected?.ref.key, 'g1');
            await t.tap(
              find.byKey(
                ValueKey(discard ? 'group-leave-discard' : 'group-leave-keep'),
              ),
            );
            await t.pumpAndSettle();
            final module = t
                .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
                .sharedModule!;
            if (discard) {
              expect(groups.selected, isNull);
              expect(module.selected?.ref, social.row.ref);
            } else {
              expect(groups.selected?.ref.key, 'g1');
              expect(find.text('group draft'), findsOneWidget);
              expect(module.selected, isNull);
            }
          }
        }
        await t.pumpWidget(const SizedBox());
        messenger.setMockMethodCallHandler(surface, null);
        await t.pump();
      },
    );
  }

  testWidgets(
    'group activity hint refreshes passive directory lines without a polling loop',
    (t) async {
      var now = DateTime(2026), passiveReads = 0;
      final proxy = WindowMessageGroups(
        (op, a) async {
          final fields = a['fields'] as Map;
          switch (a['operation']) {
            case 'list':
              return {
                'items': [
                  {
                    'kind': 'GROUP',
                    'spaceKey': 'g1',
                    'name': 'Group',
                    'joinMode': 'INVITE_ONLY',
                    'capacity': 20,
                  },
                ],
                'nextAfter': null,
              };
            case 'invitations':
              return {'items': [], 'nextAfter': null};
            case 'history':
              if (fields['passive'] == true) passiveReads++;
              return {
                'generation': 1,
                'latestSequence': 0,
                'lastReadSequence': 0,
                'messages': [],
              };
          }
          return [];
        },
        1,
        now: () => now,
      );
      proxy.groups.setVisible(true);
      await t.pump();
      now = now.add(MessageGroups.interval);
      await t.pump(MessageGroups.interval);
      await t.pump();
      final baseline = passiveReads;
      expect(baseline, greaterThan(0));
      now = now.add(MessageGroups.interval);
      proxy.refresh();
      await t.pump();
      await t.pump(MessageGroups.interval);
      expect(passiveReads, greaterThan(baseline));
      proxy.dispose();
      await t.pump();
    },
  );

  testWidgets(
    'unified messages window reclaims once after ten hidden minutes',
    (t) async {
      var reclaims = 0;
      messenger.setMockMethodCallHandler(primary, (call) async {
        if (call.method == 'reclaim') reclaims++;
        return true;
      });
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: ReceiptPort(DirectMessageReadScope(Object(), 1, 0), [0]),
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open();
      await social.native(primary.name, 'hidden', {'opening': 1});
      await t.pump(const Duration(minutes: 9, seconds: 59));
      expect(reclaims, 0);
      await t.pump(const Duration(seconds: 1));
      expect(reclaims, 1);
      await t.pump(const Duration(minutes: 20));
      expect(reclaims, 1);
      binding.dispose();
      inbox.dispose();
      messenger.setMockMethodCallHandler(primary, null);
      await t.pump();
    },
  );

  testWidgets(
    'unified idle memory blocks text and order draft and restores order conversation and directory',
    (t) async {
      t.view.physicalSize = const Size(1100, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      Map? retained;
      final selected = Conversation(
        'order-peer',
        'Trader',
        '',
        DateTime(2026),
        0,
        'trade',
        conversationKey: 'trade-key',
        orderContext: const DirectOrderContext('order-7', 'Order seven'),
      );
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') {
          return {
            'opening': 1,
            'revision': 1,
            'retainedState': ?retained,
            'view': jsonEncode({
              'scope': 'unified-idle',
              'targetVersion': 1,
              'target': encodeConversation(selected),
              'coreEnabled': true,
              'supportsTradeContext': true,
              'supportsSending': true,
            }),
          };
        }
        if (call.method != 'rpc') return null;
        final a = call.arguments as Map;
        if (a['op'] == 'directory') return [encodeConversation(selected)];
        if (a['op'] == 'history') {
          return {
            'ref': a['ref'],
            'messages': [],
            'oldest': 0,
            'latest': 0,
            'hasOlder': false,
            'state': 'trade',
            'canSend': true,
          };
        }
        return true;
      });
      Future<DirectMessagesModule> mount() async {
        await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
        for (var i = 0; i < 5; i++) {
          await t.pump();
        }
        return t
            .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
            .sharedModule!;
      }

      Future<Map> capture() async =>
          await social.native(surface.name, 'captureIdleState', null) as Map;
      var module = await mount();
      expect(module.pendingOrder?.reference, 'order-7');
      expect((await capture())['canReclaim'], isFalse);
      module.setOrderContext(null);
      module.editDraft('unsent text');
      expect((await capture())['canReclaim'], isFalse);
      module.clearDraft();
      expect((await capture())['canReclaim'], isTrue);
      retained = (await capture())['state'] as Map;
      await t.pumpWidget(const SizedBox());
      module = await mount();
      expect(module.selected?.ref, selected.ref);
      expect(module.selected?.orderContext, isNull);
      expect(module.pendingOrder, isNull);
      module.setOrderContext(null);
      module.back();
      await t.pump();
      retained = (await capture())['state'] as Map;
      await t.pumpWidget(const SizedBox());
      module = await mount();
      expect(module.selected, isNull);
      await t.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(surface, null);
      await t.pump();
    },
  );
}
