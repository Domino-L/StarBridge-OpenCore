import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/bridge_local_records.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'local_records_test_support.dart';

void main() {
  test('dispatches the contract payloads on the current local owner', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 3,
    );
    session.acceptHostCapabilities([BridgeLocalRecords.capability]);
    const owner = BridgeAccountContext(
      environment: 'fixture',
      authority: 'fixture',
      subject: 'fixture-owner',
    );
    var enabled = true;
    var noticePending = true;
    final requests = <BridgeEnvelope>[];
    final subscription = pair.host.incoming.listen((request) async {
      requests.add(request);
      if (request.name == 'localRecords.setEnabled') {
        enabled = request.payload['enabled'] as bool;
      }
      if (request.name == 'localRecords.noticeShown') noticePending = false;
      final payload = switch (request.name) {
        'account.getCurrent' => {'schemaVersion': 1, 'state': 'signedIn'},
        'localRecords.summary' => summaryWire(),
        'localRecords.import' => {
          'running': true,
          'filesDone': 12,
          'filesTotal': 40,
        },
        _ => {
          'enabled': enabled,
          'choice': enabled ? 'defaultOn' : 'off',
          'noticePending': noticePending,
          'gameplayConsent': true,
          'recordingSince': '2026-12-02',
        },
      };
      await pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          status: 'ok',
          accountContext: owner,
          payload: payload,
        ),
      );
    });
    addTearDown(() async {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    });

    final records = BridgeLocalRecords(session);
    expect((await records.settings()).noticePending, isTrue);
    expect((await records.setEnabled(false)).enabled, isFalse);
    await records.noticeShown(3);
    expect((await records.settings()).noticePending, isFalse);
    final summary = await records.summary(
      range: DateTimeRangeSelection(
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 15),
      ),
    );
    expect(summary.state, LocalRecordsState.ok);
    expect(
      (await records.import(LocalRecordsImportAction.status)).filesTotal,
      40,
    );
    await expectLater(records.noticeShown(2), throwsStateError);

    final business = requests
        .where((request) => request.name != 'account.getCurrent')
        .toList();
    expect(business.map((request) => request.name), [
      'localRecords.settings',
      'localRecords.setEnabled',
      'localRecords.noticeShown',
      'localRecords.settings',
      'localRecords.summary',
      'localRecords.import',
    ]);
    expect(business.map((request) => request.payload), [
      {},
      {'enabled': false},
      {},
      {},
      {'from': '2026-12-01', 'to': '2026-12-15'},
      {'action': 'status'},
    ]);
    for (final request in business) {
      expect(request.sessionGeneration, 3);
      expect(request.accountContext?.toJson(), owner.toJson());
    }
  });
}
