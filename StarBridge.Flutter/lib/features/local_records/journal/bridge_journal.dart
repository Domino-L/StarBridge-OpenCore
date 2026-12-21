import '../../../platform/bridge/bridge_client_session.dart';
import '../../../platform/bridge/bridge_envelope.dart';
import '../bridge_local_records.dart';
import '../local_records_port.dart';
import 'journal_models.dart';
import 'journal_port.dart';

final class BridgeJournal implements JournalPort {
  BridgeJournal(this._session) : _records = BridgeLocalRecords(_session);

  static const monthCapability = 'localRecords.journal.month';
  static const historyCapability = 'localRecords.journal.history';

  final BridgeClientSession _session;
  final BridgeLocalRecords _records;

  @override
  int get generation => _records.generation;

  @override
  Stream<void> get ownerChanges => Stream.multi((events) {
    if (_session.isClosed) {
      events.close();
      return;
    }
    // account.changed already reaches the records stream. Also handle a
    // generation advanced directly by the client, without a Host event.
    final remove = _session.observeGenerationChanges((_, fromAccountEvent) {
      if (!fromAccountEvent) events.add(null);
    });
    final subscription = _records.ownerChanges.listen(
      events.addSync,
      onDone: events.closeSync,
    );
    events.onCancel = () {
      remove();
      return subscription.cancel();
    };
  });

  @override
  bool get supported =>
      !_session.isClosed &&
      _session.hostCapabilities.contains(monthCapability) &&
      _session.hostCapabilities.contains(historyCapability);

  @override
  Future<JournalResult<JournalMonth>> month({
    DateTime? month,
    JournalRead? read,
  }) {
    if (month != null && (month.year < 1 || month.year > 9999)) {
      return Future.value(const JournalResult.unavailable());
    }
    final key = month == null ? null : journalMonthKey(month);
    final body = {'month': ?key};
    return _request(monthCapability, body, read, (wire) {
      final result = JournalMonth.parse(wire);
      if (result.data != null && key != null && wire['month'] != key) {
        return const JournalResult<JournalMonth>.unavailable();
      }
      return result;
    });
  }

  @override
  Future<JournalResult<JournalHistory>> history({JournalRead? read}) =>
      _request(historyCapability, const {}, read, JournalHistory.parse);

  Future<JournalResult<T>> _request<T>(
    String name,
    LocalRecordsData payload,
    JournalRead? read,
    JournalResult<T> Function(LocalRecordsData) parse,
  ) async {
    final current = generation;
    bool active() =>
        read?.cancelled != true &&
        !_session.isClosed &&
        generation == current &&
        _session.hostCapabilities.contains(name);

    Future<BridgeEnvelope> track(BridgeRequestOperation operation) =>
        read?.track(operation.future, operation.cancel) ?? operation.future;

    bool valid(BridgeEnvelope reply) =>
        active() &&
        reply.sessionGeneration == current &&
        reply.status == 'ok' &&
        reply.error == null;

    if (!active()) return JournalResult<T>.unavailable();
    try {
      final account = await track(
        _session.beginRequest(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
        ),
      );
      final owner = account.accountContext;
      if (owner == null || !valid(account)) {
        return JournalResult<T>.unavailable();
      }
      final reply = await track(
        _session.beginRequest(name, accountContext: owner, payload: payload),
      );
      if (!valid(reply) ||
          reply.accountContext?.environment != owner.environment ||
          reply.accountContext?.authority != owner.authority ||
          reply.accountContext?.subject != owner.subject) {
        return JournalResult<T>.unavailable();
      }
      return parse(reply.payload);
    } on BridgeClientException {
      return JournalResult<T>.unavailable();
    }
  }
}
