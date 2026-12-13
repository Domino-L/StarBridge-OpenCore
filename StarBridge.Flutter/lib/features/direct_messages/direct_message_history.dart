import '../../shared/discarded_async_result.dart';

import 'package:flutter/foundation.dart';

import 'direct_messages_contract.dart';
import 'direct_message_receive_polling.dart' show DirectMessageReceiveResult;
import 'direct_message_send_queue.dart';
import 'direct_message_selected_row.dart';

/// Conversation state, account access and the history read. A separate
/// library instead of a `part` (architecture gate); the module supplies the
/// members declared here.
mixin DirectMessageHistoryLoading on ChangeNotifier {
  DirectMessagesPort get port;
  DirectMessageSendQueue get outbox;
  @protected
  void resetReadCursor();
  @protected
  void discardReadContext({String? failure});
  Future<DirectMessageReceiveResult> receive({
    bool directoryOnly = false,
    bool freshDirectory = false,
  });

  @protected
  int readEpoch = 0;
  @protected
  bool isDisposed = false;
  bool busy = false, hasOlder = false, hasNewer = false, canSend = false;
  String? error, readError, historySyncError;
  String state = 'none';
  List<Conversation> rows = [];
  List<DirectMessage> messages = [];
  Conversation? selected;

  /// Same-account refusal keeps rows, history, drafts and the outbox;
  /// sign-out clears them (0.7.4 TODO 29 step 2b).
  @protected
  ({String? ref, bool couldSend})? refusal;
  bool get identityRefused => refusal != null;
  @protected
  bool isSignedOut = false;
  bool _authorizationExpired = false;
  bool get authorizationExpired => _authorizationExpired;

  Future<void> retryIdentity() async {
    await receive(directoryOnly: true, freshDirectory: true);
  }

  /// R1 P1-1: an expired projection cannot prove whose content is on screen
  /// (the Host publishes a new generation for it, and it may arrive before
  /// account.changed), so it clears. Only the bridge's same-account 401
  /// keeps content (identityRefused).
  void updateAccountAccess({
    required bool signedOut,
    required bool authorizationExpired,
  }) {
    if (isDisposed) return;
    final signedOutChanged = isSignedOut != signedOut;
    final expiredChanged = this.authorizationExpired != authorizationExpired;
    if (!signedOutChanged && !expiredChanged) return;
    isSignedOut = signedOut;
    _authorizationExpired = authorizationExpired;
    if (signedOut || authorizationExpired) {
      discardReadContext(failure: 'identity_unavailable');
    } else {
      notifyListeners();
    }
  }

  @protected
  void recoverIdentity({bool historyConfirmed = false}) {
    final kept = refusal;
    if (kept == null || authorizationExpired) return;
    refusal = null;
    error = null;
    if (!historyConfirmed && kept.ref == selected?.ref) {
      canSend = kept.couldSend;
    }
    outbox.resume();
  }

  @protected
  String failureCode(Object e) =>
      e is DirectReadFailure ? e.code : 'unavailable';

  @protected
  Future<DirectMessageReceiveResult> loadHistory({
    bool older = false,
    bool newer = false,
    bool quiet = false,
    bool recoverTarget = true,
  }) async {
    if (isDisposed ||
        isSignedOut ||
        authorizationExpired ||
        busy ||
        selected == null ||
        (older && !hasOlder)) {
      return DirectMessageReceiveResult.failed;
    }
    final target = selected!;
    final epoch = quiet ? readEpoch : ++readEpoch;
    var result = DirectMessageReceiveResult.failed;
    final before = older && messages.isNotEmpty ? messages.first.sequence : 0;
    final after = newer && messages.isNotEmpty ? messages.last.sequence : 0;
    if (!quiet) {
      busy = true;
      if (!identityRefused) error = null;
      readError = null;
      resetReadCursor();
      notifyListeners();
    }
    try {
      final page = await port.history(target.ref, before: before, after: after);
      if (isDisposed || epoch != readEpoch) {
        return DirectMessageReceiveResult.invalidated;
      }
      final merged = _mergeDirectMessageHistory(
        page,
        messages,
        ref: target.ref,
        before: before,
        after: after,
      );
      messages = merged.messages;
      final latest = messages.lastOrNull;
      if (latest != null) {
        Conversation advance(Conversation row) =>
            advanceConversationFromHistory(row, target.ref, latest);
        rows = List.unmodifiable(rows.map(advance));
        selected = advance(selected!);
      }
      if (!identityRefused) error = null;
      if (!older) historySyncError = null;
      if (after == 0) hasOlder = page.hasOlder;
      if (merged.trimmed && after > 0) hasOlder = true;
      hasNewer = page.latest > (messages.lastOrNull?.sequence ?? 0);
      state = page.state;
      canSend =
          page.canSend &&
          const {
            'none',
            'friend',
            'accepted',
            'request_incoming',
            'request_outgoing',
          }.contains(state);
      // History now carries these sends: drop their local copies (A2).
      outbox.reconcile(messages);
      recoverIdentity(historyConfirmed: true);
      result = DirectMessageReceiveResult.changed;
    } on DiscardedAsyncResult {
      if (!quiet && !isDisposed && epoch == readEpoch) busy = false;
      return DirectMessageReceiveResult.invalidated;
    } on DirectReadSuperseded {
      result = DirectMessageReceiveResult.skipped;
    } catch (e) {
      if (!isDisposed && epoch == readEpoch) {
        final failure = failureCode(e);
        if (failure == 'identity_unavailable') {
          discardReadContext(failure: 'identity_unavailable');
          return DirectMessageReceiveResult.invalidated;
        }
        // Capabilities expire independently of the conversation. Reacquire only
        // a unique, Host-issued target with the same scoped identity, and retry
        // the read once without carrying cursors across capabilities. Never
        // retry a send or discard the user's draft as part of read recovery.
        if (!older &&
            recoverTarget &&
            failure == 'target_changed' &&
            target.conversationKey?.isNotEmpty == true) {
          try {
            final directory = await port.directory();
            if (isDisposed || epoch != readEpoch) {
              return DirectMessageReceiveResult.invalidated;
            }
            final matches = directory
                .where((row) => row.conversationKey == target.conversationKey)
                .toList();
            if (matches.length == 1 && matches.single.ref != target.ref) {
              rows = List.unmodifiable(directory);
              selected = matches.single;
              // Failed bubbles keep id and time; retries use the new target.
              outbox.renewReference(matches.single);
              messages = [];
              hasOlder = hasNewer = canSend = false;
              readError = null;
              resetReadCursor();
              busy = false;
              return await loadHistory(quiet: quiet, recoverTarget: false);
            }
          } on DiscardedAsyncResult {
            if (!quiet && !isDisposed && epoch == readEpoch) busy = false;
            return DirectMessageReceiveResult.invalidated;
          } on DirectReadFailure catch (failure) {
            if (!isDisposed &&
                epoch == readEpoch &&
                failure.code == 'identity_unavailable') {
              discardReadContext(failure: failure.code);
              return DirectMessageReceiveResult.invalidated;
            }
          } catch (_) {
            // Preserve the original target failure if renewal is unavailable.
          }
          if (isDisposed || epoch != readEpoch) {
            return DirectMessageReceiveResult.invalidated;
          }
        }
        // A transient background failure cannot revoke a confirmed permission.
        // Explicit permission/identity failures still clear inaccessible data.
        if (quiet &&
            !const {
              'forbidden',
              'target_changed',
              'not_migrated',
            }.contains(failure)) {
          historySyncError = failure;
          notifyListeners();
          return DirectMessageReceiveResult.failed;
        }
        historySyncError = null;
        error = failure;
        canSend = false;
        if (error == 'forbidden' ||
            error == 'not_migrated' ||
            (error == 'target_changed' && !older)) {
          messages = [];
          hasOlder = hasNewer = false;
        }
      }
    }
    if (isDisposed || epoch != readEpoch) {
      return DirectMessageReceiveResult.invalidated;
    }
    if (!quiet) busy = false;
    notifyListeners();
    return result;
  }
}

({List<DirectMessage> messages, bool trimmed}) _mergeDirectMessageHistory(
  DirectPage page,
  List<DirectMessage> current, {
  required String ref,
  required int before,
  required int after,
}) {
  if (page.ref != ref ||
      page.messages.any(
        (m) => (before > 0 && m.sequence >= before) || m.sequence <= after,
      )) {
    throw const DirectReadFailure('data_invalid');
  }
  var merged = before > 0
      ? [...page.messages, ...current]
      : after > 0
      ? [...current, ...page.messages]
      : page.messages;
  final trimmed = (after > 0 || before > 0) && merged.length > 1000;
  if (!trimmed && merged.length > 1000) {
    throw const DirectReadFailure('limit');
  }
  if (merged.map((m) => m.id).toSet().length != merged.length ||
      merged.map((m) => m.sequence).toSet().length != merged.length) {
    throw const DirectReadFailure('data_invalid');
  }
  if (trimmed) {
    merged = before > 0
        ? merged.sublist(0, 1000)
        : merged.sublist(merged.length - 1000);
  }
  return (messages: List.unmodifiable(merged), trimmed: trimmed);
}
