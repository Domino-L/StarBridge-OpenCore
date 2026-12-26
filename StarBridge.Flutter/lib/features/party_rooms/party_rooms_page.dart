import '../../shared/guide/guide_empty_state.dart';
import '../../shared/guide/guide_scope.dart';

import 'dart:async';

import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'party_rooms_module.dart';
import 'room_action_dialogs.dart';
import 'room_management_actions.dart';
import 'room_current_toolbar.dart';
import 'room_invitation_dialog.dart';
import 'room_chat_panel.dart';
import 'room_directory_card.dart';
import 'room_members_panel.dart';
import 'room_workspace_layout.dart';
import 'room_member_removal.dart';
import 'room_member_transfer.dart';
import 'room_feedback.dart';
import 'room_tag_catalog.dart';
import 'room_tag_picker.dart';
import 'room_filter_panel.dart';

class PartyRoomsPage extends StatefulWidget {
  const PartyRoomsPage({
    required this.module,
    this.openCommunityInvite,
    this.onRefresh,
    super.key,
  });
  final PartyRoomsModule module;
  final VoidCallback? onRefresh;
  final Future<void> Function(BuildContext, String)? openCommunityInvite;
  @override
  State<PartyRoomsPage> createState() => _PartyRoomsPageState();
}

class _PartyRoomsPageState extends State<PartyRoomsPage> {
  final _listScroll = ScrollController();
  bool _entered = false;
  final _query = TextEditingController();
  Set<String> _filterTags = {};
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Outgoing AnimatedSwitcher pages must stop marking messages read immediately.
    if (NativeViewportScope.isActive(context)) {
      _entered = true;
      scheduleMicrotask(() {
        if (mounted && _entered) widget.module.enter();
      });
    } else {
      _entered = false;
      widget.module.leave();
    }
  }

  @override
  void dispose() {
    if (_entered) widget.module.leave();
    _listScroll.dispose();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.module,
    builder: (context, _) {
      final module = widget.module;
      String t(String key) => AppStrings.of(context).text('rooms.$key');
      final current = module.directory?.currentRoomId != null;
      return LayoutBuilder(
        builder: (context, constraints) {
          final wideFilters =
              !current &&
              module.state == RoomReadState.ready &&
              constraints.maxWidth - context.tokens.space.lg * 2 >= 1050;
          final content = Padding(
            padding: EdgeInsets.all(context.tokens.space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t(current ? 'current' : 'directory'),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    StarBridgeActionButton(
                      controlKey: const Key('rooms-refresh'),
                      kind: StarBridgeActionKind.quiet,
                      onActivate: module.busy
                          ? null
                          : (_) =>
                                (widget.onRefresh ??
                                () => module.refresh(foreground: true))(),
                      child: Text(
                        t(module.manualRefreshing ? 'refreshing' : 'refresh'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (!module.supportsCommands) ...[
                  Text(
                    t('readOnly'),
                    style: TextStyle(
                      color: context.tokens.colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (module.supportsCommands) ...[
                  if (current)
                    RoomCurrentToolbar(module: module)
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (module.supportsInvitations)
                          StarBridgeActionButton(
                            tone: ActionTone.info,
                            onActivate: module.canCommand
                                ? (source) => showRoomInvitations(
                                    context,
                                    module,
                                    source: source,
                                  )
                                : null,
                            child: Text(
                              '${roomActionText(context, 'invitations')} · ${module.directory?.receivedInvitations.length ?? 0}',
                            ),
                          ),
                        if (module.supportsInvitations &&
                            current &&
                            module.selectedRoom?.viewerIsHost == true)
                          StarBridgeActionButton(
                            onActivate: module.canInvite
                                ? (source) => showRoomInvitations(
                                    context,
                                    module,
                                    host: true,
                                    source: source,
                                  )
                                : null,
                            child: Text(
                              roomActionText(context, 'inviteFriends'),
                            ),
                          ),
                        if (!current) ...[
                          GuideAnchor(
                            id: 'rooms.create',
                            child: StarBridgeActionButton(
                              controlKey: const Key('room-create-open'),
                              kind: StarBridgeActionKind.primary,
                              onActivate:
                                  module.canCommand &&
                                      (module
                                              .directory
                                              ?.tagOptions
                                              .isNotEmpty ??
                                          false)
                                  ? (source) => createRoomDialog(
                                      context,
                                      module,
                                      source: source,
                                    )
                                  : null,
                              child: Text(roomActionText(context, 'create')),
                            ),
                          ),
                          StarBridgeActionButton(
                            controlKey: const Key('room-code-join-open'),
                            onActivate: module.canCommand
                                ? (source) => joinRoomDialog(
                                    context,
                                    module,
                                    source: source,
                                  )
                                : null,
                            child: Text(roomActionText(context, 'codeJoin')),
                          ),
                        ] else
                          StarBridgeActionButton(
                            controlKey: const Key('room-leave-open'),
                            tone: roomLeaveTone(module.selectedRoom),
                            onActivate: module.canCommand
                                ? (source) => leaveRoomDialog(
                                    context,
                                    module,
                                    source: source,
                                  )
                                : null,
                            child: Text(roomActionText(context, 'leave')),
                          ),
                        if (current &&
                            module.supportsManagement &&
                            module.selectedRoom?.viewerIsHost == true)
                          RoomManagementActions(module: module),
                      ],
                    ),
                  if (module.commandMessage != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: RoomFeedback(module.commandMessage!, sanction: module.commandSanction),
                    ),
                  const SizedBox(height: 12),
                ],
                if (module.previewScene != null) ...[
                  Wrap(
                    spacing: 16,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        t('example.notice'),
                        style: TextStyle(color: context.tokens.colors.accent),
                      ),
                      SizedBox(
                        width: 230,
                        child: StarBridgeSelectFormField<String>(
                          identity: 'rooms-example',
                          controlKey: const Key('rooms-example-trigger'),
                          key: ValueKey('rooms-example-${module.previewScene}'),
                          initialValue: module.previewScene,
                          decoration: InputDecoration(
                            labelText: t('example.scene'),
                          ),
                          items: [
                            for (final scene in [
                              'directory',
                              'current',
                              'host',
                              'empty',
                              'error',
                            ])
                              DropdownMenuItem(
                                value: scene,
                                child: Text(t('example.$scene')),
                              ),
                          ],
                          onChanged: module.busy
                              ? null
                              : (value) {
                                  if (value != null) {
                                    module.selectPreviewScene(value);
                                  }
                                },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                ],
                if (!current && module.state == RoomReadState.ready)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: StarBridgeFieldFrame(
                            enabled: true,
                            builder: (_, focus) => TextField(
                              focusNode: focus,
                              key: const Key('rooms-tag-search'),
                              controller: _query,
                              decoration: InputDecoration(
                                labelText: tagCopy(context, 'search'),
                              ),
                              onChanged: (_) => setState(() {}),
                              contextMenuBuilder: starBridgeTextContextMenu,
                            ),
                          ),
                        ),
                        if (!wideFilters) const SizedBox(width: 8),
                        if (!wideFilters)
                          StarBridgeActionButton(
                            controlKey: const Key('rooms-tag-filter'),
                            onActivate: (source) async {
                              final result = await showRoomTagPicker(
                                context,
                                options: module.directory!.tagOptions,
                                selected: _filterTags,
                                filter: true,
                                source: source,
                              );
                              if (mounted && result != null) {
                                setState(() => _filterTags = result);
                              }
                            },
                            child: Text(
                              '${tagCopy(context, 'filter')}${_filterTags.isEmpty ? '' : ' · ${_filterTags.length}'}',
                            ),
                          ),
                        if (_filterTags.isNotEmpty || _query.text.isNotEmpty)
                          StarBridgeActionButton(
                            kind: StarBridgeActionKind.quiet,
                            onActivate: (_) => _clearFilters(),
                            child: Text(tagCopy(context, 'clear')),
                          ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (wideFilters) ...[
                        SizedBox(
                          width: 290,
                          child: RoomFilterPanel(
                            key: const Key('rooms-persistent-filter'),
                            options: module.directory!.tagOptions,
                            selected: _filterTags,
                            onChanged: (value) =>
                                setState(() => _filterTags = value),
                          ),
                        ),
                        const SizedBox(width: 14),
                      ],
                      Expanded(
                        child: switch (module.state) {
                          RoomReadState.loading => Center(
                            child: Text(t('loading')),
                          ),
                          RoomReadState.signedOut =>
                            guideOnlineRequired(
                                  context,
                                  AppStrings.of(context)
                                      .text('navigation.rooms'),
                                ) ??
                                StarBridgePageState.signedOut(
                                  body: t('signedOutBody'),
                                  onAction: (_) => Actions.invoke(
                                    context,
                                    const OpenDestinationIntent(
                                      '/settings/account',
                                    ),
                                  ),
                                ),
                          RoomReadState.unavailable => Center(
                            child: Text(t('error.${module.failure}')),
                          ),
                          RoomReadState.ready => _workspace(
                            context,
                            current,
                            t,
                          ),
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
          final items = module.directory?.rooms.length ?? 0;
          return LoadingContentProbe(
            route: '/rooms',
            status: switch (module.state) {
              RoomReadState.loading => LoadingContentStatus.waiting,
              RoomReadState.ready =>
                items == 0
                    ? LoadingContentStatus.empty
                    : LoadingContentStatus.data,
              RoomReadState.signedOut => LoadingContentStatus.unavailable,
              RoomReadState.unavailable => LoadingContentStatus.unavailable,
            },
            items: items,
            child: content,
          );
        },
      );
    },
  );

  Widget _workspace(
    BuildContext context,
    bool current,
    String Function(String) t,
  ) {
    final module = widget.module;
    final rooms = module.directory!.rooms
        .where(
          (room) =>
              current || RoomTagCatalog.matches(room, _filterTags, _query.text),
        )
        .toList();
    if (rooms.isEmpty &&
        !current &&
        _filterTags.isEmpty &&
        _query.text.isEmpty &&
        GuideEmptyState.active(context)) {
      return KeyedSubtree(
        key: const Key('rooms-empty'),
        child: GuideEmptyState(
          'rooms',
          onPrimary:
              module.canCommand &&
                  (module.directory?.tagOptions.isNotEmpty ?? false)
              ? () => createRoomDialog(context, module)
              : null,
          onSecondary: () => module.refresh(foreground: true),
        ),
      );
    }
    if (rooms.isEmpty) {
      final filtered = _filterTags.isNotEmpty || _query.text.isNotEmpty;
      return StarBridgePageState.empty(
        key: const Key('rooms-empty'),
        title: filtered ? tagCopy(context, 'noMatches') : t('empty'),
        body: filtered ? null : t('emptyBody'),
        // 创建房间 stays in the page header; the card does not repeat it.
        secondaryLabel: filtered ? tagCopy(context, 'clear') : null,
        onSecondary: filtered ? (_) => _clearFilters() : null,
      );
    }
    if (!current) {
      return ListView.separated(
        key: const Key('rooms-directory'),
        controller: _listScroll,
        itemCount: rooms.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) => RoomDirectoryCard(
          room: rooms[index],
          serverTime: module.directory!.serverTime,
          selected: rooms[index].id == module.selectedRoomId,
          onSelect: module.writing
              ? null
              : () => module.select(rooms[index].id),
          onJoin:
              !module.canCommand ||
                  module.directory!.viewerPendingRoomIds?.contains(
                        rooms[index].id,
                      ) ==
                      true
              ? null
              : (source) {
                  module.select(rooms[index].id);
                  joinRoomDialog(
                    context,
                    module,
                    room: rooms[index],
                    source: source,
                  );
                },
          supportsCommands: module.supportsCommands,
        ),
      );
    }
    final members = RoomMembersPanel(
      key: ValueKey('members-${module.directory!.currentRoomId}'),
      room: module.selectedRoom!,
      serverTime: module.directory!.serverTime,
      onRemove: module.canManage
          ? (member, source) =>
                removeRoomMember(context, module, member, source: source)
          : null,
      onTransfer: module.canTransferHost
          ? (member, source) =>
                transferRoomHost(context, module, member, source: source)
          : null,
    );
    final chat = module.chat;
    if (chat == null || !chat.available) return members;
    final panel = RoomChatPanel(
      key: ValueKey('chat-${module.directory!.currentRoomId}'),
      module: chat,
      openCommunityInvite: widget.openCommunityInvite,
    );
    return RoomWorkspaceLayout(members: members, chat: panel);
  }

  void _clearFilters() => setState(() {
    _filterTags = {};
    _query.clear();
  });
}
