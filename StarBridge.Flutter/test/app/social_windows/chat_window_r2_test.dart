import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_composer.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_reply.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/group_unread_ledger.dart';
import 'package:starbridge_flutter/app/composition/messages_unread.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_flutter/shared/auxiliary_window_memory.dart';
import 'package:starbridge_flutter/shared/trade_chat_slot.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, app;
import 'social_window_test.dart' as social;
import 'chat_window_sync_test.dart' show GroupHost;

class DelayedHistory extends social.Port implements DirectMessageTradePort {
  @override
  bool get coreEnabled => true;
  @override
  bool get supportsTradeContext => true;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) async => const DirectSendResult('unknown');
  final pendingHistory = Completer<DirectPage>();
  final refs = <String>[];
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) {
    refs.add(ref);
    return refs.length == 1 ? pendingHistory.future : super.history(ref);
  }
}

class ReplyPort extends social.Port implements DirectMessageReplyPort {
  String? quoted;
  bool refuseReplies = false;
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(
    ref,
    [
      DirectMessage(
        1,
        'original',
        true,
        'original message',
        DateTime(2026),
        null,
      ),
    ],
    1,
    1,
    false,
    'friend',
    canSend: true,
  );
  @override
  bool get repliesAvailable => true;
  @override
  Future<bool> readRepliesAvailable() async {
    if (refuseReplies) {
      throw PlatformException(code: 'messages.read.identity_lost');
    }
    return true;
  }

  @override
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String clientMessageId,
    String replyToMessageId,
  ) async {
    quoted = replyToMessageId;
    return const DirectSendResult('unknown');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  testWidgets('R2 P2-8 legacy trade reminder selects conversation in window', (
    t,
  ) async {
    final host = GroupHost();
    final preferences = InMemoryAppPreferences();
    final composition = AppComposition.forConnectedProduct(
      nativeHost: host,
      preferences: preferences,
      windowChrome: InMemoryWindowChrome(),
    );
    composition.tradeChat!.requestOpen('legacy-peer');
    expect(composition.tradeChat!.pendingRef, 'legacy-peer');
    final inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: social.Port(),
      tradeChat: composition.tradeChat,
      inbox: inbox,
      navigate: (_) async {},
    );
    const surface = MethodChannel('starbridge/messages-surface');
    expect(
      jsonDecode(binding.snapshot['view'] as String)['tradeRequest']['ref'],
      'legacy-peer',
    );
    final initialSnapshot = {...binding.snapshot, 'opening': 1};
    messenger.setMockMethodCallHandler(surface, (call) async {
      if (call.method == 'ready') return initialSnapshot;
      if (call.method != 'rpc') return null;
      final args = call.arguments as Map;
      if (args['op'] == 'directory') return [];
      if (args['op'] == 'trade') {
        return {
          'rows': args['operation'] == 'conversations'
              ? [
                  {
                    'ref': 'legacy-peer',
                    'name': 'Legacy peer',
                    'unreadCount': 0,
                  },
                ]
              : [],
          'count': 0,
        };
      }
      return false;
    });
    await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
    await t.pumpAndSettle();
    final context = t.element(find.byType(DirectMessagesPage));
    expect(TradeChatSlot.maybeOf(context), isNotNull);
    expect(AuxiliaryWindowScope.maybeOf(context)!.values['tradeTab'], isTrue);
    final window = t.widget<MarketplaceTradeChatView>(
      find.byType(MarketplaceTradeChatView),
    );
    expect(window.c.openRef, 'legacy-peer');
    await t.pumpWidget(const SizedBox());
    binding.dispose();
    inbox.dispose();
    messenger.setMockMethodCallHandler(surface, null);
    await t.pump();
    await t.runAsync(host.close);
    composition.dispose();
    preferences.dispose();
  });

  testWidgets('R2 P2-1 latest target survives an in-flight initial history', (
    t,
  ) async {
    final port = DelayedHistory();
    final module = DirectMessagesModule(port);
    final first = Conversation(
      'first',
      'First',
      '',
      DateTime(2026),
      0,
      'friend',
    );
    final second = Conversation(
      'second',
      'Second',
      '',
      DateTime(2026),
      0,
      'friend',
      orderContext: const DirectOrderContext('second-order', 'Second order'),
    );
    Widget page(Conversation target) => MaterialApp(
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('zh'),
      ),
      localizationsDelegates: const [
        AppStringsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppStrings.supportedLocales,
      home: Scaffold(
        body: DirectMessagesPage(
          createPort: () => port,
          sharedModule: module,
          initialConversation: target,
          onBack: () {},
        ),
      ),
    );
    await t.pumpWidget(page(first));
    await t.pump();
    expect(port.refs, ['first']);
    await t.pumpWidget(page(second));
    await t.pump();
    port.pendingHistory.complete(
      DirectPage('first', [], 0, 0, false, 'friend'),
    );
    await t.pumpAndSettle();
    expect(module.selected?.ref, 'second');
    expect(module.pendingOrder?.reference, 'second-order');
    expect(port.refs, ['first', 'second']);
    await t.pumpWidget(const SizedBox());
    module.dispose();
    await t.pump();
  });

  testWidgets('R2 P2-2 reclaim remembers location without removed order', (
    t,
  ) async {
    const surface = MethodChannel('starbridge/messages-surface');
    Map? retained;
    final target = Conversation(
      'order-peer',
      'Order peer',
      '',
      DateTime(2026),
      0,
      'trade',
      orderContext: const DirectOrderContext('old-order', 'Old order'),
    );
    messenger.setMockMethodCallHandler(surface, (call) async {
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'retainedState': ?retained,
          'view': jsonEncode({
            'scope': 'reclaim-order',
            'targetVersion': 1,
            'target': encodeConversation(target),
            'supportsTradeContext': true,
            'coreEnabled': true,
          }),
        };
      }
      if (call.method != 'rpc') return null;
      final args = call.arguments as Map;
      if (args['op'] == 'directory') {
        return []; // Keep selected's original context.
      }
      if (args['op'] == 'history') {
        return {
          'ref': args['ref'],
          'messages': [],
          'oldest': 0,
          'latest': 0,
          'hasOlder': false,
          'state': 'trade',
          'canSend': true,
        };
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
    Future<void> mount() async {
      await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await t.pumpAndSettle();
    }

    DirectMessagesModule current() => t
        .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
        .sharedModule!;
    await mount();
    expect(current().pendingOrder, isNotNull);
    current().setOrderContext(null);
    await t.pump();
    final captured =
        await social.native(surface.name, 'captureIdleState', null) as Map;
    retained = captured['state'] as Map;
    expect(captured['canReclaim'], isTrue);
    expect((retained['conversation'] as Map)['orderContext'], isNull);
    await t.pumpWidget(const SizedBox());
    await mount();
    expect(current().selected?.ref, target.ref);
    expect(current().pendingOrder, isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump();
  });

  testWidgets('R2 P2-6 forwarded group receipt clears main badge', (t) async {
    final host = GroupHost();
    host.session.acceptHostCapabilities(['socialSpaces.core']);
    final ledger = GroupUnreadLedger.of(host.session);
    final badge = composeMessagesUnread(null, null, groups: ledger)!;
    const ref = (kind: SocialSpaceKind.group, key: 'g1');
    ledger.record(
      ref,
      SocialSpaceHistory.fromJson({
        'generation': 1,
        'latestSequence': 3,
        'lastReadSequence': 0,
        'messages': [],
      }),
    );
    expect(badge.value, 3);
    const primary = MethodChannel('starbridge/messages-primary');
    messenger.setMockMethodCallHandler(primary, (_) async => true);
    final inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: social.Port(),
      groups: BridgeSocialSpaces(host.session),
      inbox: inbox,
      navigate: (_) async {},
    );
    await binding.open();
    await social.native(primary.name, 'rpc', {
      'opening': 1,
      'scope': binding.scope,
      'op': 'groups',
      'write': true,
      'operation': 'markRead',
      'fields': {'kind': 'GROUP', 'spaceKey': 'g1', 'throughSequence': 3},
    });
    expect(badge.value, 0);
    binding.dispose();
    inbox.dispose();
    messenger.setMockMethodCallHandler(primary, null);
    await t.pump();
    await t.runAsync(host.close);
  });

  testWidgets('R2 P2-7 window offers reply and forwards quoted send', (
    t,
  ) async {
    const primary = MethodChannel('starbridge/messages-primary');
    messenger.setMockMethodCallHandler(primary, (_) async => true);
    final port = ReplyPort(), inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: port,
      inbox: inbox,
      navigate: (_) async {},
    );
    await binding.open();
    final proxy = WindowMessagesPort(
      (op, args) => social.native(primary.name, 'rpc', {
        ...args,
        'op': op,
        'opening': 1,
        'scope': binding.scope,
      }),
      () => {'supportsSending': true, 'replyCapable': true},
    );
    final module = DirectMessagesModule(proxy);
    await t.pumpWidget(
      app(
        DirectMessagesPage(
          createPort: () => proxy,
          sharedModule: module,
          initialConversation: social.row,
          onBack: () {},
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byType(DirectMessageBody), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('chat-menu-reply')));
    await t.pumpAndSettle();
    module.editDraft('quoted');
    t
        .widget<DirectMessageComposer>(find.byType(DirectMessageComposer))
        .onSend!();
    await t.pumpAndSettle();
    expect(port.quoted, 'original');
    await t.pumpWidget(const SizedBox());
    port.refuseReplies = true;
    expect(
      await (proxy as DirectMessageReplyPort).readRepliesAvailable(),
      isFalse,
    );
    expect((proxy as DirectMessageReplyPort).repliesAvailable, isFalse);
    module.dispose();
    binding.dispose();
    inbox.dispose();
    messenger.setMockMethodCallHandler(primary, null);
    await t.pump();
  });
}
