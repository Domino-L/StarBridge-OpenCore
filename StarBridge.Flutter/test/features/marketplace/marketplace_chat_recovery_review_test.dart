import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_attention.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_read_state.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'marketplace_bridge_trade_test.dart' show Online;
import 'marketplace_chat_catchup_test.dart' show CatchUpPort;
import 'marketplace_trades_test.dart' show TradesPort;

class _Port extends CatchUpPort {
  final gates = <String, Completer<MarketRow>>{};
  Completer<MarketRow>? unreadGate;
  bool olderUnavailable = false, historyUnavailable = false, unreadRow = false;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (gates.remove(op) case final pending?) {
      calls.add((op, input));
      return pending.future;
    }
    if (op == 'unread' && unreadGate != null) {
      calls.add((op, input));
      final pending = unreadGate!;
      unreadGate = null;
      return pending.future;
    }
    if (op == 'history' &&
        (historyUnavailable || olderUnavailable && input['before'] != null)) {
      calls.add((op, input));
      throw const MarketplaceTradeError(
        'account.credential_temporarily_unavailable',
      );
    }
    if (op == 'conversations' && unreadRow) {
      calls.add((op, input));
      return {
        'rows': [
          {'ref': 'p1', 'name': 'Fixture', 'unread': 3},
        ],
      };
    }
    if (op == 'read') {
      calls.add((op, input));
      unreadRow = false;
      return {'confirmed': true};
    }
    return super.chat(op, input);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump();
  }
}

MarketplaceChatController _chat(_Port port) {
  final chat = MarketplaceChatController(port);
  addTearDown(chat.dispose);
  addTearDown(() => chat.setVisible(false));
  addTearDown(() => unawaited(port.pushes.close()));
  return chat;
}

Future<String> _bridgeRefusal(String state, {bool remote = false}) async {
  final pair = InMemoryBridgeConnection.createPair();
  final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  session.acceptHostCapabilities(['marketplace.chat']);
  const owner = BridgeAccountContext(
    environment: 'test',
    authority: 'fixture',
    subject: 'fixture',
  );
  final subscription = pair.host.incoming.listen((request) {
    final account = request.name == 'account.getCurrent';
    unawaited(
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 1,
          accountContext: state == 'signedIn' ? owner : null,
          status: !account && remote ? 'error' : 'ok',
          error: !account && remote
              ? const BridgeErrorBody(
                  code: 'marketplace.sign_in_required',
                  message: 'fixture',
                  retryable: false,
                )
              : null,
          payload: account ? {'schemaVersion': 1, 'state': state} : {},
        ),
      ),
    );
  });
  final mode = Online();
  final port = BridgeMarketplacePort(session, mode);
  try {
    await port.chat('history', {'ref': 'p1'});
    fail('Expected refusal');
  } on MarketplaceTradeError catch (e) {
    return e.code;
  } finally {
    port.dispose();
    mode.dispose();
    await subscription.cancel();
    await session.close();
    await pair.host.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final operation in ['history', 'read']) {
    testWidgets(
      'P1.2 late $operation refusal gets one recovered confirmation',
      (tester) async {
        final port = _Port()
          ..addThrough(25)
          ..unreadRow = true;
        final chat = _chat(port);
        chat.setVisible(true);
        await chat.loadConversations();
        chat.updateAccountPhase(TradeChatAccountPhase.recovering);
        final gate = port.gates[operation] = Completer<MarketRow>();
        final pending = chat.open('p1');
        await _settle(tester);
        if (operation == 'read') {
          expect(port.count('read'), 0);
          chat.activity.userActivity();
          await _settle(tester);
        }
        chat.updateAccountPhase(TradeChatAccountPhase.ready);
        gate.completeError(
          const MarketplaceTradeError('marketplace.sign_in_required'),
        );
        await pending;
        await _settle(tester);
        final before = port.count('conversations');
        await chat.catchUp();
        expect(port.count('conversations'), before + 1);
        expect(chat.failed, isFalse);
        expect(chat.threadFailed, isFalse);
        if (operation == 'read') expect(chat.conversations.single['unread'], 0);
        chat.setVisible(false);
      },
    );
  }

  testWidgets('P1.1 queued resync freezes the old anchor before live pushes', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    await chat.loadConversations();
    await chat.open('p1');
    chat.setVisible(true);
    final gate = port.listGate = Completer<MarketRow>();
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    port.addThrough(70);
    port.pushes.add({'kind': 'resync'});
    port.addThrough(71);
    port.pushes.add({
      'kind': 'message',
      'ref': 'p1',
      'message': port.messages.last,
    });
    port.pushes.add({'kind': 'resync'});
    port.listGate = null;
    gate.complete({
      'rows': [
        {'ref': 'p1', 'unread': 0},
      ],
    });
    await _settle(tester);
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 6; id <= 71; id++) id,
    ]);
    expect(chat.hasGap, isFalse);
    // The live push during the list read still requires delayed reconciliation.
    final reconciledLists = port.count('conversations');
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(port.count('conversations'), reconciledLists + 1);
    chat.setVisible(false);
  });

  testWidgets('P1.2 periodic batch consumes recovery and upgrades to history', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    await chat.loadConversations();
    await chat.open('p1');
    chat.setVisible(true);
    final lists = port.count('conversations');
    final gate = port.listGate = Completer<MarketRow>();
    await tester.pump(MarketplaceChatController.reconciliationInterval);
    chat.updateAccountPhase(TradeChatAccountPhase.recovering);
    port.addThrough(70);
    port.pushes.add({
      'kind': 'message',
      'ref': 'p1',
      'message': port.messages.last,
    });
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    port.listGate = null;
    gate.complete({
      'rows': [
        {'ref': 'p1', 'unread': 0},
      ],
    });
    await _settle(tester);
    expect(port.count('conversations'), lists + 1);
    expect(chat.thread.map((m) => m['id']), [
      for (var id = 6; id <= 70; id++) id,
    ]);
    // Recovery consumes the batch above; the live push alone requires this read.
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(port.count('conversations'), lists + 2);
    chat.setVisible(false);
  });

  testWidgets('P1.2 late unread refusal is confirmed in the recovered round', (
    tester,
  ) async {
    final port = _Port()..addThrough(25);
    final chat = _chat(port);
    chat.updateAccountPhase(TradeChatAccountPhase.recovering);
    await chat.open('p1');
    final histories = port.count('history');
    final gate = port.unreadGate = Completer<MarketRow>();
    final pending = chat.loadUnread();
    chat.updateAccountPhase(TradeChatAccountPhase.ready);
    await _settle(tester);
    port.unreadGate = null;
    gate.completeError(
      const MarketplaceTradeError('marketplace.sign_in_required'),
    );
    await pending;
    await _settle(tester);
    final before = port.count('history');
    await chat.catchUp();
    expect(port.count('history'), before + 1);
    expect(before, greaterThan(histories));
    expect(chat.threadFailed, isFalse);
    expect(port.count('unread'), greaterThanOrEqualTo(3));
  });

  testWidgets(
    'P1.3 same account attention recovery retains chat without a mounted view',
    (tester) async {
      final port = _Port()..addThrough(25);
      final chat = _chat(port);
      final market = MarketplaceController(TradesPort());
      final attention = MarketplaceAttention(market, chat);
      addTearDown(market.dispose);
      addTearDown(attention.dispose);
      attention.follow(
        signedIn: true,
        owner: 1,
        phase: TradeChatAccountPhase.ready,
      );
      await chat.loadConversations();
      await chat.open('p1');
      attention.follow(
        signedIn: false,
        owner: 1,
        phase: TradeChatAccountPhase.recovering,
      );
      expect(chat.openRef, 'p1');
      expect(chat.conversations, isNotEmpty);
      port.addThrough(70);
      attention.follow(
        signedIn: true,
        owner: 1,
        phase: TradeChatAccountPhase.ready,
      );
      await _settle(tester);
      expect(chat.thread.map((m) => m['id']), [
        for (var id = 6; id <= 70; id++) id,
      ]);
      attention.follow(
        signedIn: true,
        owner: 2,
        phase: TradeChatAccountPhase.ready,
      );
      expect(chat.thread, isEmpty);
      expect(chat.conversations, isEmpty);
      expect(chat.openRef, isNull);
      attention.follow(
        signedIn: false,
        owner: 2,
        phase: TradeChatAccountPhase.unavailable,
      );
      expect(chat.unread, 0);
    },
  );

  test('P2.1 port distinguishes temporary context from real login and remote refusal', () async {
    expect(
      await _bridgeRefusal('credentialTemporarilyUnavailable'),
      'account.credential_temporarily_unavailable',
    );
    expect(await _bridgeRefusal('signedOut'), 'marketplace.sign_in_required');
    final remote = await _bridgeRefusal('signedIn', remote: true);
    expect(
      TradeChatReadState.isRecovering(
        MarketplaceTradeError(remote),
        TradeChatAccountPhase.recovering,
      ),
      isFalse,
    );
    expect(
      isTradeChatAuthorizationFailure(MarketplaceTradeError(remote)),
      isTrue,
    );
    expect(
      TradeChatReadState.isRecovering(
        const MarketplaceTradeError('marketplace.sign_in_required'),
        TradeChatAccountPhase.confirming,
      ),
      isFalse,
    );
  });

  testWidgets(
    'P2.2 recovered in-flight list is consumed once and forbidden stays blocked',
    (tester) async {
      final port = _Port()..addThrough(25);
      final chat = _chat(port);
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      final gate = port.listGate = Completer<MarketRow>();
      final pending = chat.catchUp();
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      port.listGate = null;
      gate.complete({
        'rows': [
          {'ref': 'p1', 'unread': 0},
        ],
      });
      await pending;
      await _settle(tester);
      expect(port.count('conversations'), 1);
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      port.failure = 'marketplace.forbidden';
      await chat.catchUp();
      final refused = port.count('conversations');
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      await _settle(tester);
      await chat.catchUp();
      expect(port.count('conversations'), refused);
      expect(chat.failed, isTrue);
    },
  );

  testWidgets(
    'P2.3 older cursor retries once after recovery and stays generation scoped',
    (tester) async {
      final port = _Port()..addThrough(65);
      final chat = _chat(port);
      await chat.open('p1');
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      port.olderUnavailable = true;
      await chat.loadOlder();
      final before = port.calls.where((c) => c.$1 == 'history').length;
      port.olderUnavailable = false;
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      await _settle(tester);
      final retried = port.calls
          .where((c) => c.$1 == 'history')
          .skip(before)
          .toList();
      expect(retried.first.$2['before'], isNull);
      await chat.loadOlder(); // Recompute from the current history proof.
      expect(chat.thread.any((m) => m['id'] == 26), isTrue);
      expect(
        port.calls
            .where((c) => c.$1 == 'history')
            .skip(before)
            .where((c) => c.$2['before'] == 46),
        hasLength(1),
      );
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      port.olderUnavailable = true;
      await chat.loadOlder();
      port.olderUnavailable = false;
      await chat.open('p2');
      final start = port.calls.length;
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      await _settle(tester);
      expect(
        port.calls
            .skip(start)
            .where((c) => c.$1 == 'history')
            .every((c) => c.$2['ref'] == 'p2' && c.$2['before'] == null),
        isTrue,
      );
    },
  );

  testWidgets(
    'P2.4 cached unread recovery focuses; later user input marks read',
    (tester) async {
      final port = _Port()
        ..addThrough(25)
        ..unreadRow = true;
      final chat = _chat(port);
      chat.setVisible(true);
      await chat.loadConversations();
      chat.updateAccountPhase(TradeChatAccountPhase.recovering);
      port.historyUnavailable = true;
      await chat.open('p1');
      expect(port.count('focus'), 0);
      expect(port.count('read'), 0);
      port.historyUnavailable = false;
      chat.updateAccountPhase(TradeChatAccountPhase.ready);
      await _settle(tester);
      expect(port.count('focus'), 1);
      expect(port.count('read'), 0);
      chat.activity.userActivity();
      await _settle(tester);
      expect(port.count('read'), 1);
      expect(chat.conversations.single['unread'], 0);
      await chat.catchUp();
      expect(port.count('focus'), 1);
      expect(port.count('read'), 1);
      chat.setVisible(false);
    },
  );
}
