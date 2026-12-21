import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/game_log/contract_history_details.dart';
import 'package:starbridge_flutter/features/game_log/contract_records.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../settings/event_log_0742_fixtures.dart';

class _Port implements ContractRecordsPort {
  _Port(this.values);
  final List<FutureOr<ContractRecordsView>> values;
  int reads = 0;
  @override
  Future<ContractRecordsView> read() async => values[reads++];
}

Widget _reader(ContractRecordsPort port, {BridgeClientSession? session}) =>
    eventLogApp(
      ContractHistoryDetails(
        port: port,
        session: session,
        builder: (rows) => Text(rows.map((r) => r.contractTitle).join(', ')),
      ),
    );

void main() {
  testWidgets('replaced reader ignores an old result', (tester) async {
    final old = Completer<ContractRecordsView>();
    await tester.pumpWidget(_reader(_Port([old.future])));
    await tester.pumpWidget(
      _reader(_Port([const ContractRecordsView('ready')])),
    );
    await tester.pumpAndSettle();
    old.complete(ContractRecordsView('ready', [contractSample]));
    await tester.pumpAndSettle();
    expect(find.text(contractSample.contractTitle!), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('account generation retires displayed detail immediately', (
    tester,
  ) async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    addTearDown(session.close);
    addTearDown(pair.host.close);
    final held = Completer<ContractRecordsView>();
    final port = _Port([
      ContractRecordsView('ready', [contractSample]),
      held.future,
    ]);
    await tester.pumpWidget(_reader(port, session: session));
    await tester.pumpAndSettle();
    expect(find.text(contractSample.contractTitle!), findsOneWidget);
    session.advanceGeneration(2);
    await tester.pump();
    expect(find.text(contractSample.contractTitle!), findsNothing);
    held.complete(const ContractRecordsView('ready'));
    await tester.pumpAndSettle();
    expect(port.reads, 2);
    await tester.pumpWidget(const SizedBox());
    session.advanceGeneration(3);
    await tester.pump();
    expect(port.reads, 2);
    expect(tester.takeException(), isNull);
  });
}
