import '../common/chat_receipt_scope.dart';
import 'dart:async';

import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import '../../shared/draft_save_notice.dart';
import '../../shared/composer_draft_binding.dart';

import 'message_groups.dart';
import 'group_draft_leave.dart';
import '../../design_system/interaction/starbridge_dialog.dart';

import '../../shared/auxiliary_window_memory.dart';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import 'package:flutter/services.dart';

import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../party_rooms/room_chat_composer.dart';
import 'bridge_social_spaces.dart';
import 'lobby/space_room_dialog.dart';
import 'social_space_controls.dart';
import 'social_space_dialogs.dart';
import 'social_space_message_list.dart';
import '../common/chat_reply_widgets.dart';
import 'social_spaces_controller.dart';

/// A group or room chat: header actions, history, composer. Shared by the
/// rooms page and (C7) the messages page, where ordinary groups now live.
class SpaceConversation extends StatefulWidget {
  const SpaceConversation({
    required this.model,
    required this.space,
    required this.showBack,
    super.key,
  });

  final SocialSpacesController model;
  final SocialSpace space;
  final bool showBack;

  @override
  State<SpaceConversation> createState() => _SpaceConversationState();
}

class _SpaceConversationState extends State<SpaceConversation> {
  late final _savedDraft = ComposerDraftBinding(
    _draft,
    extras: () => {
      if (_replyTo != null)
        'reply': {
          'id': _replyTo!.id,
          'sequence': _replyTo!.sequence,
          'body': _replyTo!.body,
          'createdAt': _replyTo!.createdAt.toIso8601String(),
          'senderName': _replyTo!.senderName,
          'senderRef': _replyTo!.senderRef,
          'isSelf': _replyTo!.isSelf,
        },
    },
    restore: (value) => _replyTo = value['reply'] is Map
        ? SocialSpaceMessage.fromJson(value['reply'] as Map)
        : null,
    changed: () {
      if (mounted) setState(() {});
    },
  );
  final _draft = TextEditingController();
  SocialSpaceMessage? _replyTo;
  AuxiliaryWindowMemory? _memory;
  MessageGroups? _groups;
  StarBridgeDialogRoute<bool>? _leaveRoute;
  Future<bool> _confirmLeave() async {
    if (!mounted || _leaveRoute != null) return false;
    if (_savedDraft.enabled) {
      final ref = widget.space.ref;
      try {
        await Future.wait([
          for (final entry in widget.model.outgoing) ?entry.acceptance,
        ]);
        if (!mounted || widget.space.ref != ref || widget.model.saving) {
          return false;
        }
        await _savedDraft.flush();
        return mounted && widget.space.ref == ref;
      } catch (_) {
        return false;
      }
    }
    if (_draft.text.isEmpty && _replyTo == null) {
      return true;
    }
    final ref = widget.space.ref;
    final draft = _draft.text, reply = _replyTo;
    bool current() =>
        mounted &&
        widget.space.ref == ref &&
        _draft.text == draft &&
        _replyTo == reply;
    try {
      return await confirmGroupDraftLeave(
            context,
            current: current,
            onRouteCreated: (route) => _leaveRoute = route,
          ) &&
          current();
    } finally {
      _leaveRoute = null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindDrafts();
    final groups = MessageGroupsScope.maybeOf(context);
    if (!identical(groups, _groups)) {
      if (_groups?.confirmLeave == _confirmLeave) _groups?.confirmLeave = null;
      _groups = groups;
      groups?.confirmLeave = _confirmLeave;
    }
    final memory = AuxiliaryWindowScope.maybeOf(context);
    if (identical(memory, _memory)) return;
    _memory?.remove(this);
    _memory = memory;
    memory?.readers[this] = _savedDraft.capture;
    memory?.blockers[this] = () =>
        (_savedDraft.enabled && !_savedDraft.loaded) ||
        (!_savedDraft.enabled &&
            (_draft.text.isNotEmpty || _replyTo != null)) ||
        (_savedDraft.enabled
            ? widget.model.saving
            : widget.model.outgoing.isNotEmpty);
  }

  @override
  void didUpdateWidget(SpaceConversation oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reply belongs to the space it was picked in.
    if (oldWidget.space.ref.key != widget.space.ref.key) _replyTo = null;
    _bindDrafts();
  }

  @override
  void dispose() {
    retireStarBridgeDialog(_leaveRoute);
    if (_groups?.confirmLeave == _confirmLeave) _groups?.confirmLeave = null;
    _memory?.remove(this);
    _savedDraft.dispose();
    _draft.dispose();
    super.dispose();
  }

  ConversationDrafts? _drafts;
  Object? _binding;
  void _bindDrafts() {
    final drafts = ConversationDraftScope.maybeOf(context);
    final binding = (widget.model, widget.space.ref, drafts);
    if (_binding == binding) return;
    _binding = binding;
    _drafts = drafts;
    _savedDraft.bind(drafts, 'group:${widget.space.ref.key}');
    if (drafts != null) {
      unawaited(
        widget.model.restorePending(
          drafts,
          () => mounted && _binding == binding,
        ),
      );
    }
  }

  void _send() {
    final value = _draft.text.trim();
    if (value.isEmpty ||
        value.length > 1000 ||
        widget.model.selected?.ref != widget.space.ref) {
      return;
    }
    // The revision is already random and shared by windows editing this
    // snapshot. Two submissions of it must address the same Core message.
    _savedDraft.save();
    final snapshot = _savedDraft.snapshot;
    final revision = snapshot['revision'] as String;
    final token = DraftSubmission(
      'sb-space-$revision',
      'group:${widget.space.ref.key}',
      snapshot,
      binding: const {'takeEdit': true},
    );
    if (widget.model.send(value, draft: token, drafts: _drafts)) {
      _savedDraft.clearSubmitted(token);
    }
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final room = widget.space;
    final usable = model.usable;
    final names = {
      for (final member in model.members) ?member.memberRef: member.name,
    };
    final messages = model.messages;
    final outgoing = model.outgoing;
    final expiry = room.expiresAt?.toLocal();
    final dates = MaterialLocalizations.of(context);
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (widget.showBack) ...[
                SpaceAction(id: 'back', action: model.unselect),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  room.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          if (room.description.isNotEmpty)
            StarBridgeExpandableText(
              room.description,
              collapsedLines: 2,
              // Leave room for the history and composer in this bounded pane.
              maxExpandedHeight: MediaQuery.sizeOf(context).height * .25,
            ),
          if (expiry != null)
            Text(
              spaceText(context, 'expires').replaceFirst(
                '{date}',
                '${dates.formatShortDate(expiry)} '
                    '${dates.formatTimeOfDay(TimeOfDay.fromDateTime(expiry))}',
              ),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              SpaceAction(
                id: 'members',
                action: !usable ? null : () => showSpaceMembers(context, model),
              ),
              if (model.isOwner) ...[
                SpaceAction(
                  id: 'invite',
                  action: !usable
                      ? null
                      : () => showSpaceCandidates(context, model),
                ),
                SpaceAction(
                  id: 'settings',
                  action: !usable
                      ? null
                      // D435: a party room edits in the old room dialog.
                      : room.ref.kind == SocialSpaceKind.party
                      ? () =>
                            showSpaceRoomDialog(context, model, existing: room)
                      : () => showSpaceSettings(context, model, existing: room),
                ),
                if (room.ref.kind == SocialSpaceKind.party &&
                    room.joinMode == 'APPROVAL') ...[
                  SpaceAction(
                    id: 'applications',
                    action: !usable
                        ? null
                        : () => showSpaceApplications(context, model),
                  ),
                  SpaceAction(
                    id: 'copyCode',
                    action: !usable ? null : _copyCode,
                  ),
                ],
                SpaceAction(
                  id: 'closeSpace',
                  action: !usable
                      ? null
                      : () => showSpaceLifecycle(context, model, 'close'),
                ),
              ],
              SpaceAction(
                id: 'leave',
                action: !usable
                    ? null
                    : () => showSpaceLifecycle(context, model, 'leave'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (model.hasOlder)
                SpaceAction(
                  id: 'older',
                  action: model.reading
                      ? null
                      : () => model.refreshHistory(older: true),
                ),
              const Spacer(),
              SpaceAction(
                id: 'markRead',
                action: usable && model.unreadShown && !model.marking
                    ? () => model.markRead(
                        localOnly: !ChatReceiptScope.allows(context),
                      )
                    : null,
              ),
            ],
          ),
          if (model.reading) const LinearProgressIndicator(),
          if (model.chatError case final error?) SpaceNotice(error),
          Expanded(
            child: messages.isEmpty && outgoing.isEmpty
                ? Center(
                    child: Text(
                      spaceText(
                        context,
                        model.reading ? 'loading' : 'chatEmpty',
                      ),
                    ),
                  )
                : SocialSpaceMessageList(
                    spaceKey: room.ref.key,
                    messages: messages,
                    outgoing: outgoing,
                    onRetry: usable && model.hasHistory
                        ? model.retrySend
                        : null,
                    names: names,
                    avatars: {
                      for (final member in model.members)
                        ?member.memberRef: member.avatar,
                    },
                    selfAvatar: _selfAvatar(model),
                    lastRead: model.displayedRead,
                    onReply: usable && model.hasHistory
                        ? (message) {
                            setState(() => _replyTo = message);
                            _savedDraft.save();
                          }
                        : null,
                  ),
          ),
          if (_replyTo case final reply?)
            ChatReplyStrip(
              author: spaceSenderName(context, reply, names),
              excerpt: reply.body,
              onCancel: () {
                setState(() => _replyTo = null);
                _savedDraft.save();
              },
            ),
          DraftSaveNotice('group:${widget.space.ref.key}'),
          RoomChatComposer(
            onUserFocus: () {
              if (model.selected?.ref != room.ref || !model.hasHistory) {
                return;
              }
              unawaited(
                model.markRead(localOnly: !ChatReceiptScope.allows(context)),
              );
            },
            controller: _draft,
            maxLength: 1000,
            onChanged: (_) {
              setState(() {
                if (_draft.text.isEmpty) _replyTo = null;
              });
              _savedDraft.save();
            },
            enabled: usable && model.hasHistory,
            inputKey: const Key('social-spaces-draft'),
            sendKey: const Key('social-spaces-send'),
            onSend:
                !usable ||
                    !model.hasHistory ||
                    _draft.text.trim().isEmpty ||
                    _draft.text.trim().length > 1000
                ? null
                : _send,
          ),
        ],
      ),
    );
  }

  static String? _selfAvatar(SocialSpacesController model) {
    for (final member in model.members) {
      if (member.isSelf) return member.avatar;
    }
    return null;
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.space.ref.key));
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(spaceText(context, 'copied'))));
    }
  }
}
