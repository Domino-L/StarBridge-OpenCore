import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../app/social_windows/social_window_test.dart' show native;
import '../friends/social_layout_test.dart' show size;

class RecoveringPort implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final errors = <String, String>{};
  final calls = <String>[];
  Completer<MarketRow>? listGate;
  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;
  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) async {
    calls.add(operation);
    if (errors[operation] case final code?) throw MarketplaceTradeError(code);
    if (operation == 'conversations' && listGate != null) {
      return listGate!.future;
    }
    return switch (operation) {
      'conversations' => {
        'rows': [
          {'ref': 'p1', 'name': 'Fixture Trader', 'unread': 0},
        ],
      },
      'history' => {
        'rows': [
          {'id': 1, 'content': 'Cached message', 'mine': false},
        ],
      },
      _ => {},
    };
  }
}

Future<void> mount(
  WidgetTester tester,
  MarketplaceChatController chat,
  ValueNotifier<AccountProjection> account,
) async {
  size(tester, const Size(1280, 720));
  await tester.pumpWidget(
    AccountPresenceScope(
      account: account,
      connection: null,
      child: scopedApp(
        Scaffold(
          body: MarketplaceTradeChatView(chat, header: const Text('交易消息')),
        ),
        InteractionSuite.scan,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'detached trade chat follows primary account recovery snapshots',
    (tester) async {
      size(tester, const Size(1280, 720));
      const channel = MethodChannel('starbridge/messages-surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var recovering = true, listReads = 0;
      Map<String, Object?> snapshot(int revision) => {
        'opening': 1,
        'revision': revision,
        'view': jsonEncode({
          'scope': 'fixture',
          'targetVersion': 1,
          'tradeChat': true,
          'account': {
            'state': recovering
                ? 'credentialTemporarilyUnavailable'
                : 'signedIn',
          },
        }),
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') return snapshot(1);
        if (call.method != 'rpc') return null;
        final args = call.arguments as Map;
        if (args['op'] == 'directory') return [];
        if (args['op'] == 'trade' && args['operation'] == 'conversations') {
          listReads++;
          if (recovering) {
            throw PlatformException(code: 'marketplace.sign_in_required');
          }
          return {
            'rows': [
              {'ref': 'p1', 'name': 'Fixture Trader', 'unread': 0},
            ],
          };
        }
        return {};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await tester.pumpAndSettle();
      await native(channel.name, 'viewportActive', true);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey(('trade-chat-group', true))));
      await tester.pumpAndSettle();
      expect(find.text('账号恢复后会自动同步。'), findsOneWidget);
      expect(find.byKey(const Key('trade-chat-retry')), findsNothing);
      final before = listReads;
      recovering = false;
      await native(channel.name, 'snapshot', snapshot(2));
      await tester.pumpAndSettle();
      expect(listReads, before + 1);
      expect(find.text('Fixture Trader'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('recovering list uses the DM sync hint and reloads on recovery', (
    tester,
  ) async {
    final port = RecoveringPort()
      ..errors['conversations'] = 'marketplace.sign_in_required';
    final chat = MarketplaceChatController(port);
    final account = ValueNotifier(
      const AccountProjection.loading().copyWith(
        sessionState: AccountSessionState.credentialTemporarilyUnavailable,
      ),
    );
    addTearDown(account.dispose);
    addTearDown(port.pushes.close);
    addTearDown(chat.dispose);
    await mount(tester, chat, account);

    expect(find.text('账号恢复后会自动同步。'), findsOneWidget);
    expect(find.byType(StarBridgePageState), findsOneWidget);
    // The conversation side keeps a plain line while the list has the card.
    expect(find.text('选择一个会话'), findsOneWidget);
    expect(find.text('交易里和对方的对话会列在左边。'), findsNothing);
    expect(find.byKey(const Key('trade-chat-retry')), findsNothing);
    expect(chat.failed, isFalse);

    port.errors.clear();
    final before = port.calls.where((op) => op == 'conversations').length;
    account.value = account.value.copyWith(
      sessionState: AccountSessionState.signedIn,
    );
    await tester.pumpAndSettle();
    expect(port.calls.where((op) => op == 'conversations').length, before + 1);
    expect(find.text('Fixture Trader'), findsOneWidget);
    expect(find.text('账号恢复后会自动同步。'), findsNothing);
    expect(find.text('交易里和对方的对话会列在左边。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final state in [
    AccountSessionState.loading,
    AccountSessionState.credentialTemporarilyUnavailable,
  ]) {
    testWidgets(
      '$state keeps cached conversations and history while recovering',
      (tester) async {
        final port = RecoveringPort();
        final chat = MarketplaceChatController(port);
        final account = ValueNotifier(
          const AccountProjection.loading().copyWith(
            sessionState: AccountSessionState.signedIn,
          ),
        );
        addTearDown(account.dispose);
        addTearDown(port.pushes.close);
        addTearDown(chat.dispose);
        await mount(tester, chat, account);
        await chat.open('p1');
        await tester.pumpAndSettle();
        account.value = account.value.copyWith(sessionState: state);
        port.errors.addAll({
          'conversations': 'marketplace.sign_in_required',
          'history': 'account.credential_temporarily_unavailable',
        });
        await chat.catchUp();
        await tester.pumpAndSettle();

        expect(find.text('Fixture Trader'), findsNWidgets(2));
        expect(find.text('Cached message'), findsOneWidget);
        expect(find.text('账号恢复后会自动同步。'), findsNWidgets(2));
        expect(find.byType(StarBridgePageState), findsNWidgets(2));
        expect(find.byKey(const Key('trade-chat-thread-retry')), findsNothing);
        expect(chat.failed, isFalse);
        expect(chat.threadFailed, isFalse);

        port.errors.clear();
        final historyReads = port.calls.where((op) => op == 'history').length;
        account.value = account.value.copyWith(
          sessionState: AccountSessionState.signedIn,
        );
        await tester.pumpAndSettle();
        expect(
          port.calls.where((op) => op == 'history').length,
          historyReads + 1,
        );
        expect(chat.thread.single['content'], 'Cached message');
        expect(find.text('账号恢复后会自动同步。'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final state in [
    AccountSessionState.signedOut,
    AccountSessionState.reauthorizationRequired,
    AccountSessionState.signedIn,
  ]) {
    testWidgets('$state does not reinterpret a sign-in refusal as recovery', (
      tester,
    ) async {
      final port = RecoveringPort()
        ..errors['conversations'] = 'marketplace.sign_in_required';
      final chat = MarketplaceChatController(port);
      final account = ValueNotifier(
        const AccountProjection.loading().copyWith(sessionState: state),
      );
      addTearDown(account.dispose);
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      await mount(tester, chat, account);
      expect(find.byKey(const Key('trade-chat-retry')), findsOneWidget);
      expect(find.text('账号恢复后会自动同步。'), findsNothing);
      expect(chat.failed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final code in [
    'marketplace.forbidden',
    'marketplace.reauthorize_required',
    'account.reauthorization_required',
    'marketplace.unavailable',
  ]) {
    testWidgets('$code keeps both retry actions even during account recovery', (
      tester,
    ) async {
      final port = RecoveringPort()..errors['history'] = code;
      final chat = MarketplaceChatController(port);
      final account = ValueNotifier(
        const AccountProjection.loading().copyWith(
          sessionState: AccountSessionState.credentialTemporarilyUnavailable,
        ),
      );
      addTearDown(account.dispose);
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      await mount(tester, chat, account);
      await chat.open('p1');
      await tester.pumpAndSettle();
      expect(chat.threadFailed, isTrue);
      expect(find.byKey(const Key('trade-chat-thread-retry')), findsOneWidget);
      expect(find.text('账号恢复后会自动同步。'), findsNothing);

      await chat.close();
      port.errors['conversations'] = code;
      await chat.loadConversations();
      // Keep the original behavior: cached lists do not replace rows with retry.
      expect(chat.failed, isTrue);
      chat.reset();
      await chat.loadConversations();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('trade-chat-retry')), findsOneWidget);
      expect(find.text('账号恢复后会自动同步。'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  test(
    'Host recovery code is distinct even without an account scope',
    () async {
      final port = RecoveringPort()
        ..errors['conversations'] =
            'account.credential_temporarily_unavailable';
      final chat = MarketplaceChatController(port);
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      await chat.loadConversations();
      expect(chat.recovering, isTrue);
      expect(chat.failed, isFalse);
      chat.reset();
      expect(chat.recovering, isFalse);
      expect(chat.threadRecovering, isFalse);
    },
  );

  testWidgets(
    'empty history recovers on the existing automatic reconciliation',
    (tester) async {
      final port = RecoveringPort()
        ..errors['history'] = 'account.credential_temporarily_unavailable';
      final chat = MarketplaceChatController(port);
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      size(tester, const Size(1280, 720));
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: MarketplaceTradeChatView(chat, header: const Text('交易消息')),
          ),
          InteractionSuite.scan,
        ),
      );
      await tester.pumpAndSettle();
      await chat.open('p1');
      await tester.pumpAndSettle();
      expect(chat.thread, isEmpty);
      expect(chat.threadFailed, isFalse);
      expect(find.text('账号恢复后会自动同步。'), findsOneWidget);
      expect(find.byKey(const Key('trade-chat-thread-retry')), findsNothing);
      port.errors.clear();
      final before = port.calls.where((op) => op == 'history').length;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pumpAndSettle();
      expect(port.calls.where((op) => op == 'history').length, before + 1);
      expect(find.text('Cached message'), findsOneWidget);
      expect(find.text('账号恢复后会自动同步。'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'recovery that finishes during a pending read retries automatically',
    (tester) async {
      final port = RecoveringPort()..listGate = Completer<MarketRow>();
      final chat = MarketplaceChatController(port);
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      addTearDown(port.pushes.close);
      addTearDown(chat.dispose);
      final read = chat.loadConversations();
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      final gate = port.listGate!;
      port.listGate = null;
      gate.completeError(
        const MarketplaceTradeError('marketplace.sign_in_required'),
      );
      await read;
      await tester.pumpAndSettle();
      expect(port.calls.where((op) => op == 'conversations').length, 2);
      expect(chat.conversations.single['ref'], 'p1');
      expect(chat.failed, isFalse);
    },
  );
}
