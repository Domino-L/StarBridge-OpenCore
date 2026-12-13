import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_messages_contract.dart';
import '../../features/direct_messages/direct_message_directory_comparison.dart';
import '../../features/direct_messages/direct_message_receive_polling.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../shared/diagnostics/loading_read_scope.dart';

/// App-lifetime directory reception. UI history, sends and receipts retain
/// independent cancellable ports. Offered DTOs never grant read authority.
final class DirectMessageRefresh {
  DirectMessageRefresh(this.port, this.account) {
    _polling = DirectMessageReceivePolling(
      read: _poll,
      isHealthy: () => directMessageReceptionHealthy(port),
      foreground: () => _views.any((view) => view.visible),
    );
    _background = _polling.observe(() => _admitted);
    _accountKey = _key;
    account.addListener(_changed);
    _events = directMessageInvalidations(port)
        .listen((event) => _retire(hard: true, invalidation: event));
    if (port is DirectMessageActivityPort) {
      _activity = (port as DirectMessageActivityPort).changes.listen((_) {
        _genericPending = true;
        if (_receipts == 0) _background.wake();
      });
    }
    if (port is DirectMessageHintPort) {
      _hints = (port as DirectMessageHintPort).hints.listen((targets) {
        if (!_admitted) return;
        _hintPending = true;
        _hintTargets.addAll(targets);
        _background.wake();
      });
    }
    if (port is DirectMessageReadScopePort) {
      _detachScope = (port as DirectMessageReadScopePort).observeReadScope(
        (hard) => _retire(hard: hard),
      );
    }
    scheduleMicrotask(() {
      if (!_closed && _cycle == null) _background.wake();
    });
  }
  final DirectMessagesPort port;
  final ValueNotifier<int> unread = ValueNotifier(0);

  /// Counts reads where the unread total grew over an earlier read of the same
  /// account: a direct message arrived (ChatFlash074). The first read after
  /// start or an account reset only sets the baseline and never counts.
  final ValueNotifier<int> arrivals = ValueNotifier(0);
  final ValueListenable<AccountProjection> account;
  final _views = <_ReceptionView>{};
  late final DirectMessageReceivePolling _polling;
  late final DirectMessageReceiveLease _background;
  late final StreamSubscription<DirectMessageInvalidation> _events;
  StreamSubscription<void>? _activity;
  StreamSubscription<List<String>>? _hints;
  final _hintTargets = <String>{};
  bool _hintPending = false, _genericPending = false;
  int _receipts = 0;
  void Function()? _detachScope;
  (int, AccountSessionState, DirectMessageReadScope?)? _accountKey;
  bool _recoveringIdentity = false;
  List<Conversation>? _lastRows;
  _DirectoryCycle? _cycle;
  Future<void>? _rawTail;
  bool _closed = false;
  int _epoch = 0;
  bool get _signedIn =>
      account.value.isSignedIn ||
      (!directMessagesUseCore(port) && account.value.isLegacyAccount);
  DirectMessageReadScope? get _scope => port is DirectMessageReadScopePort
      ? (port as DirectMessageReadScopePort).readScope
      : null;
  bool get _admitted =>
      !_closed &&
      _signedIn &&
      (port is! DirectMessageReadScopePort ||
          (_scope != null && _scope!.generation == account.value.generation));
  (int, AccountSessionState, DirectMessageReadScope?) get _key =>
      (account.value.generation, account.value.sessionState, _scope);

  DirectMessagesPort borrow(DirectMessagesPort consumer) {
    if (identical(port, consumer)) {
      throw ArgumentError(
        'Reception directory port must not be lent to a view',
      );
    }
    if (port is! DirectMessageReadScopePort ||
        consumer is! DirectMessageReadScopePort) {
      return consumer;
    }
    final view = _ReceptionView(this, consumer);
    if (!_closed) _views.add(view);
    return view;
  }

  void _changed() {
    final next = _key, previous = _accountKey;
    if (_closed || next == previous) return;
    // R1 P1-1: an expired projection cannot prove the account, so it is a
    // hard retire; only the same generation and read scope stays soft.
    bool recoverable(AccountSessionState state) => const {
      AccountSessionState.signedIn,
      AccountSessionState.legacySignedIn,
      AccountSessionState.credentialTemporarilyUnavailable,
    }.contains(state);
    final sameScope =
        previous != null &&
        previous.$1 == next.$1 &&
        previous.$3 == next.$3 &&
        recoverable(previous.$2) &&
        recoverable(next.$2);
    _retire(hard: !sameScope);
  }

  void _retire({
    required bool hard,
    bool wake = true,
    DirectMessageInvalidation invalidation = DirectMessageInvalidation.refresh,
  }) {
    if (_closed) return;
    final identityLost = invalidation == DirectMessageInvalidation.identityLost;
    final refused = invalidation == DirectMessageInvalidation.identityRefused;
    if (refused) _recoveringIdentity = true;
    if (hard && !refused) _recoveringIdentity = false;
    _epoch++;
    _hintTargets.clear();
    _hintPending = _genericPending = false;
    _accountKey = _key;
    final old = _cycle;
    _cycle = null;
    if (old != null) {
      old.result = identityLost || refused
          ? DirectMessageReceiveResult.failed
          : DirectMessageReceiveResult.invalidated;
      old.retiredFailure = DirectReadFailure(
        hard ? 'identity_unavailable' : 'unavailable',
      );
    }
    port.cancel();
    if (hard && !refused) _lastRows = null;
    for (final view in _views.toList()) {
      if (!identityLost && !refused) {
        view.retire(hard, invalidation);
      } else if (view.observesIdentity) {
        // Its own adapter receives the same session signal, even during a
        // mode drain when neither adapter admits directory reads.
        view.retire(false, invalidation);
      } else if (_scope != null && view.readScope == _scope) {
        view.retire(true, invalidation);
      }
    }
    if (hard && !refused) unread.value = 0;
    // Let an identity failure use the regular delay before the next read.
    if (identityLost || refused) return;
    _polling.invalidate();
    if (wake) _background.wake();
  }

  bool _accepts(_ReceptionView view) =>
      _admitted && !view.closed && view.readScope == _scope;

  Future<DirectReadReceipt> _markRead(
    _ReceptionView view,
    String ref,
    int through,
  ) async {
    if (!_accepts(view) || !view.supportsReadReceipts) {
      throw const DirectReadFailure('unavailable');
    }
    final epoch = _epoch;
    _receipts++;
    final DirectReadReceipt receipt;
    try {
      receipt = await (view.raw as DirectReadReceiptPort).markRead(
        ref,
        through,
      );
    } catch (_) {
      if (_genericPending) _background.wake();
      rethrow;
    } finally {
      _receipts--;
    }
    if (_epoch != epoch || !_accepts(view)) return receipt;
    // Retire reads started before the receipt, then explicitly read once.
    // Both the main badge and taskbar observe this owner's unread notifier.
    _retire(hard: false, wake: false);
    final cycle = _cycle = _newCycle();
    _start(cycle);
    try {
      await cycle.rows.future;
    } on DirectReadSuperseded {
      // A newer reader owns the count; the receipt is already confirmed.
    } on DirectReadFailure {
      // A failed re-read must not turn a confirmed write into a retry.
    }
    return receipt;
  }

  Future<List<Conversation>> _directory(
    _ReceptionView view, {
    required bool published,
  }) {
    final future = _directoryCore(view, published: published);
    final metrics = LoadingMetrics.current;
    if (metrics == null || metrics.stopped) return future;
    final release = metrics.observe(
      'directMessages.read',
      future,
      transport: false,
    );
    view._readMeters.add(release);
    unawaited(
      future.then<void>(
        (_) {
          view._readMeters.remove(release);
        },
        onError: (Object _, StackTrace _) {
          view._readMeters.remove(release);
        },
      ),
    );
    return future;
  }

  Future<List<Conversation>> _directoryCore(
    _ReceptionView view, {
    required bool published,
  }) async {
    if (!_accepts(view)) throw const DirectReadFailure('unavailable');
    if (_accountKey != _key) _retire(hard: false);
    if (published && view.offeredEpoch == _epoch) {
      final offer = view.offer, failure = view.failure;
      view.clearOffer();
      if (failure != null) throw failure;
      if (offer != null) return offer;
    }
    view.clearOffer();
    final revision = view.revision;
    final active = _cycle;
    final cycle = _cycle ??= _newCycle();
    cycle.requesters.add(view);
    if (active == null) _background.wake();
    _start(cycle);
    final rows = await cycle.rows.future;
    if (!_accepts(view) || cycle.epoch != _epoch) {
      throw cycle.retiredFailure ??
          const DirectReadFailure('identity_unavailable');
    }
    if (revision != view.revision) throw const DirectReadFailure('unavailable');
    return rows;
  }

  Future<DirectMessageReceiveResult> _poll() =>
      backgroundLoadingRead(_pollCore);

  Future<DirectMessageReceiveResult> _pollCore() async {
    if (!_admitted) return DirectMessageReceiveResult.skipped;
    if (_accountKey != _key) _retire(hard: false);
    final cycle = _cycle ??= _newCycle();
    _start(cycle);
    try {
      await cycle.rows.future;
    } catch (_) {
      /* classified by owner */
    }
    return cycle.result;
  }

  void _start(_DirectoryCycle cycle) {
    if (cycle.started) return;
    cycle.started = true;
    final previous = _rawTail;
    final done = Completer<void>();
    _rawTail = done.future;
    unawaited(() async {
      try {
        if (previous != null) await previous;
        // The shared reception owner owns physical work even when a view
        // starts a fresh cycle while the polling callback is still busy.
        // _directory independently observes each view's logical Future.
        await backgroundLoadingRead(() => _read(cycle));
      } finally {
        done.complete();
        if (identical(_rawTail, done.future)) _rawTail = null;
      }
    }());
  }

  _DirectoryCycle _newCycle() {
    final targets = _hintPending && !_genericPending
        ? Set<String>.of(_hintTargets)
        : null;
    _hintTargets.clear();
    _hintPending = _genericPending = false;
    return _DirectoryCycle(_epoch, _scope, targets);
  }

  Future<void> _read(_DirectoryCycle cycle) async {
    if (_closed ||
        cycle.epoch != _epoch ||
        cycle.scope != _scope ||
        !_admitted) {
      if (!cycle.rows.isCompleted) {
        cycle.rows.completeError(
          cycle.retiredFailure ??
              const DirectReadFailure('identity_unavailable'),
        );
      }
      return;
    }
    List<Conversation>? rows;
    DirectReadFailure? failure;
    DirectReadSuperseded? superseded;
    try {
      rows = List<Conversation>.unmodifiable(await port.directory());
    } on DirectReadSuperseded catch (error) {
      superseded = error;
    } catch (error) {
      failure = error is DirectReadFailure
          ? error
          : const DirectReadFailure('unavailable');
    }
    if (_closed ||
        cycle.epoch != _epoch ||
        cycle.scope != _scope ||
        !_admitted) {
      if (!cycle.rows.isCompleted) {
        cycle.rows.completeError(
          cycle.retiredFailure ??
              const DirectReadFailure('identity_unavailable'),
        );
      }
      return;
    }
    if (identical(_cycle, cycle)) _cycle = null;
    if (superseded != null) {
      cycle.result = DirectMessageReceiveResult.skipped;
      cycle.rows.completeError(superseded);
      return;
    }
    if (failure == null) {
      cycle.result =
          _lastRows != null && sameDirectMessageDirectory(_lastRows!, rows!)
          ? DirectMessageReceiveResult.unchanged
          : DirectMessageReceiveResult.changed;
      final baseline = _lastRows != null;
      _lastRows = rows;
      final total = rows!.fold(
        0,
        (sum, row) => sum + (row.unread < 0 ? 0 : row.unread),
      );
      if (baseline && total > unread.value) arrivals.value++;
      unread.value = total;
    } else {
      cycle.result = DirectMessageReceiveResult.failed;
      if (const {
        'forbidden',
        'identity_unavailable',
        'target_changed',
        'not_migrated',
      }.contains(failure.code)) {
        unread.value = 0;
        _lastRows = null;
      }
    }
    final recovered = failure == null && _recoveringIdentity;
    if (recovered) _recoveringIdentity = false;
    for (final view in _views.toList()) {
      if (cycle.requesters.contains(view) || !_accepts(view)) continue;
      view.offer = rows;
      view.failure = failure;
      view.offeredEpoch = _epoch;
      final withdraw =
          failure != null &&
          const {
            'forbidden',
            'identity_unavailable',
            'target_changed',
            'not_migrated',
          }.contains(failure.code);
      if (withdraw ||
          (view.visible &&
              (cycle.targets == null ||
                  (view.historyTarget != null &&
                      cycle.targets!.contains(view.historyTarget))))) {
        view.activity.add(null);
      } else if (view.visible &&
          (recovered || cycle.result == DirectMessageReceiveResult.changed)) {
        view.directoryActivity.add(null);
      }
    }
    if (!cycle.rows.isCompleted) {
      if (failure != null) {
        cycle.rows.completeError(failure);
      } else {
        cycle.rows.complete(rows!);
      }
    }
  }

  void dispose() {
    if (_closed) return;
    _retire(hard: true, wake: false);
    _closed = true;
    _background.dispose();
    _polling.dispose();
    _detachScope?.call();
    account.removeListener(_changed);
    unawaited(_events.cancel());
    unawaited(_activity?.cancel());
    unawaited(_hints?.cancel());
    _views.clear();
    port.cancel();
    unawaited(port.close());
    unread.dispose();
    arrivals.dispose();
  }
}

final class _DirectoryCycle {
  _DirectoryCycle(this.epoch, this.scope, this.targets);
  final int epoch;
  final DirectMessageReadScope? scope;
  final Set<String>? targets;
  final rows = Completer<List<Conversation>>();
  final requesters = <_ReceptionView>{};
  bool started = false;
  DirectReadFailure? retiredFailure;
  DirectMessageReceiveResult result = DirectMessageReceiveResult.invalidated;
}

final class _ReceptionView
    implements
        DirectMessagesPort,
        DirectMessageDirectoryUpdatesPort,
        DirectMessageReceptionPort,
        DirectMessageActivityPort,
        DirectMessageDirectoryActivityPort,
        DirectMessageActivityHealthPort,
        DirectMessageIdentityPort,
        DirectMessageDetachPort,
        DirectMessageSender,
        DirectMessageTradePort,
        DirectMessageReplyPort,
        DirectReadReceiptPort,
        DirectViewerAvatarPort {
  _ReceptionView(this.owner, this.raw) {
    final source = raw;
    if (source is DirectMessageIdentityPort) {
      _identityLosses = (source as DirectMessageIdentityPort).readInvalidations
          .where((event) => event != DirectMessageInvalidation.refresh)
          .listen((event) => retire(true, event));
    }
  }
  final DirectMessageRefresh owner;
  final DirectMessagesPort raw;
  StreamSubscription<DirectMessageInvalidation>? _identityLosses;
  bool get observesIdentity => _identityLosses != null;
  final activity = StreamController<void>.broadcast();
  final directoryActivity = StreamController<void>.broadcast();
  final events = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  final _leases = <DirectMessageReceiveLease>{};
  final _readMeters = <LoadingReadRelease>{};
  void _retireReadMeters(LoadingReadRetirement reason) {
    for (final release in _readMeters.toList()) {
      release(reason);
    }
    _readMeters.clear();
  }

  bool closed = false;
  int revision = 0, offeredEpoch = -1;
  List<Conversation>? offer;
  DirectReadFailure? failure;
  String? historyTarget;
  DirectMessageReadScope? get readScope =>
      (raw as DirectMessageReadScopePort).readScope;
  bool get visible => !closed && _leases.any((lease) => lease.isVisible());
  void clearOffer() {
    offer = null;
    failure = null;
    offeredEpoch = -1;
  }

  void retire(bool hard, DirectMessageInvalidation invalidation) {
    _retireReadMeters(LoadingReadRetirement.invalidated);
    clearOffer();
    if (hard && invalidation != DirectMessageInvalidation.identityRefused) {
      historyTarget = null;
    }
    if (hard && !closed) {
      revision++;
      events.add(invalidation);
    }
  }

  @override
  Stream<void> get invalidations => readInvalidations.map((_) {});
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => events.stream;
  @override
  Stream<void> get changes => activity.stream;
  @override
  Stream<void> get directoryChanges => directoryActivity.stream;
  // Root reception owns fallback as well as push; a child watchdog leases it.
  @override
  bool get activityHealthy => owner._accepts(this);
  @override
  DirectMessageReceiveLease observeVisibleReception(bool Function() visible) {
    late final DirectMessageReceiveLease lease;
    lease = owner._polling.observe(
      () => owner._accepts(this) && visible(),
      onDispose: () => _leases.remove(lease),
    );
    if (closed || owner._closed) {
      lease.dispose();
    } else {
      _leases.add(lease);
    }
    return lease;
  }

  @override
  Future<List<Conversation>> directory() =>
      owner._directory(this, published: false);
  @override
  Future<List<Conversation>> receiveDirectory() =>
      owner._directory(this, published: true);
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) {
    historyTarget = ref;
    return closed || owner._closed
        ? Future.error(const DirectReadFailure('unavailable'))
        : raw.history(ref, before: before, after: after);
  }

  @override
  bool get supportsSending =>
      !closed &&
      !owner._closed &&
      raw is DirectMessageSender &&
      (raw as DirectMessageSender).supportsSending;
  @override
  Future<DirectSendResult> send(String ref, String text, String id) =>
      supportsSending
      ? (raw as DirectMessageSender).send(ref, text, id)
      : Future.value(const DirectSendResult('rejected', error: 'unavailable'));
  @override
  bool get coreEnabled => directMessagesUseCore(raw);
  @override
  bool get supportsTradeContext =>
      supportsSending &&
      raw is DirectMessageTradePort &&
      (raw as DirectMessageTradePort).supportsTradeContext;
  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String id, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) => supportsTradeContext
      ? (raw as DirectMessageTradePort).sendTrade(
          ref,
          text,
          id,
          order: order,
          tradeReplyTo: tradeReplyTo,
        )
      : Future.value(const DirectSendResult('rejected', error: 'unavailable'));
  @override
  bool get repliesAvailable =>
      supportsTradeContext &&
      raw is DirectMessageReplyPort &&
      (raw as DirectMessageReplyPort).repliesAvailable;
  @override
  Future<bool> readRepliesAvailable() =>
      supportsTradeContext && raw is DirectMessageReplyPort
      ? (raw as DirectMessageReplyPort).readRepliesAvailable()
      : Future.value(false);
  @override
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String id,
    String parent,
  ) => repliesAvailable
      ? (raw as DirectMessageReplyPort).sendReply(ref, text, id, parent)
      : send(ref, text, id);
  @override
  bool get supportsReadReceipts =>
      !closed &&
      !owner._closed &&
      raw is DirectReadReceiptPort &&
      (raw as DirectReadReceiptPort).supportsReadReceipts;
  @override
  Future<DirectReadReceipt> markRead(String ref, int through) =>
      supportsReadReceipts
      ? owner._markRead(this, ref, through)
      : Future.error(const DirectReadFailure('unavailable'));
  @override
  String? get viewerAvatar => !closed && raw is DirectViewerAvatarPort
      ? (raw as DirectViewerAvatarPort).viewerAvatar
      : null;
  @override
  void cancel() {
    _retireReadMeters(
      closed ? LoadingReadRetirement.disposed : LoadingReadRetirement.cancelled,
    );
    revision++;
    clearOffer();
    raw.cancel();
  }

  @override
  void detach() {
    _retireReadMeters(LoadingReadRetirement.cancelled);
    revision++;
    clearOffer();
    detachDirectMessageReads(raw);
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    owner._views.remove(this);
    for (final lease in _leases.toList()) {
      lease.dispose();
    }
    cancel();
    await _identityLosses?.cancel();
    await raw.close();
    await events.close();
    await activity.close();
    await directoryActivity.close();
  }
}
