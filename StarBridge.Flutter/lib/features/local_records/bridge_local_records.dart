import '../../platform/bridge/bridge_client_session.dart';
import 'local_records_port.dart';

final class BridgeLocalRecords implements LocalRecordsPort {
  BridgeLocalRecords(this._session);

  static const capability = 'localRecords.settings';

  final BridgeClientSession _session;

  @override
  bool get supported => _session.hostCapabilities.contains(capability);

  @override
  int get generation => _session.activeGeneration;

  @override
  Stream<void> get ownerChanges => _session.events
      .where(
        (event) =>
            event.name == 'account.changed' ||
            event.name == 'bootstrap.invalidated',
      )
      .map((_) {});

  Future<LocalRecordsData> _request(
    String method,
    LocalRecordsData payload, {
    int? expectedGeneration,
  }) async {
    final current = expectedGeneration ?? generation;
    if (!supported || current != generation) _unavailable();
    final account = await _session.request(
      'account.getCurrent',
      payload: const {'schemaVersion': 1},
    );
    final owner = account.accountContext;
    if (owner == null ||
        account.status != 'ok' ||
        account.error != null ||
        account.sessionGeneration != current ||
        generation != current ||
        !supported) {
      _unavailable();
    }
    final reply = await _session.request(
      'localRecords.$method',
      accountContext: owner,
      payload: payload,
    );
    if (generation != current ||
        reply.sessionGeneration != current ||
        reply.accountContext?.environment != owner.environment ||
        reply.accountContext?.authority != owner.authority ||
        reply.accountContext?.subject != owner.subject ||
        reply.status != 'ok' ||
        reply.error != null) {
      _unavailable();
    }
    return reply.payload;
  }

  @override
  Future<LocalRecordsSettings> settings() async =>
      _settings(await _request('settings', const {}));

  @override
  Future<LocalRecordsSettings> setEnabled(bool enabled) async =>
      _settings(await _request('setEnabled', {'enabled': enabled}));

  @override
  Future<void> noticeShown(int generation) async {
    final receipt = _settings(
      await _request('noticeShown', const {}, expectedGeneration: generation),
    );
    if (receipt.noticePending) _unavailable();
  }

  @override
  Future<LocalRecordsSummary> summary({DateTimeRangeSelection? range}) async {
    final reply = await _request('summary', {
      if (range != null) 'from': _date(range.start),
      if (range != null) 'to': _date(range.end),
    });
    final state = LocalRecordsState.values
        .where((value) => value.name == reply['state'])
        .firstOrNull;
    if (state == null) _unavailable();
    return LocalRecordsSummary(
      state,
      state == LocalRecordsState.off ||
              state == LocalRecordsState.unavailable ||
              state == LocalRecordsState.confirmationRequired
          ? const {}
          : reply,
    );
  }

  @override
  Future<LocalRecordsImport> import(LocalRecordsImportAction action) async {
    final reply = await _request('import', {'action': action.name});
    final running = reply['running'];
    if (running is! bool) _unavailable();
    return LocalRecordsImport(
      running: running,
      filesDone: reply['filesDone'] as int?,
      filesTotal: reply['filesTotal'] as int?,
      lastFinished: reply['lastFinished'] as String?,
      refused: reply['refused'] as String?,
    );
  }

  static LocalRecordsSettings _settings(LocalRecordsData data) {
    final enabled = data['enabled'];
    final consent = data['gameplayConsent'];
    final notice = data['noticePending'];
    if (enabled is! bool || consent is! bool || notice is! bool) _unavailable();
    return LocalRecordsSettings(
      enabled: enabled,
      gameplayConsent: consent,
      noticePending: notice,
      confirmationRequired: data['state'] == 'confirmationRequired',
    );
  }

  static String _date(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  static Never _unavailable() => throw StateError('Local records unavailable.');
}
