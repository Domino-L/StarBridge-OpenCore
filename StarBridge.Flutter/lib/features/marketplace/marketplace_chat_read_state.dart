import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/presence/account_presence_scope.dart';
import '../../platform/bridge/bridge_account_access.dart';
import '../account/account_models.dart';
import 'marketplace_port.dart';

enum TradeChatAccountPhase {
  unknown,
  confirming,
  recovering,
  ready,
  unavailable,
}

enum TradeChatReadReason { none, recovering, failed }

/// Focus/read need trade.write; refusal does not revoke history permission.
String? tradeChatFocusRefusal(Object error) =>
    error is MarketplaceTradeError &&
        const {
          'marketplace.reauthorize_required',
          'marketplace.forbidden',
        }.contains(error.code)
    ? error.code
    : null;

bool isTradeChatAuthorizationFailure(Object error) =>
    error is MarketplaceTradeError &&
    const {
      'marketplace.forbidden',
      'marketplace.sign_in_required',
      'marketplace.authorization_refused',
      'marketplace.reauthorize_required',
      'account.reauthorization_required',
    }.contains(error.code);

TradeChatAccountPhase tradeChatAccountPhase(AccountSessionState? state) =>
    switch (state) {
      null => TradeChatAccountPhase.unknown,
      AccountSessionState.loading => TradeChatAccountPhase.confirming,
      AccountSessionState.credentialTemporarilyUnavailable =>
        TradeChatAccountPhase.recovering,
      AccountSessionState.signedIn => TradeChatAccountPhase.ready,
      _ => TradeChatAccountPhase.unavailable,
    };

/// Temporary refusals are classified at the port/recovery round, never inferred
/// from an arbitrary loading account projection at display time.
class TradeChatReadState {
  Object? _failure;
  String? get code => switch (_failure) {
    MarketplaceTradeError(:final code) => code,
    _ => null,
  };

  static bool isRecovering(Object error, TradeChatAccountPhase phase) {
    if (phase == TradeChatAccountPhase.unavailable) return false;
    return error is MarketplaceTradeError &&
        isTemporaryAccountCode(error.code);
  }

  TradeChatReadReason reason(TradeChatAccountPhase phase) => _failure == null
      ? TradeChatReadReason.none
      : isRecovering(_failure!, phase)
      ? TradeChatReadReason.recovering
      : TradeChatReadReason.failed;

  void fail(Object error) => _failure = error;
  void clear() => _failure = null;
}

/// Follow the notifier itself: the inherited scope only changes when its
/// notifier is replaced. No account data or credentials are copied here.
class TradeChatAccountAccess {
  TradeChatAccountAccess(this.changed);
  final ValueChanged<TradeChatAccountPhase> changed;
  ValueListenable<AccountProjection>? _account;

  void bind(BuildContext context) {
    final account = AccountPresenceScope.maybeOf(context)?.account;
    if (identical(account, _account)) return;
    _account?.removeListener(_changed);
    _account = account?..addListener(_changed);
    _changed();
  }

  void _changed() =>
      changed(tradeChatAccountPhase(_account?.value.sessionState));

  void dispose() => _account?.removeListener(_changed);
}
