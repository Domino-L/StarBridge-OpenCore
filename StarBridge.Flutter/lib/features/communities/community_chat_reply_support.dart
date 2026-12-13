import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/chat_reply_widgets.dart';
import 'community_author_projection_port.dart';
import 'community_avatar_cache.dart';
import 'community_workspace_port.dart';
import 'community_chat_compose.dart';
import 'community_chat_controller.dart';
import 'community_chat_port.dart';
import 'community_image_decoder.dart';
import 'community_workspace_image.dart';

/// Todo 60 presentation for one message tile; every null leaves that part out.
final class CommunityChatTileActions {
  const CommunityChatTileActions({
    this.replyAuthor,
    this.onOpenReply,
    this.onReply,
    this.onMention,
    this.highlighted = false,
  });
  static const none = CommunityChatTileActions();
  final String? replyAuthor;
  final VoidCallback? onOpenReply, onReply, onMention;
  final bool highlighted;
}

/// Reply and mention wiring for the organization chat panel (todo 60). The
/// main fleet (an author-projection port) never gets @ mentions.
final class CommunityChatReplySupport {
  CommunityChatReplySupport(
    this.model,
    this.text,
    this.keys,
    this.scroll,
    this.source,
    this.onChanged,
  );
  final CommunityChatController Function() model;
  final TextEditingController text;
  final Map<String, GlobalKey> keys;
  final ScrollController scroll;

  /// The panel's port, avatar cache, target and member list (null: main fleet).
  final (
    CommunityChatPort,
    CommunityAvatarCache?,
    String,
    List<CommunityWorkspaceMember> Function()?,
  )
  Function()
  source;
  final VoidCallback onChanged;

  /// Name, callsign and avatar only; never online state or location.
  List<CommunityChatMentionCandidate> candidates() => [
    for (final member
        in source().$4?.call() ?? const <CommunityWorkspaceMember>[])
      if (!member.isSelf) CommunityChatMentionCandidate.fromMember(member),
  ];

  /// The avatar cache needs the member row; it is looked up by reference in
  /// the live list here and never kept on the candidate.
  Future<Uint8List?> avatarOf(CommunityChatMentionCandidate candidate) {
    final (port, avatars, target, members) = source();
    final member = !candidate.hasAvatar
        ? null
        : (members?.call() ?? const <CommunityWorkspaceMember>[])
              .where((m) => m.memberRef == candidate.memberRef)
              .firstOrNull;
    return port is CommunityWorkspacePort && avatars != null && member != null
        ? avatars.member(port as CommunityWorkspacePort, target, member)
        : Future.value();
  }

  /// The hover "@" uses the same roster candidate as the @ list, or none.
  CommunityChatMentionCandidate? _rosterCandidate(String memberRef) =>
      candidates().where((c) => c.memberRef == memberRef).firstOrNull;

  String? _highlighted;
  Timer? _timer;

  bool _mentionsHere(CommunityChatController chat) =>
      chat.compose.features.mentions &&
      chat.port is! CommunityAuthorProjectionPort;

  /// The original author's display name, or null for the neutral label.
  String? authorOf(CommunityChatController chat, String? senderRef) {
    if (senderRef == null) return null;
    for (final message in chat.messages.reversed) {
      if (message.senderRef != senderRef) continue;
      final name = chat.presentAuthor(message).callsign.trim();
      if (name.isNotEmpty) return name;
    }
    if (chat.port is CommunityAuthorProjectionPort) return null;
    for (final candidate in candidates()) {
      if (candidate.memberRef == senderRef) return candidate.name;
    }
    return null;
  }

  CommunityChatTileActions actionsFor(
    BuildContext context,
    CommunityChatMessage shown,
  ) {
    final chat = model();
    final features = chat.compose.features;
    final reply = shown.replyTo;
    final target = reply?.messageRef;
    final writable = chat.canSend && !chat.invalidated;
    final name = shown.callsign.trim();
    final roster = _mentionsHere(chat) && writable && !shown.isSelf
        ? _rosterCandidate(shown.senderRef)
        : null;
    return CommunityChatTileActions(
      replyAuthor: reply == null ? null : authorOf(chat, reply.senderRef),
      onOpenReply:
          target != null && chat.messages.any((m) => m.messageRef == target)
          ? () => jump(context, target)
          : null,
      onReply: features.replies && writable
          ? () => chat.compose.startReply(
              CommunityChatReplyDraft(
                shown.messageRef,
                shown.isSelf
                    ? chatReplyText(context, 'self')
                    : name.isEmpty
                    ? chatReplyText(context, 'member')
                    : name,
                communityChatExcerpt(shown),
              ),
            )
          : null,
      onMention: roster == null ? null : () => _mention(chat, roster),
      highlighted: _highlighted == shown.messageRef,
    );
  }

  void _mention(
    CommunityChatController chat,
    CommunityChatMentionCandidate candidate,
  ) {
    final next = chat.compose.insertMention(text.value, candidate);
    if (next == text.value) return;
    text.value = next;
    chat.updateDraft(next.text);
  }

  /// Scrolls to a loaded original and marks it for two seconds. Reduced
  /// motion jumps without animating.
  void jump(BuildContext context, String messageRef) {
    final chat = model();
    final index = chat.messages.indexWhere((m) => m.messageRef == messageRef);
    if (index < 0) return;
    final reduce =
        InteractionScope.maybeOf(context)?.reduceMotion ??
        MediaQuery.maybeDisableAnimationsOf(context) ??
        false;
    void reveal() {
      final target = keys[messageRef]?.currentContext;
      if (target == null || !target.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.3,
          duration: reduce ? Duration.zero : const Duration(milliseconds: 200),
        ),
      );
    }

    if (keys[messageRef]?.currentContext == null && scroll.hasClients) {
      final count = max(1, chat.messages.length - 1);
      scroll.jumpTo(scroll.position.maxScrollExtent * index / count);
      WidgetsBinding.instance.addPostFrameCallback((_) => reveal());
    } else {
      reveal();
    }
    _highlighted = messageRef;
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 2), () {
      _highlighted = null;
      onChanged();
    });
    onChanged();
  }

  void dispose() => _timer?.cancel();
}

/// Above the composer: the dismissible reply strip and, while "@…" is being
/// typed in an organization chat, the matching members.
class CommunityChatComposeExtras extends StatefulWidget {
  const CommunityChatComposeExtras({
    required this.model,
    required this.support,
    super.key,
  });
  final CommunityChatController model;
  final CommunityChatReplySupport support;
  TextEditingController get text => support.text;

  @override
  State<CommunityChatComposeExtras> createState() =>
      _CommunityChatComposeExtrasState();
}

class _CommunityChatComposeExtrasState
    extends State<CommunityChatComposeExtras> {
  final _avatars = <String, Future<Uint8List?>>{};
  @override
  void initState() {
    super.initState();
    widget.text.addListener(_typed);
  }

  @override
  void didUpdateWidget(covariant CommunityChatComposeExtras oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      oldWidget.text.removeListener(_typed);
      widget.text.addListener(_typed);
    }
  }

  @override
  void dispose() {
    widget.text.removeListener(_typed);
    super.dispose();
  }

  void _typed() {
    if (mounted) setState(() {});
  }

  void _choose(CommunityChatMentionCandidate candidate) {
    final model = widget.model;
    final next = model.compose.insertMention(widget.text.value, candidate);
    if (next == widget.text.value) return;
    widget.text.value = next;
    model.updateDraft(next.text);
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    final reply = model.compose.reply;
    final query =
        model.compose.features.mentions &&
            model.port is! CommunityAuthorProjectionPort
        ? communityChatMentionQuery(widget.text.value)
        : null;
    final matches = query == null
        ? const <CommunityChatMentionCandidate>[]
        : communityChatMatchingCandidates(
            widget.support.candidates(),
            query.query,
          );
    if (reply == null && matches.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (matches.isNotEmpty)
          Semantics(
            label: chatReplyText(context, 'candidates'),
            container: true,
            child: Column(
              key: const ValueKey('community-chat-mention-candidates'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final candidate in matches) _candidate(context, candidate),
              ],
            ),
          ),
        if (reply != null)
          ChatReplyStrip(
            author: reply.author,
            excerpt: reply.excerpt,
            onCancel: model.compose.cancelReply,
          ),
      ],
    );
  }

  Widget _candidate(
    BuildContext context,
    CommunityChatMentionCandidate candidate,
  ) {
    final load = widget.support.avatarOf;
    final tokens = context.tokens;
    Widget image(Uint8List? bytes) => SizedBox.square(
      dimension: 24,
      child: CommunityWorkspaceImage(
        bytes: bytes,
        icon: StandardIconSemantic.person,
        maxWidth: 48,
        decoder: decodeCommunityImage,
      ),
    );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: StarBridgeActionButton(
        controlKey: ValueKey(('community-chat-mention', candidate.memberRef)),
        kind: StarBridgeActionKind.quiet,
        onActivate: (_) => _choose(candidate),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            FutureBuilder<Uint8List?>(
              future: _avatars.putIfAbsent(
                candidate.memberRef,
                () => load(candidate),
              ),
              builder: (_, snapshot) => image(snapshot.data),
            ),
            const SizedBox(width: 8),
            Text(candidate.name),
            if (candidate.detail.isNotEmpty) ...[
              const SizedBox(width: 6),
              Text(
                candidate.detail,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
