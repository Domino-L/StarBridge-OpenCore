import 'dart:convert';
import 'dart:math';

import 'conversation_drafts.dart';

/// Original id, editing revision and reply/order binding travel together.
final class DraftSubmission {
  DraftSubmission(this.id, this.key, this.value, {this.binding = const {}});
  final String id, key;
  final ConversationDraft value;
  final ConversationDraft binding;
  bool takesEdit(ConversationDraft editing) =>
      binding['takeEdit'] == true &&
      value['revision'] != null &&
      editing['revision'] == value['revision'];
  Map<String, Object?> get json => {
    'id': id,
    'key': key,
    'value': value,
    'binding': binding,
  };
  factory DraftSubmission.fromJson(Map value) => DraftSubmission(
    value['id'] as String,
    value['key'] as String,
    Map<String, Object?>.from(value['value'] as Map),
    binding: Map<String, Object?>.from(value['binding'] as Map? ?? {}),
  );
}

abstract interface class SubmissionDrafts {
  Future<void> beginSubmission(DraftSubmission token);
  Future<bool> confirmSubmission(DraftSubmission token);
  Future<void> discardSubmission(DraftSubmission token);
}

/// Local adapters can use the same layout. Window clients execute these two
/// transactions atomically in the primary engine instead of read/clear RPCs.
extension DraftSubmissions on ConversationDrafts {
  Future<List<DraftSubmission>> pendingSubmissions(String key) async {
    final values = await read('pending:$key');
    return values.values
        .whereType<Map>()
        .map(DraftSubmission.fromJson)
        .toList();
  }

  Future<void> begin(DraftSubmission token) async {
    if (this is SubmissionDrafts) {
      return (this as SubmissionDrafts).beginSubmission(token);
    }
    final pending = await read('pending:${token.key}');
    write('pending:${token.key}', {...pending, token.id: token.json});
    if (token.binding['takeEdit'] == true &&
        token.takesEdit(await read(token.key))) {
      write(token.key, {});
    }
    await flush();
  }

  Future<bool> confirm(DraftSubmission token) async {
    if (this is SubmissionDrafts) {
      return (this as SubmissionDrafts).confirmSubmission(token);
    }
    final pending = await read('pending:${token.key}');
    if (!pending.containsKey(token.id)) return false;
    pending.remove(token.id);
    write('pending:${token.key}', pending);
    final editing = await read(token.key);
    final matches = jsonEncode(editing) == jsonEncode(token.value);
    if (matches) write(token.key, {});
    await flush();
    return matches;
  }

  Future<void> discard(DraftSubmission token) async {
    if (this is SubmissionDrafts) {
      return (this as SubmissionDrafts).discardSubmission(token);
    }
    final pending = (await read('pending:${token.key}'))..remove(token.id);
    write('pending:${token.key}', pending);
    await flush();
  }
}

String newDraftRevision() => newDraftMessageId();
String newDraftMessageId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}
