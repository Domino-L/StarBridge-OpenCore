import 'dart:async';

import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import '../../shared/discarded_async_result.dart';
import 'direct_message_draft.dart';
import 'direct_message_send_queue.dart';
import 'direct_messages_contract.dart';

String directDraftKey(Conversation row) =>
    'dm:${row.conversationKey ?? row.ref}';

Future<void> submitDirectDraft(
  DirectMessageSendQueue outbox,
  Conversation target,
  DirectMessageDraft draft, {
  String? replyToMessageId,
}) async {
  final snapshot = draft.snapshot;
  final existing = outbox
      .forConversation(target)
      .where(
        (message) =>
            message.submission?.value['revision'] == snapshot['revision'],
      )
      .firstOrNull;
  if (existing != null) {
    outbox.retry(existing.id);
    return;
  }
  final text = draft.text.trim(), order = draft.order;
  final tradeReply = snapshot['tradeReply'] as String?;
  final message = outbox.enqueue(
    target,
    text,
    replyToMessageId: order != null ? null : tradeReply ?? replyToMessageId,
    order: order,
    tradeReply: tradeReply != null,
    accepted: () => draft.accepted(snapshot['revision']),
    created: (message) => message.submission = DraftSubmission(
      message.id,
      directDraftKey(target),
      snapshot,
      binding: {'replyToMessageId': message.replyToMessageId},
    ),
  );
  await message.acceptance;
}

Future<void> restoreDirectDraft(
  ConversationDrafts drafts,
  Conversation row,
  DirectMessageDraft draft,
  bool Function() current, {
  DirectMessageSendQueue? outbox,
}) async {
  final mutation = draft.mutation;
  try {
    final value = await drafts.read(directDraftKey(row));
    if (current() && mutation == draft.mutation) {
      draft.restore(value);
      if (value.isNotEmpty && value['revision'] == null) {
        drafts.write(directDraftKey(row), draft.snapshot);
      }
    }
    if (outbox != null) {
      for (final token in await drafts.pendingSubmissions(
        directDraftKey(row),
      )) {
        if (!current()) return;
        outbox.restore(row, token);
      }
    }
  } on DiscardedAsyncResult {
    rethrow;
  } catch (_) {
    /* A local read failure never writes an empty replacement. */
  }
}

Future<void>? prepareDirectDraft(
  ConversationDrafts? drafts,
  DirectOutgoing message,
) {
  if (drafts != null && message.submission != null) {
    return drafts.begin(message.submission!);
  }
  return null;
}

void confirmDirectDraft(
  ConversationDrafts? drafts,
  DirectOutgoing message, {
  DirectMessageDraft? draft,
  Conversation? selected,
}) {
  if (drafts == null || message.state != DirectOutgoingState.confirmed) return;
  final token = message.submission;
  if (selected != null &&
      message.belongsTo(selected) &&
      draft != null &&
      draft.snapshot['revision'] == token?.value['revision']) {
    draft.clear();
  }
  if (token != null) {
    unawaited(drafts.confirm(token).catchError((Object _) => false));
  }
}
