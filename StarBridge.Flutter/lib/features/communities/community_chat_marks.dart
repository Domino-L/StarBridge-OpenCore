/// Chat @mentions and replies (todo 60). Every field here is optional on the
/// wire: a missing or malformed field reads as empty and never fails the
/// message that carries it.
library;

final _reference = RegExp(r'^[a-f0-9]{32}$');
final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

/// One received mention: a position in the message text, never a rewrite.
final class CommunityChatMention {
  const CommunityChatMention(
    this.memberRef,
    this.start,
    this.length, {
    this.isSelf = false,
  });
  final String memberRef;
  final int start, length;
  final bool isSelf;
}

/// The reply snapshot a message carries. [messageRef] is present only when
/// jumping to the original is allowed; [senderRef] only when the original
/// author may be named.
final class CommunityChatReplyTo {
  const CommunityChatReplyTo({
    required this.excerpt,
    required this.available,
    this.messageRef,
    this.senderRef,
    this.isSelf = false,
  });
  final String? messageRef, senderRef;
  final String excerpt;
  final bool available, isSelf;
}

/// True when [start, start + length) is an "@…" range of [text] that does not
/// cut a surrogate pair (the Host applies the same check).
bool communityChatMentionRange(String text, int start, int length) {
  if (start < 0 || length < 2 || length > 64 || start > text.length - length) {
    return false;
  }
  if (text.codeUnitAt(start) != 0x40) return false;
  final end = start + length;
  if (end < text.length) {
    final next = text.codeUnitAt(end);
    if (next >= 0xDC00 && next <= 0xDFFF) return false;
  }
  return true;
}

List<CommunityChatMention> parseCommunityChatMentions(
  Object? raw,
  String text,
) {
  if (raw is! List) return const [];
  final result = <CommunityChatMention>[];
  for (final item in raw.take(10)) {
    if (item is! Map) continue;
    final ref = item['memberRef'], start = item['start'];
    final length = item['length'], self = item['isSelf'];
    if (ref is! String ||
        !_reference.hasMatch(ref) ||
        start is! int ||
        length is! int ||
        !communityChatMentionRange(text, start, length)) {
      continue;
    }
    if (result.any(
      (m) => start < m.start + m.length && m.start < start + length,
    )) {
      continue;
    }
    result.add(CommunityChatMention(ref, start, length, isSelf: self == true));
  }
  result.sort((a, b) => a.start.compareTo(b.start));
  return List.unmodifiable(result);
}

CommunityChatReplyTo? parseCommunityChatReplyTo(Object? raw) {
  if (raw is! Map) return null;
  final excerpt = raw['excerpt'], available = raw['available'];
  if (excerpt is! String || excerpt.length > 320 || available is! bool) {
    return null;
  }
  String? reference(String key) {
    final value = raw[key];
    return value is String && _reference.hasMatch(value) ? value : null;
  }

  return CommunityChatReplyTo(
    excerpt: excerpt.replaceAll(_controls, ''),
    available: available,
    messageRef: reference('messageRef'),
    senderRef: reference('senderRef'),
    isSelf: raw['isSelf'] == true,
  );
}

/// A mention being composed: [label] is the exact "@name" that was inserted.
final class CommunityChatMentionDraft {
  const CommunityChatMentionDraft(this.memberRef, this.start, this.label);
  final String memberRef, label;
  final int start;
  int get length => label.length;
  CommunityChatMentionDraft moved(int offset) =>
      CommunityChatMentionDraft(memberRef, start + offset, label);
  Map<String, Object?> toPayload() => {
    'memberRef': memberRef,
    'start': start,
    'length': length,
  };
}

/// Positions on exactly the text that is sent: the composer's text after the
/// send path's existing `trim()`. A mention whose range no longer reads its
/// inserted "@name" there is dropped; the text itself is never changed.
List<CommunityChatMentionDraft> communityChatMentionsForSentText(
  String draft,
  Iterable<CommunityChatMentionDraft> mentions,
) {
  final sent = draft.trim();
  final lead = draft.length - draft.trimLeft().length;
  final result = <CommunityChatMentionDraft>[];
  final sorted = mentions.toList()..sort((a, b) => a.start.compareTo(b.start));
  var end = 0;
  for (final mention in sorted) {
    final moved = mention.moved(-lead);
    if (result.length >= 10 ||
        !_reference.hasMatch(moved.memberRef) ||
        moved.start < end ||
        !communityChatMentionRange(sent, moved.start, moved.length) ||
        sent.substring(moved.start, moved.start + moved.length) !=
            moved.label) {
      continue;
    }
    result.add(moved);
    end = moved.start + moved.length;
  }
  return List.unmodifiable(result);
}

/// Keeps composed mention ranges in step with an edit from [before] to
/// [after]: ranges wholly before or after the change stay (shifted), any range
/// the change touches is dropped. The typed text always stays.
List<CommunityChatMentionDraft> communityChatMentionsAfterEdit(
  String before,
  String after,
  List<CommunityChatMentionDraft> mentions,
) {
  if (before == after || mentions.isEmpty) return mentions;
  var prefix = 0;
  final shortest = before.length < after.length ? before.length : after.length;
  while (prefix < shortest &&
      before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
    prefix++;
  }
  var suffix = 0;
  while (suffix < shortest - prefix &&
      before.codeUnitAt(before.length - 1 - suffix) ==
          after.codeUnitAt(after.length - 1 - suffix)) {
    suffix++;
  }
  final changedEnd = before.length - suffix;
  final delta = after.length - before.length;
  final result = <CommunityChatMentionDraft>[];
  for (final mention in mentions) {
    if (mention.start + mention.length <= prefix) {
      result.add(mention);
    } else if (mention.start >= changedEnd) {
      result.add(mention.moved(delta));
    }
    // Anything else was edited inside: that mention is dropped.
  }
  return List.unmodifiable(
    result.where(
      (m) =>
          m.start >= 0 &&
          m.start + m.length <= after.length &&
          after.substring(m.start, m.start + m.length) == m.label,
    ),
  );
}
