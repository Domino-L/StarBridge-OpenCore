import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../platform/bridge/bridge_client_session.dart';
import '../../../platform/bridge/bridge_envelope.dart';
import '../../party_rooms/room_tag_catalog.dart';
import 'bridge_room_lobby.dart';

/// D434: the lobby list. Reads only while shown; filter and search stay local
/// on what is loaded (§5.1 C). A 503 is "unavailable", never "no rooms".
final class RoomLobbyController extends ChangeNotifier {
  RoomLobbyController(this.lobby, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    final session = lobby.session;
    _observeGeneration = session.observeGenerationChanges((_, _) => _reset());
    session.hostCapabilityChanges.addListener(_capabilityChanged);
    _available = lobby.available;
    _events = session.events.listen((event) {
      // Chat hints (socialSpaces.changed) do not reread the lobby: that would
      // spend Java's 30-a-minute discover limit (R1 P2-3). Refresh is manual.
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _reset();
      }
    });
  }

  final BridgeRoomLobby lobby;
  final DateTime Function() _clock;
  late final void Function() _observeGeneration;
  late final StreamSubscription<BridgeEnvelope> _events;
  late bool _available;
  bool _active = false, _closed = false;
  int _read = 0;

  List<LobbyRoom>? rooms;
  String? next;
  bool loading = false;

  /// Without the `roomLobby.` prefix: unavailable, rate_limited, sign_in, ...
  String? error;
  DateTime? _retryAt;
  Timer? _cooldown;
  Set<String> tags = const {};
  String query = '';
  final joining = <String>{};

  bool get available => lobby.available;
  bool get active => _active;

  /// While a 429's Retry-After lasts, refresh stays off.
  bool get coolingDown {
    final until = _retryAt;
    return until != null && _clock().isBefore(until);
  }

  List<LobbyRoom> get shown {
    final all = rooms ?? const <LobbyRoom>[];
    final text = query.trim().toLowerCase();
    if (tags.isEmpty && text.isEmpty) return all;
    return [
      for (final room in all)
        if (RoomTagCatalog.matchesTags(room.tags, tags, [room.name], text))
          room,
    ];
  }

  void setActive(bool value) {
    if (_closed || _active == value) return;
    _active = value;
    if (value) {
      if (rooms == null) unawaited(refresh());
    } else {
      _read++;
      loading = false;
      notifyListeners();
    }
  }

  void setFilter({Set<String>? tags, String? query}) {
    if (tags != null) this.tags = tags;
    if (query != null) this.query = query;
    notifyListeners();
  }

  Future<void> refresh({bool more = false, bool quiet = false}) async {
    if (_closed || !_active || !available || coolingDown) return;
    if (more && next == null) return;
    final read = ++_read;
    loading = true;
    if (!quiet) error = null;
    notifyListeners();
    try {
      final page = await lobby.discover(cursor: more ? next : null);
      if (read != _read || _closed) return;
      rooms = more ? [...?rooms, ...page.rooms] : page.rooms;
      next = page.next;
      error = null;
    } on LobbyFailure catch (failure) {
      if (read != _read || _closed) return;
      error = failure.code;
      if (failure.retryAfter case final wait?) {
        _retryAt = _clock().add(wait);
        _cooldown?.cancel();
        _cooldown = Timer(wait, () {
          if (!_closed) notifyListeners();
        });
      }
      // An unavailable lobby must not look empty.
      if (failure.code == 'room_service_unavailable' && !more) rooms = null;
    } finally {
      if (read == _read && !_closed) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Marks a room as being joined; false when it already is (no double send).
  bool beginJoin(String key) {
    if (!joining.add(key)) return false;
    notifyListeners();
    return true;
  }

  void endJoin(String key) {
    if (joining.remove(key) && !_closed) notifyListeners();
  }

  void _capabilityChanged() {
    final value = lobby.available;
    if (_available == value) return;
    _available = value;
    _reset();
  }

  void _reset() {
    if (_closed) return;
    _read++;
    rooms = null;
    next = null;
    error = null;
    _retryAt = null;
    _cooldown?.cancel();
    loading = false;
    joining.clear();
    notifyListeners();
    if (_active) unawaited(refresh());
  }

  @override
  void dispose() {
    _closed = true;
    _read++;
    _cooldown?.cancel();
    _observeGeneration();
    lobby.session.hostCapabilityChanges.removeListener(_capabilityChanged);
    unawaited(_events.cancel());
    super.dispose();
  }
}

/// Lets tests and widgets see whether a session offers the lobby at all.
bool lobbyOffered(BridgeClientSession session) =>
    session.hostCapabilities.contains(BridgeRoomLobby.capability);
