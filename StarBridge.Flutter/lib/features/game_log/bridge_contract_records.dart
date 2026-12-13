import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'contract_records.dart';

class BridgeContractRecords implements ContractRecordsPort {
  BridgeContractRecords(this.session);
  final BridgeClientSession session;
  static const capability = 'gameLog.contractRecords.read';

  @override
  Future<ContractRecordsView> read() async {
    if (!session.hostCapabilities.contains(capability)) {
      return const ContractRecordsView('unavailable');
    }
    final generation = session.activeGeneration;
    final account = await session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    if (generation != session.activeGeneration ||
        account.sessionGeneration != generation ||
        account.payload['schemaVersion'] != 1) {
      return const ContractRecordsView('accountChanged');
    }
    if (account.payload['state'] == 'signedOut') {
      return const ContractRecordsView('signedOut');
    }
    final owner = account.accountContext;
    if (owner == null ||
        !const {
          'signedIn',
          'legacySignedIn',
        }.contains(account.payload['state'])) {
      return const ContractRecordsView('unavailable');
    }
    final response = await session.request(
      capability,
      accountContext: owner,
      payload: const {'schemaVersion': 1},
    );
    if (generation != session.activeGeneration ||
        response.sessionGeneration != generation ||
        !_sameOwner(owner, response.accountContext)) {
      return const ContractRecordsView('accountChanged');
    }
    final body = response.payload, rows = body['items'], state = body['state'];
    if (body['schemaVersion'] != 1 ||
        !const {
          'ready',
          'signedOut',
          'incompleteAccount',
          'accountChanged',
          'unavailable',
        }.contains(state) ||
        rows is! List ||
        rows.length > 200 ||
        state != 'ready' && rows.isNotEmpty) {
      throw const FormatException('Invalid contract records');
    }
    return ContractRecordsView(
      state as String,
      List.unmodifiable([
        for (final row in rows)
          ContractLogRecord.parse(Map<String, Object?>.from(row as Map)),
      ]),
    );
  }

  bool _sameOwner(BridgeAccountContext a, BridgeAccountContext? b) =>
      a.environment == b?.environment &&
      a.authority == b?.authority &&
      a.subject == b?.subject;
}
