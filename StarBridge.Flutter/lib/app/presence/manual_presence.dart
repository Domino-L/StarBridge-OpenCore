import '../../shared/relay_services.dart';

import 'package:flutter/foundation.dart';

import '../../features/onboarding/connection_mode_port.dart';
import '../../shared/release/official_client_profile.dart';

/// Historical WPF/Host wire modes. The UI offers online/invisible only;
/// inGame remains readable for compatibility, while normal game state is detected.
enum PresenceVisibility { online, inGame, invisible }

@immutable
class ManualPresenceSnapshot {
  const ManualPresenceSnapshot({
    required this.scope,
    this.confirmedMode,
    this.automaticKey = 'presence.unknown',
    this.canChange = false,
    this.hasRealtimeAuthority = false,
    this.networkTakeover = false,
    this.realtimeStatus,
  });

  /// An opaque account/session generation, never a display name or credential.
  final Object scope;
  final PresenceVisibility? confirmedMode;
  final String automaticKey;
  final bool canChange;
  final bool hasRealtimeAuthority;
  final bool networkTakeover;
  final int? realtimeStatus;

  /// The one rule every own-status surface shares (D05): this account has
  /// confirmed that it is invisible.
  bool get confirmedInvisible => confirmedMode == PresenceVisibility.invisible;

  /// What this user's own screens show. A confirmed invisible wins over a live
  /// online, away or in-game value; an observed disconnection stays visible.
  /// Display only: decisions about counting, receipts or sending read
  /// [observedKey].
  String get selfKey =>
      confirmedInvisible &&
          (!hasRealtimeAuthority || const {1, 2, 3}.contains(realtimeStatus))
      ? 'presence.invisible'
      : observedKey;

  /// The live observation first, the confirmed mode only without one.
  String get observedKey => hasRealtimeAuthority
      ? switch (realtimeStatus) {
          0 => 'presence.offline',
          1 =>
            automaticKey == 'presence.away' || automaticKey == 'presence.inGame'
                ? automaticKey
                : 'presence.online',
          2 => 'presence.inGame',
          3 => 'presence.invisible',
          _ => 'presence.unknown',
        }
      : switch (confirmedMode) {
          PresenceVisibility.invisible => 'presence.invisible',
          PresenceVisibility.inGame => 'presence.inGame',
          PresenceVisibility.online => switch (automaticKey) {
            'presence.online' ||
            'presence.inGame' ||
            'presence.away' ||
            'presence.offline' => automaticKey,
            _ => 'presence.unknown',
          },
          null => 'presence.unknown',
        };
}

String ownShownPresenceKey(ManualPresenceController controller) {
  final key = controller.selfKey;
  if (controller.snapshot.hasRealtimeAuthority) return key;
  return switch (key) {
    'presence.online' || 'presence.inGame' || 'presence.away' =>
      'presence.unknown',
    _ => key,
  };
}

/// Shared by avatar menu, top-bar badge and tray. The source owns confirmed
/// state; this controller neither persists a second value nor publishes status.
/// The writer must guard the supplied scope before side effects and complete
/// after publishing its authoritative result into [source].
class ManualPresenceController extends ChangeNotifier {
  ManualPresenceController({
    required this.source,
    this.write,
    this.connectionMode,
  }) {
    _scope = source.value.scope;
    source.addListener(_onSource);
    relayServices.addListener(_onMode);
    connectionMode?.addListener(_onMode);
  }

  final ValueListenable<ManualPresenceSnapshot> source;
  final Future<void> Function(PresenceVisibility mode, Object scope)? write;
  final ConnectionModeControl? connectionMode;
  late Object _scope;
  bool _busy = false, _failed = false, _disposed = false;
  int _request = 0;
  bool get busy => _busy || (connectionMode?.busy ?? false);

  /// A change of visibility has been sent and is not confirmed either way.
  bool get switching => _busy && !isOffline;
  bool get failed => _failed || (connectionMode?.failed ?? false);
  bool get canChange =>
      write != null &&
      source.value.canChange &&
      !busy &&
      (connectionMode?.allowsOnlineTraffic ?? true);
  bool get isOffline =>
      OfficialClientProfile.connectionModes &&
      (connectionMode?.snapshot.isOffline ?? false);
  String get selfKey => isOffline
      ? 'presence.manualOffline'
      : connectionMode != null && !connectionMode!.allowsOnlineTraffic
      ? 'presence.unknown'
      : accountKey;

  /// The own status without the connection mode. A change still being written
  /// is not confirmed either way, so nothing is guessed.
  String get accountKey => _busy ? 'presence.unknown' : snapshot.selfKey;

  /// [ManualPresenceSnapshot.observedKey] under the same connection gates; for
  /// decisions, never for display.
  String get observedKey => isOffline
      ? 'presence.manualOffline'
      : connectionMode != null && !connectionMode!.allowsOnlineTraffic
      ? 'presence.unknown'
      : snapshot.observedKey;
  void _onMode() {
    if (!_disposed) notifyListeners();
  }

  ManualPresenceSnapshot get snapshot => source.value;

  void _onSource() {
    if (_scope != source.value.scope) {
      _scope = source.value.scope;
      _request++;
      _busy = false;
      _failed = false;
    }
    notifyListeners();
  }

  Future<void> select(PresenceVisibility mode) async {
    if (!canChange || snapshot.confirmedMode == mode) return;
    final generation = ++_request;
    final scope = snapshot.scope;
    _busy = true;
    _failed = false;
    notifyListeners();
    try {
      await write!(mode, scope);
      if (!_disposed && generation == _request) {
        // Successful transport alone is not proof that visibility changed.
        _failed = snapshot.confirmedMode != mode;
      }
    } on Object {
      if (!_disposed && generation == _request) _failed = true;
    } finally {
      if (!_disposed && generation == _request) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _request++;
    relayServices.removeListener(_onMode);
    source.removeListener(_onSource);
    connectionMode?.removeListener(_onMode);
    super.dispose();
  }
}
