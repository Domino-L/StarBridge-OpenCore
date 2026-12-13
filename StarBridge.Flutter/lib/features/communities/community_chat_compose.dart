import 'package:flutter/widgets.dart';

import 'community_chat_features.dart';
import 'community_chat_marks.dart';
import 'community_chat_port.dart';
import 'community_chat_send_port.dart';
import 'community_workspace_port.dart';

/// What the composer is replying to. The label is display only and is never
/// sent; only the opaque message reference is.
final class CommunityChatReplyDraft {
  const CommunityChatReplyDraft(this.messageRef, this.author, this.excerpt);
  final String messageRef, author, excerpt;
}

/// One @ candidate. Deliberately only name, callsign and avatar: no online
/// state, last online time or location ever reaches the candidate list.
final class CommunityChatMentionCandidate {
  const CommunityChatMentionCandidate({
    required this.memberRef,
    required this.name,
    this.detail = '',
    this.hasAvatar = false,
  });
  factory CommunityChatMentionCandidate.fromMember(
    CommunityWorkspaceMember member,
  ) {
    final callsign = member.callsign.trim(), game = member.gameName.trim();
    return CommunityChatMentionCandidate(
      memberRef: member.memberRef,
      name: callsign.isNotEmpty ? callsign : game,
      detail: callsign.isNotEmpty && game.isNotEmpty && game != callsign
          ? game
          : '',
      hasAvatar: member.hasAvatar,
    );
  }

  /// Only the reference, display name, callsign/game name and whether an
  /// avatar exists; the avatar is loaded from the live member list by
  /// reference when drawn.
  final String memberRef, name, detail;
  final bool hasAvatar;
}

/// The "@query" being typed just before the caret, or null.
({int start, String query})? communityChatMentionQuery(TextEditingValue value) {
  final caret = value.selection.baseOffset;
  if (!value.selection.isCollapsed || caret < 1 || caret > value.text.length) {
    return null;
  }
  final before = value.text.substring(0, caret);
  final at = before.lastIndexOf('@');
  if (at < 0) return null;
  if (at > 0 && !RegExp(r'\s').hasMatch(before[at - 1])) return null;
  final query = before.substring(at + 1);
  if (query.length > 32 || RegExp(r'\s').hasMatch(query)) return null;
  return (start: at, query: query);
}

List<CommunityChatMentionCandidate> communityChatMatchingCandidates(
  Iterable<CommunityChatMentionCandidate> candidates,
  String query, {
  int limit = 6,
}) {
  final wanted = query.toLowerCase();
  final seen = <String>{};
  return [
    for (final candidate in candidates)
      if (candidate.name.isNotEmpty &&
          candidate.name.length < 63 &&
          seen.add(candidate.memberRef) &&
          (candidate.name.toLowerCase().contains(wanted) ||
              candidate.detail.toLowerCase().contains(wanted)))
        candidate,
  ].take(limit).toList(growable: false);
}

/// Mention and reply state for one conversation's composer (todo 60).
final class CommunityChatCompose {
  CommunityChatCompose({required this.onChanged});
  final VoidCallback onChanged;
  CommunityChatFeatures _features = CommunityChatFeatures.off;
  CommunityChatFeatures get features =>
      _rejected || _pending ? CommunityChatFeatures.off : _features;

  /// A read for this showing is still out: no actions, no new send keys.
  bool _pending = false;
  CommunityChatPort? _port;

  /// The Host refused the new send keys: off for this conversation until the
  /// next open asks again.
  bool _rejected = false;
  void featuresRejected() {
    _rejected = true;
    // Answers still in flight are older than the refusal: ignore them.
    _featureRead++;
    final port = _port;
    if (port is CommunityChatFeaturesPort) {
      (port as CommunityChatFeaturesPort).forgetChatFeatures();
    }
    _mentions = const [];
    _reply = null;
    onChanged();
  }

  List<CommunityChatMentionDraft> _mentions = const [];
  List<CommunityChatMentionDraft> get mentions => _mentions;
  CommunityChatReplyDraft? _reply;
  CommunityChatReplyDraft? get reply => features.replies ? _reply : null;
  String _text = '';
  int _featureRead = 0;

  /// Called on every open and every time the chat is shown again. Until
  /// this answer arrives the features read as off; every failure is off.
  /// Nothing is announced before the first await, so it is safe from a
  /// dependency change during build.
  Future<void> refreshFeatures(CommunityChatPort port) async {
    final read = ++_featureRead;
    _pending = true;
    _port = port;
    final next = await (port is CommunityChatFeaturesPort
        ? (port as CommunityChatFeaturesPort).readChatFeatures()
        : Future.value(CommunityChatFeatures.off));
    if (read != _featureRead) return;
    _pending = false;
    _rejected = false;
    _features = next;
    if (!next.mentions) _mentions = const [];
    if (!next.replies) _reply = null;
    onChanged();
  }

  /// Follows every composer edit; editing inside an inserted "@name" drops
  /// that mention while the typed text stays as it is.
  void textChanged(String text) {
    _mentions = communityChatMentionsAfterEdit(_text, text, _mentions);
    _text = text;
  }

  /// Replaces the typed "@query" with "@name " (or inserts it at the caret)
  /// and records the mention. Returns the new composer value for the field.
  TextEditingValue insertMention(
    TextEditingValue value,
    CommunityChatMentionCandidate candidate,
  ) {
    if (!features.mentions || _mentions.length >= 10) return value;
    final query = communityChatMentionQuery(value);
    final caret = value.selection.isValid
        ? value.selection.end.clamp(0, value.text.length)
        : value.text.length;
    var start = query?.start ?? caret;
    final end = query == null ? caret : value.selection.baseOffset;
    final label = '@${candidate.name}';
    var inserted = '$label ';
    if (query == null &&
        start > 0 &&
        !RegExp(r'\s').hasMatch(value.text[start - 1])) {
      inserted = ' $inserted';
      start++;
    }
    final from = query?.start ?? caret;
    final text = value.text.replaceRange(from, end, inserted);
    if (text.length > 1000) return value;
    textChanged(text);
    _mentions = List.unmodifiable([
      ..._mentions,
      CommunityChatMentionDraft(candidate.memberRef, start, label),
    ]);
    onChanged();
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + label.length + 1),
    );
  }

  void startReply(CommunityChatReplyDraft draft) {
    if (!features.replies) return;
    _reply = draft;
    onChanged();
  }

  void cancelReply() {
    if (_reply == null) return;
    _reply = null;
    onChanged();
  }

  /// The optional send keys, each only while its feature is on.
  ({List<CommunityChatMentionDraft> mentions, String? replyToMessageRef})
  extras() => (
    mentions: features.mentions ? _mentions : const [],
    replyToMessageRef: features.replies ? _reply?.messageRef : null,
  );

  /// A failed message moved back into the composer keeps its mentions.
  void restore(CommunityChatSendIntent intent) {
    _text = intent.text;
    _mentions = intent.mentions;
    _reply = null;
  }

  void clear() {
    _text = '';
    _mentions = const [];
    _reply = null;
  }
}

/// A short one-line excerpt for the reply strip, from the original text.
String communityChatExcerpt(CommunityChatMessage message) {
  final line = message.text.trim().split('\n').first;
  final chars = line.characters;
  return chars.length > 80 ? '${chars.take(80)}…' : line;
}
