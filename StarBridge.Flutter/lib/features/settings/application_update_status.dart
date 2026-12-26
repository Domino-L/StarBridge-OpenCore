import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';

/// The verified Host projection, shared by automatic and explicit checks.
final class ApplicationUpdateStatus {
  ApplicationUpdateStatus._(this.payload);
  final Map<String, dynamic> payload;
  String get state => payload['state'] as String;
  String? get version => payload['availableVersion'] as String?;

  static bool validVersion(Object? version) =>
      version is String &&
      version.length <= 96 &&
      RegExp(r'^\d+\.\d+\.\d+(?:\.\d+)?$').hasMatch(version);

  factory ApplicationUpdateStatus.parse(Map<String, dynamic> value) {
    const keys = {
      'schemaVersion',
      'state',
      'currentVersion',
      'availableVersion',
      'notes',
    };
    const states = {
      'channel-unconfigured',
      'up-to-date',
      'available',
      'auto-disabled',
      'recovery-required',
      'recovery-completed',
      'recovery-failed',
      'configuration-invalid',
      'channel-unavailable',
      'verification-failed',
    };
    if (value.length != keys.length ||
        !value.keys.every(keys.contains) ||
        value['schemaVersion'] != 1 ||
        !states.contains(value['state']) ||
        ![
          'currentVersion',
          'availableVersion',
          'notes',
        ].every((k) => value[k] == null || value[k] is String) ||
        (value['currentVersion'] as String? ?? '').length > 96 ||
        (value['availableVersion'] as String? ?? '').length > 96 ||
        (value['notes'] as String? ?? '').length > 16384 ||
        (['available', 'recovery-required'].contains(value['state']) &&
            !validVersion(value['availableVersion'])) ||
        (!['available', 'recovery-required'].contains(value['state']) &&
            (value['availableVersion'] != null || value['notes'] != null))) {
      throw const FormatException('Incompatible update status');
    }
    return ApplicationUpdateStatus._(Map.unmodifiable(value));
  }
}

/// Session-scoped projection of the checks and scheduler snapshots already
/// consumed by the shell. Dismissing an announcement never clears an offer.
final class ApplicationUpdateAvailability extends ValueNotifier<String?> {
  ApplicationUpdateAvailability() : super(null);

  static final _sessions = Expando<ApplicationUpdateAvailability>();
  static ApplicationUpdateAvailability forSession(BridgeClientSession session) =>
      _sessions[session] ??= ApplicationUpdateAvailability();

  String? _checkedVersion;
  bool _busy = false;
  bool? _testChannel;

  void checked(ApplicationUpdateStatus status) {
    if (status.state == 'available') {
      _checkedVersion = status.version;
    } else if (status.state == 'up-to-date' ||
        status.state == 'recovery-completed') {
      _checkedVersion = null;
    } else {
      return;
    }
    value = _busy ? null : _checkedVersion;
  }

  void automatic(Map<String, dynamic> snapshot) {
    if (snapshot['schemaVersion'] != 1) return;
    final state = snapshot['state'];
    final version = snapshot['version'];
    if (state is! String) return;
    final testChannel = snapshot['testChannel'];
    if (testChannel is bool) {
      if (_testChannel != null && _testChannel != testChannel) {
        _checkedVersion = null;
      }
      _testChannel = testChannel;
    }
    // The Host knows every manual result before it arrives here, and takes it
    // back in any state when the release cannot be installed any more.
    if (snapshot['manualInstallable'] == false) _checkedVersion = null;
    if (state == 'downloading' || state == 'installing') {
      _busy = true;
      value = null;
      return;
    }
    if (state == 'installed' || state == 'up-to-date' || state == 'paused') {
      _checkedVersion = null;
    }
    // An idle scheduler says nothing about a manual check. With automatic
    // updates off it still names a newer release, without fetching it.
    // A ready package is waiting for exit, not currently being installed.
    final offered = const {
      'notifyOnly',
      'disabled',
      'ready',
      'available',
      'pausedForGame',
      'failed',
      'lowDisk',
    }.contains(state);
    _busy = false;
    value = offered && ApplicationUpdateStatus.validVersion(version)
        ? version as String
        : _checkedVersion;
  }
}
