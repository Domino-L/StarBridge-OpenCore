import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_social_spaces.dart';

/// C6: the client's rooms page and the in-game menu can show the same PARTY at
/// once, both in this engine. The Host keeps one viewed PARTY (its presence and
/// keepalive) and any deactivate clears it, so closing one of them used to drop
/// presence while the other still showed the room. Each viewer now holds a
/// lease while it shows a PARTY; only the last one to let go deactivates.
///
/// One per Host session (never global state). A lease belongs to the session
/// generation it was taken in; an account or session change forgets them all.
final class CorePartyViewLeases {
  CorePartyViewLeases._(this._session);

  static final _sessions = Expando<CorePartyViewLeases>();
  static CorePartyViewLeases of(BridgeClientSession session) =>
      _sessions[session] ??= CorePartyViewLeases._(session);

  final BridgeClientSession _session;
  final _holders = <Object, SpaceRef>{};
  int? _generation;

  void _current() {
    final generation = _session.activeGeneration;
    if (_generation == generation) return;
    _generation = generation;
    _holders.clear();
  }

  /// [holder] shows [ref]; a holder shows at most one PARTY at a time.
  void hold(Object holder, SpaceRef ref) {
    if (ref.kind != SocialSpaceKind.party) return;
    _current();
    _holders[holder] = ref;
  }

  /// [holder] stops showing [ref]. True when nobody else still shows it, so
  /// the caller may deactivate it at the Host.
  bool release(Object holder, SpaceRef ref) {
    if (ref.kind != SocialSpaceKind.party) return false;
    _current();
    if (_holders[holder] == ref) _holders.remove(holder);
    return !_holders.values.contains(ref);
  }

  /// Whether anyone shows [ref] (tests).
  bool held(SpaceRef ref) {
    _current();
    return _holders.values.contains(ref);
  }
}
