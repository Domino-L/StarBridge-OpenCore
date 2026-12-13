import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'marketplace_bridge_trade_test.dart' show Online;
import 'marketplace_chat_periodic_test.dart' show PeriodicPort;

class _ProvisionalPort extends PeriodicPort {
  final focusGate = Completer<MarketRow>();
  int unread = 0;

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'history' || op == 'conversations') {
      return super.chat(op, input);
    }
    calls.add((op, input));
    if (op == 'focus' && input['ref'] != null) return focusGate.future;
    if (op == 'read') return {'confirmed': true};
    if (op == 'unread') return {'count': unread};
    return {};
  }
}

/// Only in-memory envelopes; no Host process, account store or network.
class BridgeReadFixture {
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  )..acceptHostCapabilities(['marketplace.chat']);
  final mode = Online();
  late final port = BridgeMarketplacePort(session, mode);
  late final StreamSubscription<BridgeEnvelope> subscription;
  final calls = <MarketRow>[];
  final unread = <String, int>{'p1': 3, 'p2': 0};
  bool gateAfterFocus = true, gateNextAccount = false;
  BridgeEnvelope? heldAccount;

  BridgeReadFixture() {
    subscription = pair.host.incoming.listen((request) {
      if (request.name == 'account.getCurrent' && gateNextAccount) {
        gateNextAccount = false;
        heldAccount = request;
        return;
      }
      respond(request);
    });
  }

  void respond(BridgeEnvelope request) {
    final account = request.name == 'account.getCurrent';
    final op = request.payload['operation'];
    final ref = request.payload['ref'];
    if (!account) calls.add(request.payload);
    if (op == 'focus' && ref == 'p1' && gateAfterFocus) {
      gateAfterFocus = false;
      gateNextAccount = true;
    }
    if (op == 'read') unread[ref as String] = 0;
    unawaited(
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 1,
          accountContext: const BridgeAccountContext(
            environment: 'test',
            authority: 'fixture',
            subject: 'fixture',
          ),
          status: 'ok',
          payload: account
              ? {'schemaVersion': 1, 'state': 'signedIn'}
              : {
                  'schemaVersion': 1,
                  'data': switch (op) {
                    'conversations' => {
                      'rows': [
                        for (final e in unread.entries)
                          {'ref': e.key, 'unread': e.value},
                      ],
                    },
                    'history' => {'rows': <MarketRow>[]},
                    'read' => {'confirmed': true},
                    'unread' => {
                      'count': unread.values.fold(0, (a, b) => a + b),
                    },
                    _ => <String, Object?>{},
                  },
                },
        ),
      ),
    );
  }

  void releaseAccount() {
    final request = heldAccount!;
    heldAccount = null;
    respond(request);
  }

  int get reads => calls.where((c) => c['operation'] == 'read').length;

  Future<void> close() async {
    port.dispose();
    mode.dispose();
    // Under testWidgets' fake clock these futures do not complete: don't wait.
    unawaited(subscription.cancel());
    unawaited(session.close());
    unawaited(pair.host.close());
  }
}

void main() {
  for (final unread in [3, 0]) {
    testWidgets('provisional push survives older list unread $unread', (
      tester,
    ) async {
      final port = _ProvisionalPort()..listGate = Completer();
      final chat = MarketplaceChatController(port)..setVisible(true);
      try {
        final listing = chat.loadConversations();
        final opening = chat.open('p1');
        await tester.pumpAndSettle();
        expect(port.count('history'), 1);
        expect(port.count('focus'), 1);
        port.pushes.add({
          'kind': 'message',
          'ref': 'p1',
          'message': {'id': 1, 'content': 'fixture', 'mine': false},
        });
        expect(chat.openConversation?['_provisional'], isTrue);
        port.focusGate.complete({});
        await opening;
        expect(port.count('read'), 0);
        final gate = port.listGate!;
        port.listGate = null;
        gate.complete({
          'rows': [
            {'ref': 'p1', 'unread': unread},
          ],
        });
        await listing;
        await tester.pumpAndSettle();
        expect(port.count('read'), 0);
        chat.activity.userActivity();
        await tester.pumpAndSettle();
        expect(port.count('read'), 1);
        expect(chat.openConversation?['unread'], 0);
        // The delayed push reconciliation must not duplicate the read.
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(port.count('read'), 1);
      } finally {
        chat.setVisible(false);
        chat.dispose();
        unawaited(port.pushes.close());
        await tester.pumpAndSettle();
      }
    });
  }

  for (final switchThread in [true, false]) {
    testWidgets(
      'account lookup read aborts on ${switchThread ? 'switch' : 'hide'} and retries once',
      (tester) async {
        final fixture = BridgeReadFixture();
        final chat = MarketplaceChatController(fixture.port)..setVisible(true);
        try {
          await chat.loadConversations();
          final opening = chat.open('p1');
          await tester.pumpAndSettle();
          chat.activity.userActivity();
          await tester.pumpAndSettle();
          expect(fixture.heldAccount, isNotNull);
          expect(fixture.reads, 0);
          Future<void>? switching;
          if (switchThread) {
            // Queued behind the held account lookup: release it first.
            switching = chat.open('p2');
          } else {
            chat.setVisible(false);
          }
          fixture.releaseAccount();
          await opening;
          await switching;
          await tester.pumpAndSettle();
          expect(fixture.reads, 0);
          expect(fixture.unread['p1'], 3);
          if (switchThread) {
            await chat.open('p1');
          } else {
            chat.setVisible(true);
          }
          await tester.pumpAndSettle();
          expect(fixture.reads, 0);
          chat.activity.userActivity();
          await tester.pumpAndSettle();
          expect(fixture.reads, 1);
          expect(chat.openConversation?['unread'], 0);
          await tester.pump(MarketplaceChatController.reconciliationInterval);
          await tester.pumpAndSettle();
          expect(fixture.reads, 1);
        } finally {
          chat.setVisible(false);
          chat.dispose();
          await fixture.close();
          await tester.pumpAndSettle();
        }
      },
    );
  }
}
