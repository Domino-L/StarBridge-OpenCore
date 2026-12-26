import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/window/menu_window_preferences.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';

/// Which SCM route the Host uses (user-approved preview, 2026-10-29). The Host
/// owns the endpoints.
enum ScmRouteMode { auto, domestic, overseas }

enum ScmRouteActive { domestic, overseas }

/// Why the Host selected the current route.
enum ScmRouteReason {
  runtimeDomestic,
  runtimeOverseas,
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
    this.checking = false,
  });

  final ScmRouteMode mode;
  final ScmRouteActive active;
  final ScmRouteReason? reason;

  /// The saved mode or the newly detected route takes effect after restart.
  final bool restartRequired;
  final bool checking;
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

abstract interface class ScmRouteCheckingProvider {
  ValueListenable<bool>? get routeChecking;
}

abstract interface class ScmRouteRedetectionProvider {
  ScmRouteRedetectionPort? get routeRedetection;
}

final class BridgeScmRoute
    implements ScmRoutePort, ScmRouteRedetectionPort, ScmRouteInvalidationPort {
  BridgeScmRoute._(this._session);
  static final _routes = Expando<BridgeScmRoute>();
  factory BridgeScmRoute(BridgeClientSession session) =>
      _routes[session] ??= BridgeScmRoute._(session);
  final BridgeClientSession _session;
  bool _requestChecking = true;
  final _checking = ValueNotifier(false);
  ValueListenable<bool> get checking => _checking;

  // One startup decision and one menu refresh per connected Host.
  late final Future<String?> startupRoot = _resolveStartup();

  Future<void> _waitForRecheck() async {
    if (_session.isClosed) return;
    final wake = Completer<void>();
    final timer = Timer(const Duration(seconds: 1), wake.complete);
    void onClosed() {
      timer.cancel();
      if (!wake.isCompleted) wake.complete();
    }

    _session.closedChanged.addListener(onClosed);
    try {
      await wake.future;
    } finally {
      _session.closedChanged.removeListener(onClosed);
    }
  }

  Future<String?> _resolveStartup() async {
    if (!_session.hostCapabilities.contains(readRequest)) return null;
    try {
      if (!(await read()).checking) return null;
      _checking.value = true;
      do {
        await _waitForRecheck();
        if (_session.isClosed) return null;
      } while ((await read()).checking);
      _checking.value = false;
      if (_session.hostCapabilities.contains('applicationPreferences.menu')) {
        return (await BridgeMenuWindowPreferences(_session).read()).scmWebsiteRoot;
      }
    } on Object {
      // Advisory only. Login and normal menu reads remain independent.
    } finally {
      _checking.value = false;
    }
    return null;
  }

  Stream<void> get presenceChanges => _session.events
      .where((event) => event.name == 'presence.changed')
      .map((_) {});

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
  Future<ScmRouteStatus> read() async {
    if (_requestChecking) {
      try {
        final response = await _session.request(
          readRequest,
          payload: const {'schemaVersion': 1, 'acceptsChecking': true},
        );
        return parse(response.payload, reading: true);
      } on BridgeRemoteException catch (error) {
        if (error.code != 'scmRoute.invalid_request') rethrow;
        // Older Hosts reject extra fields. All readers share this session.
        _requestChecking = false;
      }
    }
    final legacy = await _session.request(
      readRequest,
      payload: const {'schemaVersion': 1},
    );
    // Transitional Hosts rejected the flag but always sent checking.
    if (legacy.payload['checking'] is bool) {
      return parse({...legacy.payload}..remove('checking'));
    }
    return parse(legacy.payload);
  }

  @override
  Future<ScmRouteStatus> save(ScmRouteMode mode) async => parse(
    (await _session.request(
      saveRequest,
      payload: {'schemaVersion': 1, 'mode': mode.name},
    )).payload,
  );

  static ScmRouteStatus parse(
    Map<String, Object?> payload, {
    bool reading = false,
  }) {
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
    final hasChecking = reading && payload.containsKey('checking');
    if (payload.length != (hasChecking ? 5 : 4) ||
        hasChecking && payload['checking'] is! bool ||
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
      checking: payload['checking'] == true,
    );
  }
}
