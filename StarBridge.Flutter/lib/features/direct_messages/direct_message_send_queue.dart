import '../../shared/discarded_async_result.dart';

import 'dart:async';
import 'dart:math';

import 'direct_messages_contract.dart';
import '../../shared/draft_submission.dart';

/// Where an outgoing private message is (2026-10-21 user choice "A2"): it is
/// shown at once, a clock marks it while sending, failures keep the text and
/// can be retried. [confirmed] stays visible until history returns its copy.
enum DirectOutgoingState { sending, failed, confirmed }

final class DirectOutgoing {
  DirectOutgoing._(
    this.id,
    this.ref,
    this.conversationKey,
    this.text,
    this.time, {
    this.replyToMessageId,
    this.order,
    this.tradeReply,
  });
  final String id, text;

  /// Todo 60: the original's message id when this message is a reply.
  final String? replyToMessageId;
  final DirectOrderContext? order;
  final bool? tradeReply;
  String ref;
  final String? conversationKey;
  final DateTime time;
  DirectOutgoingState state = DirectOutgoingState.sending;

  /// Rejection reason of a failed message ('unknown' when delivery stayed
  /// unconfirmed after the automatic retries).
  String? error;
  int attempts = 0;
  DraftSubmission? submission;
  Future<void>? acceptance;

  bool belongsTo(Conversation row) =>
      row.ref == ref ||
      (conversationKey?.isNotEmpty == true &&
          row.conversationKey == conversationKey);
}

/// Per-conversation, in-order sending of the user's own messages.
///
/// A retry is never a blind replay: the same `clientMessageId` and text are
/// sent again, and the relay deduplicates exactly on (sender, id) and returns
/// `duplicate` for a message that already arrived. Only transport-uncertain
/// outcomes retry automatically (bounded); explicit rejections fail at once
/// and wait for the user.
final class DirectMessageSendQueue {
  DirectMessageSendQueue({
    required this.sender,
    required this.changed,
    required this.onResult,
    this.retryDelays = defaultRetryDelays,
    this.prepare,
    this.confirmed,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// About half a minute of automatic retries, then the message shows failed.
  static const defaultRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 16),
  ];

  final DirectMessageSender? Function() sender;
  final void Function() changed;

  /// Module side effects of a final send outcome (permissions, reload).
  final void Function(DirectOutgoing message, DirectSendResult result) onResult;
  final List<Duration> retryDelays;
  final DateTime Function() _now;
  final Future<void>? Function(DirectOutgoing)? prepare;
  final void Function(DirectOutgoing)? confirmed;
  final _entries = <DirectOutgoing>[];
  final _inFlight = <String>{};
  final _preparations = <String, Future<bool>>{};
  final _retryTimers = <String, Timer>{};
  final _pauseTimers = <String, Timer>{};
  bool _paused = false;
  int _generation = 0;
  bool _disposed = false;

  List<DirectOutgoing> forConversation(Conversation? row) => row == null
      ? const []
      : List.unmodifiable(_entries.where((entry) => entry.belongsTo(row)));

  bool get hasPending =>
      _entries.any((entry) => entry.state == DirectOutgoingState.sending);
  bool get hasUnconfirmed =>
      _entries.any((entry) => entry.state != DirectOutgoingState.confirmed);

  DirectOutgoing enqueue(
    Conversation row,
    String text, {
    String? replyToMessageId,
    DirectOrderContext? order,
    bool? tradeReply,
    void Function(DirectOutgoing)? created,
    void Function()? accepted,
  }) {
    final random = Random.secure();
    final id = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final message = DirectOutgoing._(
      id,
      row.ref,
      row.conversationKey,
      text,
      _now(),
      replyToMessageId: replyToMessageId,
      order: order,
      tradeReply: tradeReply,
    );
    _entries.add(message);
    created?.call(message);
    // Persistence starts at acceptance, even while an earlier network send
    // owns this conversation. Delivery still waits for its serial turn.
    final generation = _generation;
    final preparation = prepare?.call(message);
    if (preparation == null) {
      accepted?.call();
    } else {
      final ready = preparation.then((_) {
        if (!_disposed && generation == _generation) {
          accepted?.call();
          changed();
        }
        return true;
      }, onError: (Object _) => false);
      _preparations[message.id] = ready;
      message.acceptance = ready.then<void>((_) {});
    }
    if (_paused) _expireWhilePaused(message);
    changed();
    _pump();
    return message;
  }

  void restore(Conversation row, DraftSubmission token) {
    if (_entries.any((e) => e.id == token.id)) return;
    final value = token.value;
    final message =
        DirectOutgoing._(
            token.id,
            row.ref,
            row.conversationKey,
            (value['text'] as String).trim(),
            _now(),
            replyToMessageId:
                value['tradeReply'] as String? ??
                token.binding['replyToMessageId'] as String?,
            order: DirectOrderContext.parse(value['order']),
            tradeReply: value['tradeReply'] != null,
          )
          ..submission = token
          ..state = DirectOutgoingState.failed
          ..error = 'unknown';
    _entries.add(message);
    changed();
  }

  /// User retry of a failed message: same id and text, fresh retry budget.
  void retry(String id) {
    final message = _entries.where((entry) => entry.id == id).firstOrNull;
    if (_disposed || _paused || message == null) return;
    if (message.state != DirectOutgoingState.failed) return;
    message
      ..state = DirectOutgoingState.sending
      ..error = null
      ..attempts = 0;
    changed();
    _pump();
  }

  void pause() {
    if (_disposed || _paused) return;
    _paused = true;
    for (final entry in _entries) {
      if (entry.state == DirectOutgoingState.sending) _expireWhilePaused(entry);
    }
  }

  void _expireWhilePaused(DirectOutgoing entry) {
    _pauseTimers[entry.id] = Timer(const Duration(minutes: 10), () {
      _pauseTimers.remove(entry.id);
      _fail(entry, 'identity_unavailable');
    });
  }

  void _cancelPauseTimers() {
    for (final timer in _pauseTimers.values) {
      timer.cancel();
    }
    _pauseTimers.clear();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _cancelPauseTimers();
    connectionRestored();
    _pump();
  }

  /// The live connection came back: resend waiting messages without backoff.
  void connectionRestored() {
    if (_disposed || _retryTimers.isEmpty) return;
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    _pump();
  }

  /// A Host-issued conversation reference was renewed for the same key.
  void renewReference(Conversation row) {
    for (final entry in _entries.where((entry) => entry.belongsTo(row))) {
      entry.ref = row.ref;
    }
  }

  /// History is authoritative: a message present there is done (sent or not
  /// this attempt). Its local copy is dropped so it is never shown twice.
  void reconcile(Iterable<DirectMessage> history) {
    final ids = {
      for (final message in history)
        if (!message.incoming) message.clientMessageId ?? message.id,
    };
    final before = _entries.length;
    _entries.removeWhere((entry) {
      if (!ids.contains(entry.id)) return false;
      entry.state = DirectOutgoingState.confirmed;
      confirmed?.call(entry);
      _retryTimers.remove(entry.id)?.cancel();
      _pauseTimers.remove(entry.id)?.cancel();
      return true;
    });
    if (_entries.length != before) {
      changed();
      _pump();
    }
  }

  /// Account or session boundary: nothing carries over.
  void clear() {
    _generation++;
    _paused = false;
    _cancelPauseTimers();
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    _inFlight.clear();
    _preparations.clear();
    _entries.clear();
  }

  void dispose() {
    _disposed = true;
    clear();
  }

  void _pump() {
    if (_disposed || _paused) return;
    // One message in flight per conversation keeps the order the user typed.
    final heads = <String, DirectOutgoing>{};
    for (final entry in _entries) {
      if (entry.state != DirectOutgoingState.sending) continue;
      heads.putIfAbsent(entry.conversationKey ?? entry.ref, () => entry);
    }
    final generation = _generation;
    for (final head in heads.values) {
      if (_paused || generation != _generation) return;
      if (_inFlight.contains(head.id) || _retryTimers.containsKey(head.id)) {
        continue;
      }
      unawaited(_send(head));
    }
  }

  Future<void> _send(DirectOutgoing message) async {
    final port = sender();
    final generation = _generation;
    if (port == null || !port.supportsSending) {
      _fail(message, 'unavailable');
      return;
    }
    _inFlight.add(message.id);
    message.attempts++;
    DirectSendResult result;
    try {
      final preparation = _preparations.remove(message.id);
      if (preparation != null) {
        if (!await preparation) throw StateError('draft.pending_unavailable');
      } else {
        final retryPreparation = prepare?.call(message);
        if (retryPreparation != null) await retryPreparation;
      }
      if (_disposed || generation != _generation) return;
      if (_paused ||
          message.state != DirectOutgoingState.sending ||
          !_entries.contains(message)) {
        _inFlight.remove(message.id);
        return;
      }
      final reply = message.replyToMessageId;
      result = (message.order != null || message.tradeReply == true)
          ? port is DirectMessageTradePort
                ? await (port as DirectMessageTradePort).sendTrade(
                    message.ref,
                    message.text,
                    message.id,
                    order: message.order,
                    tradeReplyTo: message.tradeReply == true ? reply : null,
                  )
                : const DirectSendResult('rejected', error: 'unavailable')
          : reply != null && port is DirectMessageReplyPort
          ? await (port as DirectMessageReplyPort).sendReply(
              message.ref,
              message.text,
              message.id,
              reply,
            )
          : await port.send(message.ref, message.text, message.id);
    } on DiscardedAsyncResult {
      _inFlight.remove(message.id);
      if (!_disposed &&
          generation == _generation &&
          _entries.contains(message)) {
        _fail(message, 'unknown');
        _pump();
      }
      return;
    } catch (_) {
      result = const DirectSendResult('unknown');
    }
    if (_disposed || generation != _generation) return;
    _inFlight.remove(message.id);
    if (!_entries.contains(message)) return;
    if (confirmedDirectSend(
      result,
      message.id,
      message.text,
      order: message.order,
    )) {
      message.state = DirectOutgoingState.confirmed;
      onResult(message, result);
    } else if (message.state == DirectOutgoingState.failed) {
      return;
    } else if (_paused &&
        (result.status != 'rejected' ||
            result.error == 'identity_unavailable')) {
      // Keep the same id for an uncertain delivery when the account recovers.
    } else if (result.status == 'rejected') {
      _fail(message, result.error ?? 'rejected');
      onResult(message, result);
    } else if (message.attempts <= retryDelays.length) {
      final delay = retryDelays[message.attempts - 1];
      _retryTimers[message.id] = Timer(delay, () {
        _retryTimers.remove(message.id);
        _pump();
      });
    } else {
      _fail(message, 'unknown');
    }
    if (message.state != DirectOutgoingState.sending) {
      _pauseTimers.remove(message.id)?.cancel();
    }
    changed();
    _pump();
  }

  void _fail(DirectOutgoing message, String error) {
    message
      ..state = DirectOutgoingState.failed
      ..error = error;
    changed();
  }
}
