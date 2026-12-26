import 'direct_message_draft_persistence.dart';
import '../../shared/discarded_async_result.dart';
import '../../shared/conversation_drafts.dart';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'direct_conversation_memory.dart';
import 'direct_message_read_retry.dart';
import 'direct_messages_contract.dart';
import 'direct_message_draft.dart';
import 'direct_message_receive_polling.dart';
import 'direct_message_directory_comparison.dart';
import 'direct_message_send_queue.dart';
import 'direct_message_selected_row.dart';
import 'direct_message_history.dart';
export 'direct_messages_contract.dart';
export 'direct_message_send_queue.dart'
    show DirectMessageSendQueue, DirectOutgoing, DirectOutgoingState;
export 'direct_message_receive_polling.dart'
    show DirectMessageReceiveLease, DirectMessageReceiveResult;
/// Shared conversation state. Only a visible viewport may request a read receipt.
final class DirectMessagesModule extends ChangeNotifier
    with DirectMessageHistoryLoading {
  DirectMessagesModule(
    this.port, {
    this.sendRetryDelays = DirectMessageSendQueue.defaultRetryDelays,
    this.drafts,
  }) {
    addListener(_drainActivity);
    if (port is DirectMessageActivityPort) {
      _activity = (port as DirectMessageActivityPort).changes.listen((_) {
        _activityPending = true;
        _drainActivity();
      });
    }
    if (port is DirectMessageDirectoryActivityPort) {
      _directoryActivity = (port as DirectMessageDirectoryActivityPort)
          .directoryChanges
          .listen((_) => _drainActivity(directory: true));
    }
    _subscription = directMessageInvalidations(port).listen((event) {
      switch (event) {
        case DirectMessageInvalidation.identityRefused:
          _refuseIdentity();
        case DirectMessageInvalidation.identityLost:
          discardReadContext(failure: 'identity_unavailable');
        case DirectMessageInvalidation.refresh:
          discardReadContext();
          if (_receiving) {
            _refreshPending = true;
          } else {
            unawaited(refresh());
          }
      }
    });
  }
  bool _refreshPending = false;
  void _refuseIdentity() {
    if (isDisposed || isSignedOut) return;
    refusal ??= (ref: selected?.ref, couldSend: canSend);
    readEpoch++;
    _readRetryRound.clear();
    _refreshPending = _activityPending = _directoryPending = false;
    // The identity signal has already fenced the port's in-flight reads.
    error = 'identity_unavailable';
    canSend = busy = directoryRefreshing = false;
    _directoryRefreshToken = null;
    _readRetry?.cancel();
    outbox.pause();
    notifyListeners();
  }
  @override
  @protected
  void discardReadContext({String? failure}) {
    if (isDisposed) return;
    readEpoch++;
    // An identity failure keeps the polling backoff (0.7.4 TODO 29).
    if (failure != 'identity_unavailable') _receivePolling?.invalidate();
    refusal = null;
    _readRetryRound.clear();
    _refreshPending = _activityPending = _directoryPending = false;
    port.cancel();
    selected = null;
    rows = [];
    messages = [];
    error = isSignedOut || authorizationExpired
        ? 'identity_unavailable'
        : failure;
    directoryError = null;
    historySyncError = null;
    lastDirectorySyncUtc = null;
    readError = null;
    busy = false;
    loaded = false;
    requests = false;
    directoryRefreshing = false;
    _directoryRefreshToken = null;
    scrollOffset = 0;
    hasOlder = hasNewer = false;
    resetReadCursor();
    _readFailures = 0;
    _readRetry?.cancel();
    _readRetry = null;
    state = 'none';
    clearDraft();
    // Account/session boundary: queued sends never move to another context,
    // and no conversation's history or draft survives into it.
    outbox.clear();
    _memory.clear();
    notifyListeners();
  }
  @override
  final DirectMessagesPort port;
  final ConversationDrafts? drafts;
  void _persistDraft() {
    final row = selected;
    if (row != null) drafts?.write(directDraftKey(row), _draft.snapshot);
  }
  void _draftChanged() {
    _persistDraft();
    notifyListeners();
  }
  DirectMessageReceivePolling? _receivePolling;
  DirectMessageReceiveLease observeVisibleReception(bool Function() visible) {
    final receiver = port;
    if (!isDisposed && receiver is DirectMessageReceptionPort) {
      return (receiver as DirectMessageReceptionPort).observeVisibleReception(
        visible,
      );
    }
    final polling = _receivePolling ??= DirectMessageReceivePolling(
      // A refused identity backs off like any failure; reading again every
      // second kept the Host busy while the window stayed open.
      read: () async {
        final result = await receive();
        return result == DirectMessageReceiveResult.invalidated &&
                error == 'identity_unavailable'
            ? DirectMessageReceiveResult.failed
            : result;
      },
      isHealthy: () => directMessageReceptionHealthy(port),
    );
    if (isDisposed) polling.dispose();
    return polling.observe(visible);
  }
  double scrollOffset = 0;
  StreamSubscription<void>? _activity, _directoryActivity;
  bool get supportsSending =>
      port is DirectMessageSender &&
      (port as DirectMessageSender).supportsSending;
  late final _draft = DirectMessageDraft(_draftChanged);
  String get draft => _draft.text;
  String? get sendStatus => _draft.status;
  int get draftRevision => _draft.revision;
  /// The user's own messages until history returns them (2026-10-21 "A2").
  @override
  late final outbox = DirectMessageSendQueue(
    sender: () =>
        isDisposed || !supportsSending ? null : port as DirectMessageSender,
    changed: () {
      if (!isDisposed) notifyListeners();
    },
    onResult: _sendFinished,
    prepare: (message) => prepareDirectDraft(drafts, message),
    confirmed: _confirmDraft,
    retryDelays: sendRetryDelays,
  );
  final List<Duration> sendRetryDelays;
  List<DirectOutgoing> get outgoing => outbox.forConversation(selected);
  DirectOrderContext? get pendingOrder => _draft.order;
  bool get supportsTradeContext =>
      port is DirectMessageTradePort &&
      (port as DirectMessageTradePort).supportsTradeContext;
  bool get allowsCompose => canSend || _draft.hasTradeContext;
  bool get hasDraft => _draft.hasDraft;
  bool get hasUnsentInput =>
      hasDraft ||
      _draft.hasTradeContext ||
      _memory.hasDraftsOutside(selected?.conversationKey) ||
      outbox.hasUnconfirmed;
  bool get readyToSend =>
      supportsSending &&
      !authorizationExpired &&
      !isSignedOut &&
      (allowsCompose || identityRefused) &&
      !busy &&
      _draft.hasSendableText;
  void setOrderContext(DirectOrderContext? order) {
    if (isDisposed ||
        isSignedOut ||
        authorizationExpired ||
        !supportsTradeContext ||
        selected == null) {
      return;
    }
    _draft.setOrder(order);
  }
  void setTradeReply(String? reply) {
    if (isDisposed ||
        isSignedOut ||
        authorizationExpired ||
        !supportsTradeContext ||
        selected == null) {
      return;
    }
    _draft.setTradeReply(reply);
  }
  void editDraft(String value) => _draft.edit(value);
  void clearDraft() {
    _draft.clear();
    canSend = false;
  }
  /// A2: the message appears at once and the composer clears for the next
  /// one. Delivery, order and bounded retries belong to [outbox].
  Future<void> send({String? replyToMessageId}) async {
    final target = selected;
    if (isDisposed || target == null || !readyToSend) return;
    await submitDirectDraft(
      outbox,
      target,
      _draft,
      replyToMessageId: replyToMessageId,
    );
  }
  void retrySend(String id) => outbox.retry(id);
  void _confirmDraft(DirectOutgoing message) =>
      confirmDirectDraft(drafts, message, draft: _draft, selected: selected);
  /// B1: the live connection came back; queued messages go out now.
  void connectionRestored() => outbox.connectionRestored();

  void _sendFinished(DirectOutgoing message, DirectSendResult result) {
    if (isDisposed) return;
    final current = selected != null && message.belongsTo(selected!);
    if (result.status != 'rejected') {
      _confirmDraft(message);
      // Fetch the server copy; the outbox drops its own once history has it.
      _activityPending = true;
      _drainActivity();
      if (current && result.status == 'request_sent') {
        _draft.showConfirmedHint('request_sent');
      }
      return;
    }
    if (!current) return;
    _draft.status = result.error ?? 'rejected';
    if (const {
      'forbidden',
      'request_pending',
      'identity_unavailable',
      'target_changed',
      'not_migrated',
    }.contains(sendStatus)) {
      canSend = false;
    }
    notifyListeners();
    if (sendStatus == 'target_changed') {
      unawaited(_renewRejectedSendTarget(readEpoch, message.ref));
    }
  }

  Future<void> _renewRejectedSendTarget(int epoch, String rejectedRef) async {
    final target = selected;
    final key = target?.conversationKey;
    if (isDisposed ||
        epoch != readEpoch ||
        target?.ref != rejectedRef ||
        key == null ||
        key.isEmpty) {
      return;
    }
    try {
      // The send was explicitly rejected. Refresh only the capability and
      // permission; never replay the POST or discard its unsent draft.
      final directory = await port.directory();
      if (isDisposed || epoch != readEpoch || selected?.ref != rejectedRef) {
        return;
      }
      final matches = directory
          .where((row) => row.conversationKey == key)
          .toList();
      if (matches.length != 1 || matches.single.ref == rejectedRef) return;
      rows = List.unmodifiable(directory);
      selected = matches.single;
      // Failed messages stay failed; a user retry goes to the renewed target.
      outbox.renewReference(matches.single);
      messages = [];
      hasOlder = hasNewer = canSend = false;
      resetReadCursor();
      _readFailures = 0;
      _readRetry?.cancel();
      await load(recoverTarget: false);
      if (!isDisposed &&
          selected?.ref == matches.single.ref &&
          error == null &&
          canSend) {
        _draft.status = null;
        notifyListeners();
      }
    } catch (_) {
      // An unavailable directory leaves sending disabled and the draft intact.
    }
  }

  bool get supportsReadReceipts =>
      port is DirectReadReceiptPort &&
      (port as DirectReadReceiptPort).supportsReadReceipts;
  bool _markingRead = false;
  int _directoryReadRevision = 0;
  String? _readRef, _readAttempt;
  int _readThrough = 0;
  @override
  @protected
  void resetReadCursor() {
    _readRef = _readAttempt = null;
    _readThrough = 0;
  }

  Timer? _readRetry;
  bool Function()? isViewportCurrent;
  int _readFailures = 0;
  bool get receiptBusy => busy || _markingRead || _receiving;
  void _displayUnread(Conversation target, int count) {
    rows = List.unmodifiable(rows.map((row) =>
        row.ref == target.ref ||
                target.conversationKey != null &&
                    row.conversationKey == target.conversationKey
            ? row.withUnread(count)
            : row));
    selected = selected!.withUnread(count);
  }

  Future<void> markVisibleRead(
    int through, {
    bool userFocus = false,
    bool localOnly = false,
  }) async {
    final target = selected;
    if (isDisposed ||
        receiptBusy ||
        identityRefused ||
        authorizationExpired ||
        isSignedOut ||
        hasNewer && !userFocus ||
        target == null ||
        userFocus && target.unread == 0 ||
        !localOnly && !supportsReadReceipts ||
        through <= 0 ||
        !messages.any((m) => m.incoming && m.sequence == through)) {
      return;
    }
    if (localOnly) {
      if (userFocus && !hasNewer) {
        _displayUnread(target, 0);
        notifyListeners();
      }
      return;
    }
    if (_readRef == target.ref && through <= _readThrough) return;
    final epoch = readEpoch;
    final directoryRevision = _directoryReadRevision;
    final attempt = '$epoch:${target.ref}:$through';
    if (_readAttempt == attempt) return;
    _readAttempt = attempt;
    _markingRead = true;
    readError = null;
    var discarded = false;
    try {
      final receipt = await (port as DirectReadReceiptPort).markRead(
        target.ref,
        through,
      );
      if (isDisposed ||
          epoch != readEpoch ||
          directoryRevision != _directoryReadRevision ||
          selected?.ref != target.ref) {
        return;
      }
      if (receipt.through < through || receipt.unread < 0) {
        throw const DirectReadFailure('data_invalid');
      }
      _readRef = target.ref;
      _readThrough = receipt.through;
      _readFailures = 0;
      _displayUnread(target, receipt.unread);
    } on DiscardedAsyncResult {
      discarded = true;
    } catch (e) {
      if (!isDisposed &&
          epoch == readEpoch &&
          directoryRevision == _directoryReadRevision) {
        final failure = failureCode(e);
        // Reopening revalidates even a fully read conversation; with nothing
        // unread a failed receipt is no sync problem to show (DL-139).
        if ((selected?.unread ?? 0) > 0) readError = failure;
        if (failure == 'unavailable' && _readFailures < 3) {
          _readFailures++;
          _readRetry?.cancel();
          _readRetry = Timer(Duration(seconds: 1 << _readFailures), () {
            if (isDisposed ||
                epoch != readEpoch ||
                selected?.ref != target.ref) {
              return;
            }
            _readAttempt = null;
            // Reconsider only the currently visible viewport, not the old cursor.
            notifyListeners();
          });
        }
      }
    } finally {
      _markingRead = false;
      if (!discarded && !isDisposed) notifyListeners();
    }
  }

  String? get viewerAvatar => port is DirectViewerAvatarPort
      ? (port as DirectViewerAvatarPort).viewerAvatar
      : null;
  late final StreamSubscription<DirectMessageInvalidation> _subscription;
  bool loaded = false, requests = false;
  String? directoryError;
  DateTime? lastDirectorySyncUtc;
  bool directoryRefreshing = false;
  Object? _directoryRefreshToken;
  List<Conversation> get visible =>
      rows.where((row) => row.request == requests).toList();
  Future<void> refresh({bool retainDirectory = false}) async {
    final blocked = isDisposed || busy || _receiving || isSignedOut;
    if (blocked || authorizationExpired) return;
    if (identityRefused) {
      await retryIdentity();
      return;
    }
    // A directory refresh is independent of the current history and composer.
    // Reuse the same incremental path used by live activity; never retry a send.
    if (loaded) {
      final refreshToken = Object();
      _directoryRefreshToken = refreshToken;
      resetReadCursor();
      _readRetry?.cancel();
      _readFailures = 0;
      readError = null;
      directoryRefreshing = true;
      notifyListeners();
      try {
        await receive(directoryOnly: true, freshDirectory: true);
      } finally {
        if (!isDisposed && identical(_directoryRefreshToken, refreshToken)) {
          _directoryRefreshToken = null;
          directoryRefreshing = false;
          notifyListeners();
        }
      }
      return;
    }
    clearDraft();
    final retry = _readRetryRound.capture();
    final epoch = ++readEpoch;
    port.cancel();
    busy = true;
    if (!retainDirectory) {
      loaded = false;
      rows = [];
    }
    selected = null;
    scrollOffset = 0;
    messages = [];
    error = null;
    directoryError = null;
    historySyncError = null;
    readError = null;
    notifyListeners();
    try {
      final value = await port.directory();
      if (isDisposed || epoch != readEpoch) return;
      rows = List.unmodifiable(value);
      loaded = true;
      lastDirectorySyncUtc = DateTime.now().toUtc();
    } on DiscardedAsyncResult {
      if (!isDisposed && epoch == readEpoch) busy = false;
      return;
    } on DirectReadSuperseded {
      if (!isDisposed && epoch == readEpoch) {
        _readRetryRound.schedule(retry, directoryOnly: true);
      }
    } catch (e) {
      if (!isDisposed && epoch == readEpoch) {
        error = failureCode(e);
        if (error == 'identity_unavailable') {
          discardReadContext(failure: error);
        }
      }
    }
    if (!isDisposed && epoch == readEpoch) {
      busy = false;
      notifyListeners();
    }
  }

  /// Open only a Host-issued friend chat reference. Account invalidation clears
  /// it normally; the server still decides current history/send permission.
  Future<void> openFriend(Conversation friend) async {
    if (isDisposed || isSignedOut || authorizationExpired) return;
    if (selected?.ref == friend.ref) return;
    // Opening a verified target supersedes any background directory read.
    rows = [
      friend,
      if (supportsTradeContext) ...rows.where((row) => row.ref != friend.ref),
    ];
    requests = false;
    loaded = true;
    await open(friend);
  }

  void group(bool value) {
    if (busy) return;
    requests = value;
    back();
  }

  // DL-06: recent history and drafts per conversation, display only.
  final _memory = DirectConversationMemory();
  void _keepSelected() =>
      _memory.keep(selected?.conversationKey, draft: draft, messages: messages);
  void back() {
    _keepSelected();
    clearDraft();
    readEpoch++;
    _readRetryRound.clear();
    detachDirectMessageReads(port);
    selected = null;
    messages = [];
    busy = false;
    if (!identityRefused && !isSignedOut && !authorizationExpired) error = null;
    historySyncError = null;
    readError = null;
    hasOlder = hasNewer = false;
    notifyListeners();
  }

  Future<void> open(Conversation row) async {
    if (!rows.contains(row) ||
        isDisposed ||
        isSignedOut ||
        authorizationExpired) {
      return;
    }
    if (selected?.ref == row.ref) return;
    _keepSelected();
    clearDraft();
    _draft.text = _memory.draft(row.conversationKey);
    scrollOffset = 0;
    // A new viewport must confirm its visible cursor again. A previous visit's
    // acknowledgement cannot suppress reconciliation of a refreshed directory.
    resetReadCursor();
    _readFailures = 0;
    _readRetry?.cancel();
    readEpoch++;
    _readRetryRound.clear();
    detachDirectMessageReads(port);
    selected = row;
    if (drafts != null) {
      final epoch = readEpoch;
      try {
        await restoreDirectDraft(
          drafts!,
          row,
          _draft,
          () => !isDisposed && epoch == readEpoch && selected == row,
          outbox: outbox,
        );
        if (isDisposed || epoch != readEpoch || selected != row) return;
      } on DiscardedAsyncResult {
        return;
      }
    }
    // Shown until the latest page replaces it; never a cursor or permission.
    messages = _memory.history(row.conversationKey);
    historySyncError = null;
    hasOlder = hasNewer = false;
    busy = false;
    state = row.state;
    await load();
  }

  bool _receiving = false;
  bool _activityPending = false;
  bool _directoryPending = false;
  final _readRetryRound = DirectMessageReadRetry();
  DirectMessageReadRetryView observeReadRetryView() => _readRetryRound.attach();

  bool get _awaitingIdentityDirectory =>
      error == 'identity_unavailable' &&
      port is DirectMessageDirectoryUpdatesPort;

  void _drainActivity({bool directory = false}) {
    if (directory) _directoryPending = true;
    if (isDisposed || _receiving || busy) return;
    if (_activityPending && !_markingRead) {
      _activityPending = _directoryPending = false;
      unawaited(receive());
    } else if (_directoryPending && !_activityPending) {
      // Another conversation changed the directory; keep the open history.
      _directoryPending = false;
      unawaited(
        loaded || _awaitingIdentityDirectory
            ? receive(directoryOnly: true)
            : refresh(),
      );
    } else if (!_activityPending) {
      _readRetryRound.drain(
        markingRead: _markingRead,
        read: (directoryOnly) async {
          if (directoryOnly && !loaded) {
            await refresh();
          } else {
            await receive(directoryOnly: directoryOnly);
          }
        },
      );
    }
  }

  /// Incremental receipt must not clear a draft or put the composer in loading.
  @override
  Future<DirectMessageReceiveResult> receive({
    bool directoryOnly = false,
    bool freshDirectory = false,
  }) async {
    if (_receiving ||
        (_markingRead && !directoryOnly) ||
        isDisposed ||
        isSignedOut ||
        authorizationExpired ||
        busy) {
      return DirectMessageReceiveResult.skipped;
    }
    _receiving = true;
    final retry = _readRetryRound.capture();
    final reader = port;
    final epoch = readEpoch, beforeRows = rows, beforeMessages = messages;
    final before = (selected?.ref, state, canSend, hasOlder, hasNewer);
    var failed = false;
    var discarded = false;
    try {
      // Directory/unread authority remains independent of history and receipts.
      if (loaded ||
          freshDirectory ||
          _awaitingIdentityDirectory ||
          identityRefused) {
        try {
          _directoryReadRevision++;
          final value =
              !freshDirectory && reader is DirectMessageDirectoryUpdatesPort
              ? await (reader as DirectMessageDirectoryUpdatesPort)
                    .receiveDirectory()
              : await port.directory();
          if (isDisposed || epoch != readEpoch) {
            return DirectMessageReceiveResult.invalidated;
          }
          rows = List.unmodifiable(value);
          if (!loaded && !identityRefused) error = null;
          loaded = true;
          directoryError = null;
          lastDirectorySyncUtc = DateTime.now().toUtc();
          selected = refreshSelectedFromDirectory(selected, rows);
          if (identityRefused) {
            for (final row in rows) {
              outbox.renewReference(row);
            }
            recoverIdentity();
          }
          // The directory is the unread authority: nothing left to sync.
          if (selected?.unread == 0) readError = null;
          notifyListeners();
        } on DiscardedAsyncResult {
          discarded = true;
          return DirectMessageReceiveResult.invalidated;
        } on DirectReadSuperseded {
          if (isDisposed || epoch != readEpoch) {
            return DirectMessageReceiveResult.invalidated;
          }
          _readRetryRound.schedule(retry, directoryOnly: directoryOnly);
          return DirectMessageReceiveResult.skipped;
        } catch (e) {
          if (!isDisposed &&
              epoch == readEpoch &&
              const {
                'forbidden',
                'identity_unavailable',
                'target_changed',
                'not_migrated',
              }.contains(failureCode(e))) {
            discardReadContext(failure: failureCode(e));
            return DirectMessageReceiveResult.invalidated;
          }
          failed = true;
          // Transient directory failure must not stop independently available
          // history or keep claiming a peer's former live presence.
          if (!isDisposed && epoch == readEpoch) {
            directoryError = failureCode(e);
            rows = List.unmodifiable(rows.map((row) => row.withoutPresence()));
            selected = selected?.withoutPresence();
            notifyListeners();
          }
        }
      }
      if (isDisposed || epoch != readEpoch) {
        return DirectMessageReceiveResult.invalidated;
      }
      if (selected != null && !directoryOnly) {
        final deadline = DateTime.now().add(const Duration(seconds: 30));
        for (var page = 0; page < 10; page++) {
          final previous = messages.lastOrNull?.sequence ?? 0;
          final historyResult = await loadHistory(newer: true, quiet: true);
          if (isDisposed || epoch != readEpoch) {
            return DirectMessageReceiveResult.invalidated;
          }
          if (historyResult == DirectMessageReceiveResult.skipped) {
            _readRetryRound.schedule(retry, directoryOnly: false);
            return historyResult;
          }
          final historySucceeded =
              historyResult == DirectMessageReceiveResult.changed;
          failed = failed || !historySucceeded;
          if (!historySucceeded || !hasNewer) break;
          if ((messages.lastOrNull?.sequence ?? 0) <= previous) {
            historySyncError = 'data_invalid';
            failed = true;
            break;
          }
          if (DateTime.now().isAfter(deadline)) break;
        }
      }
      if (isDisposed || epoch != readEpoch) {
        return DirectMessageReceiveResult.invalidated;
      }
      if (failed) return DirectMessageReceiveResult.failed;
      final unchanged =
          sameDirectMessageDirectory(beforeRows, rows) &&
          listEquals(beforeMessages, messages) &&
          before == (selected?.ref, state, canSend, hasOlder, hasNewer);
      return unchanged
          ? DirectMessageReceiveResult.unchanged
          : DirectMessageReceiveResult.changed;
    } on DiscardedAsyncResult {
      discarded = true;
      return DirectMessageReceiveResult.invalidated;
    } catch (_) {
      return isDisposed || epoch != readEpoch
          ? DirectMessageReceiveResult.invalidated
          : DirectMessageReceiveResult.failed;
    } finally {
      _receiving = false;
      if (!discarded && !isDisposed && epoch == readEpoch) notifyListeners();
      if (!discarded && _refreshPending) {
        _refreshPending = false;
        unawaited(refresh());
      }
      if (!discarded) _drainActivity();
    }
  }

  Future<void> load({
    bool older = false,
    bool newer = false,
    bool quiet = false,
    bool recoverTarget = true,
  }) async {
    final retry = _readRetryRound.capture();
    final result = await loadHistory(
      older: older,
      newer: newer,
      quiet: quiet,
      recoverTarget: recoverTarget,
    );
    if (result == DirectMessageReceiveResult.skipped) {
      _readRetryRound.schedule(retry, directoryOnly: false);
      _drainActivity();
    }
  }

  @override
  void dispose() {
    _readRetryRound.dispose();
    _receivePolling?.dispose();
    _readRetry?.cancel();
    _draft.dispose();
    outbox.dispose();
    isDisposed = true;
    readEpoch++;
    port.cancel();
    unawaited(_subscription.cancel());
    unawaited(_activity?.cancel());
    unawaited(_directoryActivity?.cancel());
    unawaited(port.close());
    super.dispose();
  }
}
