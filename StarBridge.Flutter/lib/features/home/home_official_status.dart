import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../onboarding/connection_mode_port.dart';
import '../settings/help_support_port.dart';
import 'home_feed_read.dart';

enum OfficialStatusState { loading, ok, stale, unavailable, offline }

enum OfficialService { platform, persistentUniverse, arenaCommander }

enum ServiceHealth {
  operational,
  degraded,
  disrupted,
  down,
  incident,
  maintenance,
  unknown,
}

class OfficialStatus {
  const OfficialStatus(this.state, {this.services = const {}, this.time});

  final OfficialStatusState state;
  final Map<OfficialService, ServiceHealth> services;
  final DateTime? time;

  factory OfficialStatus.fromWire(Map<String, dynamic> payload) {
    final state = payload['state'];
    if (state == 'offline') {
      return const OfficialStatus(OfficialStatusState.offline);
    }
    final rows = payload['services'];
    DateTime? parse(Object? raw) =>
        raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
    final time = parse(payload['updatedAt']) ?? parse(payload['fetchedAt']);
    if ((state != 'ok' && state != 'stale') || rows is! List || time == null) {
      return const OfficialStatus(OfficialStatusState.unavailable);
    }
    final services = <OfficialService, ServiceHealth>{};
    for (final row in rows) {
      if (row is! Map) continue;
      final service = OfficialService.values
          .where((s) => s.name == row['key'])
          .firstOrNull;
      if (service == null) continue;
      services[service] =
          ServiceHealth.values
              .where((s) => s.name == row['status'])
              .firstOrNull ??
          ServiceHealth.unknown;
    }
    return OfficialStatus(
      state == 'ok' ? OfficialStatusState.ok : OfficialStatusState.stale,
      services: services,
      time: time,
    );
  }
}

abstract interface class OfficialStatusPort {
  Listenable get changes;
  bool get online;
  Future<OfficialStatus> read();
  Future<bool> openPage();
}

class BridgeOfficialStatus implements OfficialStatusPort {
  BridgeOfficialStatus(this._session, this._mode);

  final BridgeClientSession _session;
  final ConnectionModeControl? _mode;
  @override
  late final Listenable changes = Listenable.merge([
    _session.closedChanged,
    _mode,
  ]);
  @override
  bool get online => !_session.isClosed && _mode?.snapshot.isOffline != true;

  @override
  Future<OfficialStatus> read() async {
    if (!online || !_session.hostCapabilities.contains('home.officialStatus')) {
      return const OfficialStatus(OfficialStatusState.offline);
    }
    final payload = await readHomeFeed(
      () => _session.request('home.officialStatus'),
    );
    return payload == null
        ? const OfficialStatus(OfficialStatusState.unavailable)
        : OfficialStatus.fromWire(payload);
  }

  @override
  Future<bool> openPage() async {
    if (!online) return false;
    try {
      final result = await BridgeHelpSupport(_session)
          .read('helpSupport.openRsiStatus');
      return result['schemaVersion'] == 1 && result['opened'] == true;
    } on Object {
      return false;
    }
  }
}

/// Owned by the visible home session, independently of shelf scroll position.
class HomeStatusController extends ValueNotifier<OfficialStatus> {
  HomeStatusController(this.port)
    : super(const OfficialStatus(OfficialStatusState.loading)) {
    port.changes.addListener(_sync);
  }

  final OfficialStatusPort port;
  Timer? _next;
  bool _active = false, _running = false, _disposed = false;

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    _sync();
  }

  void _sync() {
    if (!_active || !port.online) {
      _next?.cancel();
      _next = null;
      if (!port.online) {
        value = const OfficialStatus(OfficialStatusState.offline);
      }
    } else if (_next == null && !_running) {
      unawaited(refresh());
    }
  }

  /// [quiet]: a timed read keeps what is shown until its answer arrives.
  Future<void> refresh({bool quiet = false}) async {
    if (_disposed || !_active || !port.online || _running) return;
    _next?.cancel();
    _next = null;
    _running = true;
    if (!quiet && value.time == null) {
      value = const OfficialStatus(OfficialStatusState.loading);
    }
    OfficialStatus result;
    try {
      result = await port.read();
    } on Object {
      result = const OfficialStatus(OfficialStatusState.unavailable);
    }
    _running = false;
    if (_disposed || !port.online) return;
    value = result;
    if (_active) {
      _next = Timer(
        homeFeedInterval(
          const Duration(minutes: 2),
          offline: result.state == OfficialStatusState.offline,
        ),
        () => refresh(quiet: true),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _next?.cancel();
    port.changes.removeListener(_sync);
    super.dispose();
  }
}
