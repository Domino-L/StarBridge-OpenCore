import 'dart:async';

import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'communities_port.dart';

/// Menu-only proof that the domain command was not dispatched.
final class MenuAccountReadFailure implements Exception {
  const MenuAccountReadFailure(this.error);
  final Object error;
}

final class MenuDirectoryFailurePolicy {
  MenuDirectoryFailurePolicy(this._record, this._current);

  final void Function(
    String code,
    String stage,
    Duration elapsed,
    String reason,
  )
  _record;
  final bool Function() _current;
  final _clock = Stopwatch()..start();

  static const _relayTransientCodes = {
    'bridge.mode_changing',
    'bridge.timeout',
    'bridge.disconnected',
    'bridge.account_context_required',
    'bridge.cancelled',
  };
  static const _relayCodes = {
    ..._relayTransientCodes,
    'bridge.stale_generation',
    'menu.relay_not_allowed',
    'menu.duplicate_request',
    'menu.client_only',
  };
  static const _refreshCode = 'communities.refreshRequired';
  static const _hostCodes = {
    'account.local_mode',
    'account.reauthorization_required',
    credentialTemporarilyUnavailableCode,
    'communities.upgradeRequired',
    'communities.hangarSharingUnavailable',
    _refreshCode,
    'communities.identityUnavailable',
    'communities.dataInvalid',
    'communities.notAllowed',
    'communities.readTransient',
    'communities.unavailable',
  };

  /// Account-read codes [classify] handles itself (transient, stale scope,
  /// credential briefly unavailable).
  static bool classifies(String code) =>
      _relayTransientCodes.contains(code) ||
      code == 'bridge.stale_generation' ||
      code == credentialTemporarilyUnavailableCode;

  /// Shared menu-only classification; callers retain their own display errors.
  /// An account read failed before the domain command could be dispatched.
  static bool retries(Object error, {bool accountRead = false}) {
    if (error is MenuAccountReadFailure) {
      return retries(error.error, accountRead: true);
    }
    if (error is BridgeFormatException ||
        error is FormatException ||
        error is TypeError ||
        error is StateError) {
      return false;
    }
    if (error is CommunityFailure) {
      return error.beforeDispatch &&
          error.code == 'unavailable' &&
          error.reason != 'closed';
    }
    if (error is BridgeClientException) {
      if (error.code == 'bridge.stale_generation' ||
          error.code == 'account.local_mode' ||
          error.code == 'account.reauthorization_required' ||
          error.code == 'bridge.invalid_envelope' ||
          error.code == 'bridge.protocol_incompatible' ||
          error.code.endsWith('.forbidden') ||
          error.code.endsWith('_forbidden') ||
          error.code.endsWith('.permission_denied') ||
          error.code.endsWith('.notAllowed') ||
          error.code.endsWith('.dataInvalid') ||
          error.code.endsWith('.data_invalid')) {
        return false;
      }
      return _relayTransientCodes.contains(error.code) ||
          error.code == credentialTemporarilyUnavailableCode ||
          accountRead &&
              (error is BridgeRemoteException
                  ? error.retryable
                  : error.retryable ||
                        error.code == 'bridge.host_error' ||
                        error.code == 'spaces.unavailable');
    }
    return accountRead && error is TimeoutException;
  }

  /// A read with a page cursor is never resent: an expired cursor answers
  /// refreshRequired too, and the module restarts from the first page.
  Future<Map<String, Object?>> read(
    Future<Map<String, Object?>> Function() send, {
    bool hasCursor = false,
  }) async {
    try {
      return await send();
    } on BridgeRemoteException catch (error) {
      if (error.code != _refreshCode || hasCursor || !_current()) rethrow;
      reportBridge(error);
    }
    // The transport reads account.getCurrent before each directory request.
    // Limit immediate recovery to one attempt per read; backoff owns failures.
    return send();
  }

  void report(String code, String stage, {String? reason}) =>
      _record(code, stage, _clock.elapsed, reason ?? stage);

  void reportBridge(BridgeClientException error) {
    final code = error.code;
    final relay = _relayCodes.contains(code);
    final stage =
        (relay && code != 'bridge.account_context_required' ||
            error is! BridgeRemoteException)
        ? 'relay'
        : 'host';
    report(
      relay || _hostCodes.contains(code) ? code : 'unknown',
      stage,
      reason: code == 'bridge.mode_changing' || code == 'account.local_mode'
          ? 'mode'
          : stage == 'relay'
          ? 'bridge'
          : 'host',
    );
  }

  CommunityFailure? classify(Object error) {
    if (error is CommunityFailure) {
      if (!error.beforeDispatch ||
          error.code != 'unavailable' ||
          error.reason == 'closed') {
        return null;
      }
      return CommunityFailure(
        _current() ? 'readTransient' : 'identityUnavailable',
      );
    }
    if (error is! BridgeClientException) return null;
    if (error.code == 'bridge.stale_generation') {
      return const CommunityFailure('identityUnavailable');
    }
    // refreshRequired clears the module's cursor and page history; the menu
    // retries it from the first page.
    if (error.code == _refreshCode) {
      return CommunityFailure(
        _current() ? 'refreshRequired' : 'identityUnavailable',
      );
    }
    final retryableUnavailable =
        error.code == 'communities.unavailable' && error.retryable;
    if (!_relayTransientCodes.contains(error.code) &&
        !retryableUnavailable &&
        error.code != credentialTemporarilyUnavailableCode &&
        error.code != 'communities.readTransient') {
      return null;
    }
    return CommunityFailure(
      _current() ? 'readTransient' : 'identityUnavailable',
    );
  }
}
