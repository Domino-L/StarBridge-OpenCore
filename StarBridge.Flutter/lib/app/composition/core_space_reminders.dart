import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../features/party_rooms/party_rooms_module.dart';
import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'space_message_reader.dart';

/// D381: with SCM Core groups and rooms the Relay room directory is gone. The
/// home shelf's background room read reads the first page of received Core
/// invitations, and of the join requests of the rooms this account owns,
/// instead. The Host turns new ones into the room sound and reminder card;
/// these reads change nothing.
///
/// Only the home shelf's refresh (home shown, in view, foreground, not a
/// local-only account) and explicit refreshes call it: the room session's
/// 8-second timer skips home-shelf-only ports. A pass also needs the app in
/// the foreground and at least 30 seconds since the last one. A failing read
/// backs off on its own (1, 2, 4, then at most 5 minutes); a signed-out
/// account reads no Core data and is not a failure.
final class CoreSpaceReminderRoomsPort implements HomeShelfOnlyRoomsPort {
  CoreSpaceReminderRoomsPort(
    BridgeClientSession session, {
    void Function(Object?)? onReminder,
    DateTime Function()? now,
    bool Function()? foreground,
  }) : _session = session,
       _spaces = BridgeSocialSpaces(session, onReminder: onReminder),
       _now = now ?? DateTime.now,
       _foreground = foreground ?? _appForeground,
       // D413: group and room messages, read only after a Core chat hint.
       messages = SpaceMessageReader(session, BridgeSocialSpaces(session));

  /// The room page is the Core one; a room reminder opens it (shell).
  static const failure = 'coreSpaces';

  /// Join requests are read for at most this many owned rooms per pass.
  static const ownedRoomLimit = 2;

  /// The shortest time between two passes.
  static const minInterval = Duration(seconds: 30);

  /// The longest wait after repeated failed reads.
  static const maxBackoff = Duration(minutes: 5);

  static bool _appForeground() =>
      switch (WidgetsBinding.instance.lifecycleState) {
        null || AppLifecycleState.resumed => true,
        _ => false,
      };

  final BridgeClientSession _session;
  final BridgeSocialSpaces _spaces;
  final SpaceMessageReader messages;
  int? _generation;
  final DateTime Function() _now;
  final bool Function() _foreground;
  final _invitations = _Backoff();
  final _rooms = _Backoff();
  Future<void>? _reading;
  DateTime? _lastPass;
  bool _closed = false;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<RoomReadResult> read() async {
    final now = _now();
    final last = _lastPass;
    if (!_closed &&
        _reading == null &&
        _foreground() &&
        // Two seconds of slack: the home shelf asks on the same 30 s period.
        (last == null ||
            !now.isBefore(
              last.add(minInterval - const Duration(seconds: 2)),
            ))) {
      _lastPass = now;
      _reading = _pass().whenComplete(() => _reading = null);
    }
    await _reading;
    return const RoomReadResult(RoomReadState.unavailable, failure: failure);
  }

  Future<void> _pass() async {
    if (!_spaces.available) return;
    // Another account or session starts without the previous one's backoff.
    if (_generation != _session.activeGeneration) {
      _generation = _session.activeGeneration;
      _invitations.succeeded();
      _rooms.succeeded();
    }
    if (_invitations.ready(_now())) {
      await _attempt(_invitations, () async {
        await _spaces.invitations();
      });
    }
    if (_closed || !_rooms.ready(_now())) return;
    List<SocialSpace>? rooms;
    await _attempt(_rooms, () async {
      rooms = (await _spaces.list(SocialSpaceKind.party)).items;
    });
    final owned = (rooms ?? const <SocialSpace>[])
        .where((room) => room.isOwner)
        .take(ownedRoomLimit);
    for (final room in owned) {
      if (_closed) return;
      try {
        await _spaces.applications(room.ref);
      } on Object {
        // Ownership can end between the list and this read.
      }
    }
  }

  Future<void> _attempt(_Backoff lane, Future<void> Function() read) async {
    if (_closed) return;
    try {
      await read();
      lane.succeeded();
    } on BridgeClientException catch (error) {
      // Signed out or no Core: nothing was read from Core, so no backoff.
      if (error.code == 'spaces.sign_in' ||
          error.code == 'spaces.unavailable') {
        lane.succeeded();
      } else {
        lane.failed(_now());
      }
    } on Object {
      lane.failed(_now());
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    await messages.close();
  }
}

final class _Backoff {
  int _failures = 0;
  DateTime? _retryAt;

  bool ready(DateTime now) {
    final retry = _retryAt;
    return retry == null || !now.isBefore(retry);
  }

  void succeeded() {
    _failures = 0;
    _retryAt = null;
  }

  void failed(DateTime now) {
    _failures++;
    final wait =
        const Duration(minutes: 1) * (1 << (_failures > 4 ? 3 : _failures - 1));
    final capped = wait > CoreSpaceReminderRoomsPort.maxBackoff
        ? CoreSpaceReminderRoomsPort.maxBackoff
        : wait;
    _retryAt = now.add(capped);
  }
}
