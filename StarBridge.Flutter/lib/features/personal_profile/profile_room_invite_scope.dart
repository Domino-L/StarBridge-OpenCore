import 'package:flutter/widgets.dart';

import '../party_rooms/party_rooms_module.dart';
import '../party_rooms/room_commands.dart';
import '../party_rooms/room_invitations.dart';

typedef ProfileRoomHost = ({String roomId, int revision});

/// Gives visitor profiles access to the current room's existing invite path.
class ProfileRoomInviteScope extends StatelessWidget {
  const ProfileRoomInviteScope({
    required this._module,
    required this.child,
    super.key,
  });

  final PartyRoomsModule _module;
  final Widget child;

  static ProfileRoomInvites? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_RoomInviteBinding>()?.invites;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _module,
    child: child,
    builder: (context, child) {
      final invites = ProfileRoomInvites._(_module);
      return _RoomInviteBinding(
        invites: invites,
        host: invites.currentHost,
        sent: invites.sentSignature,
        child: child!,
      );
    },
  );
}

class _RoomInviteBinding extends InheritedWidget {
  const _RoomInviteBinding({
    required this.invites,
    required this.host,
    required this.sent,
    required super.child,
  });

  final ProfileRoomInvites invites;
  final ProfileRoomHost? host;
  final String sent;

  // S2 R1 P1-1: a change to the room's sent invitations (a revoke, a new
  // invite elsewhere) also makes open visitor pages check their list again.
  @override
  bool updateShouldNotify(_RoomInviteBinding oldWidget) =>
      oldWidget.host != host ||
      oldWidget.sent != sent ||
      oldWidget.invites != invites;
}

class ProfileRoomInvites {
  ProfileRoomInvites._(this._module);

  final PartyRoomsModule _module;

  ProfileRoomHost? get currentHost {
    final room = _module.currentRoom;
    return room != null && room.viewerIsHost
        ? (roomId: room.id, revision: _module.contextRevision)
        : null;
  }

  /// The current room's sent invitations, as a value that changes whenever
  /// one is added, revoked or expires.
  String get sentSignature {
    final room = _module.currentRoom;
    if (room == null) return '';
    // Sorted, so a reply that only reorders the same invitations is no
    // change (S2 R2 P3).
    return ([
      for (final item
          in _module.directory?.sentInvitations ?? const <RoomInvitation>[])
        if (item.roomId == room.id) item.id,
    ]..sort()).join(',');
  }

  Future<RoomCommandResult> inviteTargets(ProfileRoomHost host) =>
      _execute(host, RoomOperation.inviteTargets, const {});

  Future<RoomCommandResult> invite(
    ProfileRoomHost host,
    RoomInviteTarget target,
  ) => _execute(host, RoomOperation.invite, {'targetRef': target.reference});

  Future<RoomCommandResult> _execute(
    ProfileRoomHost host,
    RoomOperation operation,
    Map<String, Object?> data,
  ) async {
    if (currentHost != host) {
      return const RoomCommandResult('rejected', error: 'notHost');
    }
    return _module.execute(
      RoomCommand(operation, {'roomId': host.roomId, ...data}),
      expectedRevision: host.revision,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProfileRoomInvites && identical(_module, other._module);

  @override
  int get hashCode => identityHashCode(_module);
}
