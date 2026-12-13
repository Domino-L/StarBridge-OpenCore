import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

/// Which SCM route the Host uses (user-approved preview, 2026-10-29). The Host
/// owns the endpoints.
enum ScmRouteMode { auto, domestic, overseas }

enum ScmRouteActive { domestic, overseas }

/// Why this run fell back to (or was pinned to) the overseas route.
enum ScmRouteReason {
  domesticUnavailable,
  domesticLoginFailed,
  userOverseas,
  forcedDomesticUnavailable,
}

final class ScmRouteStatus {
  const ScmRouteStatus({
    required this.mode,
    required this.active,
    required this.reason,
    required this.restartRequired,
  });

  final ScmRouteMode mode;
  final ScmRouteActive active;
  final ScmRouteReason? reason;

  /// The saved mode or the newly detected route takes effect after restart.
  final bool restartRequired;
}

abstract interface class ScmRoutePort {
  Future<ScmRouteStatus> read();
  Future<ScmRouteStatus> save(ScmRouteMode mode);
}

abstract interface class ScmRouteInvalidationPort {
  Stream<void> get invalidations;
}

final class ScmRouteRedetection {
  const ScmRouteRedetection(
    this.status,
    this.isDomestic, {
    this.domesticPreflightFailed = false,
  });

  final ScmRouteStatus status;
  final bool? isDomestic;
  final bool domesticPreflightFailed;
}

abstract interface class ScmRouteRedetectionPort {
  bool get supportsRedetection;
  Future<ScmRouteRedetection> redetect();
}

abstract interface class ScmRouteRedetectionProvider {
  ScmRouteRedetectionPort? get routeRedetection;
}

final class BridgeScmRoute
    implements ScmRoutePort, ScmRouteRedetectionPort, ScmRouteInvalidationPort {
  BridgeScmRoute(this._session);
  final BridgeClientSession _session;

  @override
  Stream<void> get invalidations => _session.events
      .where(
        (event) =>
            event.name == 'account.changed' ||
            event.name == 'bootstrap.invalidated',
      )
      .map((_) {});

  static const readRequest = 'account.scmRouteRead';
  static const saveRequest = 'account.scmRouteSave';
  static const redetectRequest = 'account.scmRouteRedetect';

  static bool supported(BridgeClientSession session) =>
      session.hostCapabilities.contains(readRequest) &&
      session.hostCapabilities.contains(saveRequest);

  @override
  bool get supportsRedetection =>
      _session.hostCapabilities.contains(redetectRequest);

  @override
  Future<ScmRouteRedetection> redetect() async {
    final payload = (await _session.request(
      redetectRequest,
      payload: const {'schemaVersion': 1},
      timeout: const Duration(seconds: 25),
    )).payload;
    final status = payload['status'];
    final isDomestic = payload['isDomestic'];
    final domesticPreflightFailed = payload['domesticPreflightFailed'];
    final hasPreflightResult = payload.containsKey('domesticPreflightFailed');
    if (payload.length != (hasPreflightResult ? 3 : 2) ||
        !payload.containsKey('isDomestic') ||
        status is! Map<String, Object?> ||
        (isDomestic != null && isDomestic is! bool) ||
        (hasPreflightResult && domesticPreflightFailed is! bool)) {
      throw const BridgeFormatException(
        'SCM redetection response is incompatible.',
      );
    }
    return ScmRouteRedetection(
      parse(status),
      isDomestic as bool?,
      domesticPreflightFailed: domesticPreflightFailed == true,
    );
  }

  @override
  Future<ScmRouteStatus> read() async => parse(
    (await _session.request(
      readRequest,
      payload: const {'schemaVersion': 1},
    )).payload,
  );

  @override
  Future<ScmRouteStatus> save(ScmRouteMode mode) async => parse(
    (await _session.request(
      saveRequest,
      payload: {'schemaVersion': 1, 'mode': mode.name},
    )).payload,
  );

  static ScmRouteStatus parse(Map<String, Object?> payload) {
    T? pick<T extends Enum>(List<T> values, Object? name) {
      for (final value in values) {
        if (value.name == name) return value;
      }
      return null;
    }

    final mode = pick(ScmRouteMode.values, payload['mode']);
    final active = pick(ScmRouteActive.values, payload['active']);
    final rawReason = payload['reason'];
    final reason = pick(ScmRouteReason.values, rawReason);
    final restart = payload['restartRequired'];
    if (payload.length != 4 ||
        !payload.containsKey('reason') ||
        mode == null ||
        active == null ||
        (rawReason != null && reason == null) ||
        restart is! bool) {
      throw const BridgeFormatException('SCM route response is incompatible.');
    }
    return ScmRouteStatus(
      mode: mode,
      active: active,
      reason: reason,
      restartRequired: restart,
    );
  }
}
