import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'window_drafts_test.dart' as dm;
import '../../features/marketplace/marketplace_trade_chat_view_test.dart'
    as trade;

class SlowDm extends dm.ChatPort {
  final reply = Completer<DirectSendResult>();
  @override
  Future<DirectSendResult> send(String ref, String text, String id) =>
      reply.future;
}

class SlowTrade extends trade.ChatPort {
  var reply = Completer<MarketRow>();
  final ids = <String>[];
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) {
    if (op != 'send') return super.chat(op, input);
    ids.add(input['clientMessageId'] as String);
    return reply.future;
  }
}

class ReopeningDm extends dm.ChatPort {
  final generation = WindowGeneration();
  final first = Completer<DirectSendResult>();
  final ids = <String>[];
  @override
  Future<DirectSendResult> send(String ref, String text, String id) {
    ids.add(id);
    return generation.guarded(
      () => ids.length == 1 ? first.future : super.send(ref, text, id),
    );
  }
}

class ReopeningTrade extends SlowTrade {
  final generation = WindowGeneration();
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) =>
      op == 'send'
      ? generation.guarded(() => super.chat(op, input))
      : super.chat(op, input);
}

class HistoryDm extends ReopeningDm {
  bool confirmed = false;
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(
    ref,
    confirmed
        ? [
            DirectMessage(
              1,
              ids.first,
              false,
              'A',
              DateTime.utc(2026),
              null,
              clientMessageId: ids.first,
            ),
          ]
        : [],
    0,
    confirmed ? 1 : 0,
    false,
    'friend',
    canSend: true,
  );
}

class HistoryTrade extends ReopeningTrade {
  bool confirmed = false;
  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) =>
      op == 'history' && confirmed
      ? Future.value({
          'rows': [
            {
              'id': 10,
              'mine': true,
              'content': 'A',
              'clientMessageId': ids.first,
            },
          ],
        })
      : super.chat(op, input);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'DM current opening history confirms original id without a new request',
    () async {
      final port = HistoryDm();
      final drafts = dm.DraftClient(WindowDraftStore(null), 'A');
      final model = await dm.openDm(drafts, port: port);
      model.editDraft('A');
      await model.send();
      await pumpEventQueue();
      model.back();
      port.generation.update(opening: 2);
      port.confirmed = true;
      await model.open(model.rows.first);
      port.first.complete(const DirectSendResult('unknown'));
      await pumpEventQueue();
      expect(model.outgoing, isEmpty);
      expect(await drafts.read('dm:one'), isEmpty);
      expect(port.ids.length, 1);
      await drafts.flush();
      model.dispose();
    },
  );
  test(
    'DM close and reopen mid-send retries original id in current opening',
    () async {
      final port = ReopeningDm();
      final model = DirectMessagesModule(port, sendRetryDelays: const []);
      await model.refresh();
      await model.open(model.rows.first);
      model.editDraft('A');
      await model.send();
      await pumpEventQueue();
      final id = model.outgoing.single.id;
      model.editDraft('B');
      await model.send();
      final nextId = model.outgoing.last.id;
      model.back();
      port.generation.update(opening: 2);
      await model.open(model.rows.first);
      port.first.complete(const DirectSendResult('unknown'));
      await pumpEventQueue();
      expect(model.outgoing.first.state, DirectOutgoingState.failed);
      expect(model.outgoing.last.state, DirectOutgoingState.confirmed);
      model.retrySend(id);
      await pumpEventQueue();
      expect(port.ids, [id, nextId, id]);
      expect(model.outgoing.every((m) => m.state == DirectOutgoingState.confirmed), isTrue);
      model.dispose();
    },
  );
  test(
    'trade close and reopen mid-send retries original id in current opening',
    () async {
      final port = ReopeningTrade();
      final model = MarketplaceChatController(port);
      await model.open('p1');
      final send = model.send('A');
      final id = model.outgoing.single.clientMessageId;
      model.setVisible(false);
      port.generation.update(opening: 2);
      model.setVisible(true);
      port.reply.complete({'status': 'sent'});
      await send;
      expect(model.outgoing.single.status, 'uncertain');
      port.reply = Completer();
      final retry = model.resend(model.outgoing.single);
      port.reply.complete({'status': 'sent'});
      await retry;
      expect(port.ids, [id, id]);
      expect(model.outgoing, isEmpty);
      model.dispose();
      await port.pushes.close();
    },
  );
  test('DM discarded send becomes retryable with original id', () async {
    final port = SlowDm();
    final model = DirectMessagesModule(port, sendRetryDelays: const []);
    await model.refresh();
    await model.open(model.rows.first);
    model.editDraft('A');
    await model.send();
    final id = model.outgoing.single.id;
    port.reply.completeError(WindowStaleResult());
    await pumpEventQueue();
    expect(model.outgoing.single.state, DirectOutgoingState.failed);
    expect(model.outgoing.single.id, id);
    model.dispose();
  });
  test('trade duplicate submit creates one request and one id', () async {
    final port = SlowTrade();
    final model = MarketplaceChatController(port);
    await model.open('p1');
    final first = model.send('A');
    final second = model.send('A');
    expect(port.ids.length, 1);
    port.reply.complete({'status': 'rejected'});
    await Future.wait([first, second]);
    model.dispose();
    await port.pushes.close();
  });
  test('trade discarded send becomes retryable', () async {
    final port = SlowTrade();
    final model = MarketplaceChatController(port);
    await model.open('p1');
    final send = model.send('A');
    port.reply.completeError(WindowStaleResult());
    await send;
    expect(model.outgoing.single.status, 'uncertain');
    model.dispose();
    await port.pushes.close();
  });
}
