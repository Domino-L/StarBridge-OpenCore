import 'dart:async';

import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_official_fleet_members_adapter.dart';
import 'official_fleet_connected_members.dart';
import 'official_fleet_overview_models.dart';
import 'official_fleet_overview_port.dart';

/// Reads the existing Host connected projection; never infers a roster total.
final class BridgeOfficialFleetOverviewAdapter implements OfficialFleetOverviewPort {
  BridgeOfficialFleetOverviewAdapter(this._session);
  final BridgeClientSession _session;
  bool _closed = false;
  @override
  Stream<void> get invalidations => _session.events.where((event) =>
      event.name == 'account.changed' || event.name == 'bootstrap.invalidated')
      .map((_) {});

  static const _unavailable = OfficialFleetOverviewSnapshot.unavailable(
    failureKey: 'officialFleet.overview.error.unavailable',
  );

  @override
  Future<OfficialFleetOverviewSnapshot> read(String sourceRef) async {
    final generation = _session.activeGeneration;
    final mode = _session.connectionModeRevision;
    bool current() => !_closed && !_session.connectionModeChanging && generation == _session.activeGeneration &&
        mode == _session.connectionModeRevision &&
        _session.hostCapabilities.contains('officialFleet.connectedMembers');
    if (!current()) return _unavailable;
    try {
      final account = await _session.request('account.getCurrent',
          payload: const {'schemaVersion': 1});
      if (!current() || account.payload['schemaVersion'] != 1 ||
          account.payload['state'] != 'signedIn' || account.accountContext == null) {
        return _unavailable;
      }
      final payload = await readConnectedFleetPages(sourceRef, (body) async {
        if (!current()) throw StateError('Retired overview read');
        final reply = await _session.request('officialFleet.getConnectedMembers',
            accountContext: account.accountContext, payload: body,
            timeout: const Duration(seconds: 12));
        if (!current()) throw StateError('Retired overview read');
        return reply.payload;
      });
      if (!current() || payload == null) return _unavailable;
      final connected = OfficialFleetConnectedMembers.parse(
          payload, sourceRef, parseOfficialFleetMembers);
      if (connected == null) return _unavailable;
      return OfficialFleetOverviewSnapshot.available(
        announcement: null,
        metrics: OfficialFleetOverviewMetrics(
          officialMemberCount: 0, sharedRequestableShipCount: 0,
          visibleOnlineCount: connected.onlineCount,
          visibleInGameCount: connected.inGameCount,
          connectedOnly: true,
        ),
        tasks: const [], observedAtUtc: DateTime.now().toUtc(),
      );
    } on Object {
      return _unavailable;
    }
  }

  @override
  Future<void> close() async { _closed = true; }
}
