import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/bridge/daily_sign_bridge_models.dart';
import 'bridge_points_client.dart';
import 'points_balance.dart';

final class BridgePointsBalanceSource
    with WidgetsBindingObserver
    implements PointsBalanceSource, PointsServiceStatusReporter {
  BridgePointsBalanceSource(this.client) {
    _unobserveGeneration = client.session.observeGenerationChanges((_, _) {
      _stickyNotLive = _catalogNotLive = false;
      _hide();
      unawaited(refresh());
    });
    _events = client.session.events.listen(_onEvent);
    _capabilities = client.session.capabilitiesChanged.listen((_) {
      _stickyNotLive = false;
      unawaited(refresh());
    });
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  final BridgePointsClient client;
  final _state = ValueNotifier<PointsBalanceState>(const PointsBalanceHidden());
  late final void Function() _unobserveGeneration;
  late final StreamSubscription<BridgeEnvelope> _events;
  late final StreamSubscription<void> _capabilities;
  int _revision = 0;
  int _readRevision = 0;
  int _ownerRevision = 0;
  bool _disposed = false;
  bool _stickyNotLive = false;
  bool _catalogNotLive = false;

  @override
  ValueListenable<PointsBalanceState> get state => _state;

  bool get _canRead => client.session.hostCapabilities.contains(
    BridgePointsClient.readSummaryCapability,
  );

  @override
  void reportNotLive({bool sticky = false, bool catalog = false}) {
    if (_disposed) return;
    // A summary read cannot prove a failed catalog or redeem is back. A failed
    // catalog is re-read on each recheck; redeem has no read-only probe, so it
    // waits for a generation, capability, account or resume signal.
    if (catalog) _catalogNotLive = true;
    if (sticky) _stickyNotLive = true;
    _hide();
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _stickyNotLive = false;
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final canRead = _canRead;
    if (!canRead) _hide();
    final revision = _revision;
    final readRevision = ++_readRevision;
    final generation = client.session.activeGeneration;
    bool isCurrent() =>
        !_disposed &&
        revision == _revision &&
        readRevision == _readRevision &&
        generation == client.session.activeGeneration;

    try {
      if (!canRead) {
        // Missing points scopes alone cannot distinguish sign-out from scope loss.
        if (!client.session.hostCapabilities.contains('account.read')) return;
        final owner = await client.readOwner(generation);
        if (isCurrent() && owner == null) _publishSignedOut();
        return;
      }
      final result = await client.readSummary();
      if (!isCurrent()) return;
      switch (result) {
        case PointsNotLive():
          _hide();
        case PointsAccountSignedOut():
          _publishSignedOut();
        case PointsSuccess(fields: {'balance': final int balance})
            when balance >= 0:
          if (_catalogNotLive) {
            final catalog = await client.readCatalog();
            if (!isCurrent()) return;
            if (catalog is! PointsSuccess) {
              _hide();
              return;
            }
            _catalogNotLive = false;
          }
          _publishBalance(balance);
        default:
          _markReadFailure();
      }
    } on BridgeClientException {
      if (isCurrent() && canRead) _markReadFailure();
    } on BridgeFormatException {
      if (isCurrent() && canRead) _markReadFailure();
    }
  }

  Future<void> applyDailySignReply(DailySignReply reply) {
    final owner = reply.owner;
    final generation = reply.generation;
    final balance = reply.pointsBalance;
    if (owner == null || generation == null || balance == null) {
      return refresh();
    }
    return applyBalance(balance, owner: owner, generation: generation);
  }

  Future<void> applyBalance(
    int balance, {
    required BridgeAccountContext owner,
    required int generation,
  }) async {
    final revision = _revision;
    final ownerRevision = _ownerRevision;
    bool isCurrent() =>
        !_disposed &&
        _canRead &&
        generation == client.session.activeGeneration &&
        ownerRevision == _ownerRevision &&
        revision == _revision;
    if (balance < 0 || !isCurrent()) return;

    try {
      final currentOwner = await client.readOwner(generation);
      if (BridgePointsClient.ownerMatches(currentOwner, owner) && isCurrent()) {
        _publishBalance(balance);
      }
    } on BridgeClientException {
      // Keep the current balance and any pending read when ownership is unknown.
    } on BridgeFormatException {
      // A malformed account reply cannot establish ownership.
    }
  }

  void _publishBalance(int balance) {
    if (_disposed ||
        !_canRead ||
        balance < 0 ||
        _stickyNotLive ||
        _catalogNotLive) {
      return;
    }
    ++_revision;
    _state.value = PointsBalanceKnown(balance);
  }

  void _publishSignedOut() {
    ++_ownerRevision;
    ++_revision;
    _state.value = const PointsBalanceSignedOut();
  }

  void _markReadFailure() {
    if (_stickyNotLive || _catalogNotLive) return;
    _state.value = switch (_state.value) {
      PointsBalanceSignedOut() => const PointsBalanceSignedOut(),
      PointsBalanceKnown(:final balance) => PointsBalanceKnown(
        balance,
        stale: true,
      ),
      _ => const PointsBalanceUnreadable(),
    };
  }

  void _hide() {
    ++_ownerRevision;
    ++_revision;
    _state.value = const PointsBalanceHidden();
  }

  void _onEvent(BridgeEnvelope event) {
    if (_disposed ||
        event.sessionGeneration != client.session.activeGeneration) {
      return;
    }
    if (event.name == 'account.changed') {
      _stickyNotLive = _catalogNotLive = false;
      _hide();
      unawaited(refresh());
    } else if (event.name == BridgePointsClient.changedEvent) {
      if (event.payload
          case {
            'schemaVersion': final int version,
            'balance': final int balance,
          }
          when version == 1) {
        _publishBalance(balance);
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _unobserveGeneration();
    unawaited(_events.cancel());
    unawaited(_capabilities.cancel());
    _state.dispose();
  }
}
