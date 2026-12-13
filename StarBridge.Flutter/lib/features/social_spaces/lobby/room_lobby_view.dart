import 'dart:async';

import 'package:flutter/material.dart';

import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../../design_system/surfaces/starbridge_surface.dart';
import '../../../design_system/tokens/color_tokens.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../party_rooms/room_filter_panel.dart';
import '../../party_rooms/room_tag_catalog.dart';
import '../bridge_social_spaces.dart';
import '../social_space_controls.dart';
import '../social_spaces_controller.dart';
import 'bridge_room_lobby.dart';
import 'lobby_room_card.dart';
import 'room_lobby_controller.dart';

/// D434: the public lobby beside "my rooms". Joining a direct room opens it
/// there; an approval room (or `approval_required`) goes to Core's own
/// application. Nothing without a backend appears (D435).
class RoomLobbyView extends StatefulWidget {
  const RoomLobbyView({
    required this.lobby,
    required this.spaces,
    required this.onOpen,
    super.key,
  });

  final RoomLobbyController lobby;
  final SocialSpacesController spaces;

  /// Shows a joined room in "my rooms".
  final ValueChanged<SocialSpace> onOpen;

  @override
  State<RoomLobbyView> createState() => _RoomLobbyViewState();
}

class _RoomLobbyViewState extends State<RoomLobbyView> {
  late final _search = TextEditingController(text: widget.lobby.query);
  String? _notice;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _joined(LobbyRoom room) =>
      widget.spaces.spaces?.any((space) => space.ref.key == room.key) ?? false;

  SpaceRef _ref(LobbyRoom room) => (kind: SocialSpaceKind.party, key: room.key);

  Future<void> _open(LobbyRoom room) async {
    final space = await widget.spaces.bridge.read(
      'get',
      (body) => SocialSpace.fromJson(body as Map),
      ref: _ref(room),
    );
    if (!mounted) return;
    unawaited(widget.spaces.refreshList());
    widget.onOpen(space);
  }

  Future<void> _apply(LobbyRoom room) async {
    await widget.spaces.bridge.write(
      'apply',
      (body) => SocialSpaceRequest.fromJson(body as Map),
      ref: _ref(room),
    );
    if (mounted) setState(() => _notice = 'applied');
  }

  Future<void> _join(LobbyRoom room) async {
    final lobby = widget.lobby;
    if (!lobby.beginJoin(room.key)) return;
    setState(() => _notice = null);
    try {
      // Java decides first, approval rooms included (friends only, closed
      // recruitment, a listing that changed); "approval_required" then goes to
      // Core's own application (R1 P2-4).
      try {
        await lobby.lobby.join(room.key);
      } on LobbyFailure catch (failure) {
        switch (failure.code) {
          case 'approval_required':
            await _apply(room);
            return;
          case 'already_member':
            break;
          case 'outcome_unknown':
            // Never resent: refresh "my rooms" to see whether it worked.
            if (mounted) setState(() => _notice = 'error.outcome_unknown');
            unawaited(widget.spaces.refreshList());
            return;
          default:
            rethrow;
        }
      }
      try {
        await _open(room);
      } on Object {
        // Joined, but the room could not be read yet: my rooms shows it.
        unawaited(widget.spaces.refreshList());
        if (mounted) setState(() => _notice = 'joinedRefresh');
      }
    } on LobbyFailure catch (failure) {
      if (mounted) setState(() => _notice = _failureText(failure.code));
    } on Object catch (failure) {
      if (mounted) {
        setState(
          () => _notice = 'core.${socialSpaceError(failure, write: true)}',
        );
      }
    } finally {
      lobby.endJoin(room.key);
    }
  }

  static String _failureText(String code) => switch (code) {
    'room_service_unavailable' ||
    'room_not_found' ||
    'friends_only' ||
    'room_full' ||
    'recruitment_closed' ||
    'already_in_room' ||
    'outcome_unknown' ||
    'rate_limited' ||
    'sign_in' => 'error.$code',
    _ => 'error.other',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.lobby, widget.spaces]),
    builder: (context, _) {
      final lobby = widget.lobby;
      final rooms = lobby.rooms;
      final shown = lobby.shown;
      final tokens = context.tokens;
      final notice = _notice;
      final Widget body;
      if (lobby.error == 'room_service_unavailable' && rooms == null) {
        body = _Centered(
          text: lobbyText(context, 'unavailable'),
          retry: lobby.coolingDown || lobby.loading ? null : lobby.refresh,
        );
      } else if (rooms == null) {
        body = _Centered(
          text: lobby.error == null
              ? spaceText(context, 'loading')
              : lobbyText(context, _failureText(lobby.error!)),
          retry: lobby.error == null || lobby.coolingDown || lobby.loading
              ? null
              : lobby.refresh,
        );
      } else if (shown.isEmpty && lobby.next == null) {
        body = _Centered(
          text: lobbyText(context, rooms.isEmpty ? 'empty' : 'filteredEmpty'),
        );
      } else {
        final filteredEmpty = shown.isEmpty;
        final roomCount = filteredEmpty ? 1 : shown.length;
        body = ListView.separated(
          key: const Key('lobby-list'),
          itemCount: roomCount + (lobby.next == null ? 0 : 1),
          separatorBuilder: (_, _) => SizedBox(height: tokens.space.sm),
          itemBuilder: (context, index) {
            if (index == roomCount) {
              return Align(
                child: StarBridgeActionButton(
                  controlKey: const Key('lobby-more'),
                  onActivate: lobby.loading
                      ? null
                      : (_) => unawaited(lobby.refresh(more: true)),
                  child: Text(lobbyText(context, 'more')),
                ),
              );
            }
            if (filteredEmpty) {
              return _Centered(text: lobbyText(context, 'loadedFilteredEmpty'));
            }
            final room = shown[index];
            final joined = _joined(room);
            return LobbyRoomCard(
              room: room,
              joined: joined,
              joining: lobby.joining.contains(room.key),
              onJoin: widget.spaces.usable ? () => _join(room) : null,
              onOpen: joined && widget.spaces.usable
                  ? () => unawaited(_openSafely(room))
                  : null,
            );
          },
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(lobbyText(context, 'hint')),
          SizedBox(height: tokens.space.sm),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('lobby-search'),
                  controller: _search,
                  contextMenuBuilder: starBridgeTextContextMenu,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: lobbyText(context, 'search'),
                  ),
                  onChanged: (value) => lobby.setFilter(query: value),
                ),
              ),
              SizedBox(width: tokens.space.sm),
              StarBridgeActionButton(
                controlKey: const Key('lobby-refresh'),
                onActivate: lobby.loading || lobby.coolingDown
                    ? null
                    : (_) => unawaited(lobby.refresh()),
                child: Text(spaceText(context, 'refresh')),
              ),
            ],
          ),
          if (lobby.loading) const LinearProgressIndicator(),
          if (notice != null) ...[
            SizedBox(height: tokens.space.xs),
            Semantics(
              liveRegion: true,
              child: Text(
                notice.startsWith('core.')
                    ? spaceText(context, 'error.${notice.substring(5)}')
                    : lobbyText(context, notice),
                key: const Key('lobby-notice'),
              ),
            ),
          ],
          if (rooms != null &&
              lobby.error != null &&
              lobby.error != 'room_service_unavailable')
            Text(lobbyText(context, _failureText(lobby.error!))),
          SizedBox(height: tokens.space.sm),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final filters = StarBridgeSurface(
                  role: SurfaceRole.panel,
                  // The old panel scrolls its own tree in a bounded height.
                  child: RoomFilterPanel(
                    key: const Key('lobby-filter'),
                    options: RoomTagCatalog.exampleOptions,
                    selected: lobby.tags,
                    onChanged: (tags) => lobby.setFilter(tags: tags),
                  ),
                );
                if (constraints.maxWidth < 760) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(height: 180, child: filters),
                      SizedBox(height: tokens.space.sm),
                      Expanded(child: body),
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: 254, child: filters),
                    SizedBox(width: tokens.space.md),
                    Expanded(child: body),
                  ],
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Future<void> _openSafely(LobbyRoom room) async {
    try {
      await _open(room);
    } on Object catch (failure) {
      if (mounted) {
        setState(
          () => _notice = 'core.${socialSpaceError(failure, write: false)}',
        );
      }
    }
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.text, this.retry});
  final String text;
  final Future<void> Function({bool more, bool quiet})? retry;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(text, key: const Key('lobby-state'), textAlign: TextAlign.center),
        if (retry case final again?) ...[
          SizedBox(height: context.tokens.space.sm),
          StarBridgeActionButton(
            controlKey: const Key('lobby-retry'),
            onActivate: (_) => unawaited(again()),
            child: Text(lobbyText(context, 'retry')),
          ),
        ],
      ],
    ),
  );
}
