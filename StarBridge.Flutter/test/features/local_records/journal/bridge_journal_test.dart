import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/journal/bridge_journal.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_controller.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'journal_fixtures.dart';

void main() {
  const owner = BridgeAccountContext(
    environment: 'fixture',
    authority: 'fixture',
    subject: 'fixture-owner',
  );
  late InMemoryBridgePair pair;
  late BridgeClientSession session;
  late BridgeJournal port;
  late List<BridgeEnvelope> requests;
  late BridgeAccountContext replyOwner;
  late LocalRecordsData month;
  late LocalRecordsData history;
  Completer<BridgeEnvelope>? hold;

  setUp(() {
    pair = InMemoryBridgeConnection.createPair();
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 3,
    );
    session.acceptHostCapabilities([
      'localRecords.journal.month',
      'localRecords.journal.history',
    ]);
    port = BridgeJournal(session);
    requests = [];
    replyOwner = owner;
    month = monthWire();
    history = historyWire();
    hold = null;
    final subscription = pair.host.incoming.listen((request) async {
      // Cancellation travels as a request too; this fake only answers reads.
      if (request.messageType != 'request' || request.name == 'bridge.cancel') {
        return;
      }
      requests.add(request);
      if (hold != null) {
        // A reload asks twice (month and history); both stay held.
        if (!hold!.isCompleted) hold!.complete(request);
        return;
      }
      final payload = switch (request.name) {
        'account.getCurrent' => {'schemaVersion': 1, 'state': 'signedIn'},
        'localRecords.journal.month' => month,
        'localRecords.journal.history' => history,
        _ => throw StateError('Unexpected request'),
      };
      await pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          status: 'ok',
          accountContext: request.name == 'account.getCurrent'
              ? owner
              : replyOwner,
          payload: payload,
        ),
      );
    });
    addTearDown(() async {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    });
  });

  test('sends only the month or an empty body on the local owner', () async {
    expect(port.supported, isTrue);
    expect((await port.month()).state, LocalRecordsState.ok);
    final selected = await port.month(month: DateTime(2028, 2, 20));
    expect(selected.state, LocalRecordsState.ok);
    expect((await port.history()).state, LocalRecordsState.ok);
    expect(requests.map((r) => r.name), [
      'account.getCurrent',
      'localRecords.journal.month',
      'account.getCurrent',
      'localRecords.journal.month',
      'account.getCurrent',
      'localRecords.journal.history',
    ]);
    expect(requests.map((r) => r.payload), [
      {'schemaVersion': 1},
      {},
      {'schemaVersion': 1},
      {'month': '2028-02'},
      {'schemaVersion': 1},
      {},
    ]);
    final business = requests.where((r) => r.name != 'account.getCurrent');
    for (final request in business) {
      expect(request.accountContext?.toJson(), owner.toJson());
      expect(request.sessionGeneration, 3);
    }
  });

  test('checks capabilities before resolving the owner', () async {
    session.acceptHostCapabilities(['localRecords.settings']);
    expect(port.supported, isFalse);
    expect((await port.month()).state, LocalRecordsState.unavailable);
    expect((await port.history()).state, LocalRecordsState.unavailable);
    expect(requests, isEmpty);
  });

  test('rejects bad payloads, wrong month and mismatched owner', () async {
    final mismatch = await port.month(month: DateTime(2027, 12));
    expect(mismatch.state, LocalRecordsState.unavailable);
    month = {'state': 'ok'};
    history = {'state': 'empty', 'months': false};
    expect((await port.month()).state, LocalRecordsState.unavailable);
    expect((await port.history()).state, LocalRecordsState.unavailable);
    month = {'state': 'confirmationRequired'};
    history = {'state': 'off'};
    expect((await port.month()).state, LocalRecordsState.confirmationRequired);
    expect((await port.history()).state, LocalRecordsState.off);
    replyOwner = const BridgeAccountContext(
      environment: 'fixture',
      authority: 'fixture',
      subject: 'fixture-other',
    );
    expect((await port.month()).state, LocalRecordsState.unavailable);
    expect((await port.history()).state, LocalRecordsState.unavailable);
  });

  test('generation change retires the pending account lookup', () async {
    final lookup = hold = Completer<BridgeEnvelope>();
    final pending = port.history();
    await lookup.future;
    session.advanceGeneration(4);
    expect((await pending).state, LocalRecordsState.unavailable);
    expect(requests.single.name, 'account.getCurrent');
  });

  test('direct generation changes retire completed data too', () async {
    final controller = JournalController(port, now: () => DateTime(2028, 2));
    addTearDown(controller.dispose);
    await controller.setVisible(true);
    await controller.loadHistory();
    expect(controller.month!.state, LocalRecordsState.ok);
    expect(controller.history!.state, LocalRecordsState.ok);
    final lookup = hold = Completer<BridgeEnvelope>();
    session.advanceGeneration(4);
    expect((await lookup.future).sessionGeneration, 4);
    expect(controller.month, isNull);
    expect(controller.history, isNull);
    await controller.setVisible(false);
  });

  test('hiding during owner lookup cancels before the month request', () async {
    final lookup = hold = Completer<BridgeEnvelope>();
    final controller = JournalController(port);
    addTearDown(controller.dispose);
    final pending = controller.setVisible(true);
    await lookup.future;
    await controller.setVisible(false);
    await pending;
    expect(requests.single.name, 'account.getCurrent');
    expect(controller.month, isNull);
    expect(controller.loadingMonth, isFalse);
  });
}
