import '../../features/account/account_models.dart';
import '../../features/direct_messages/direct_message_identity_notice.dart';
import '../../features/direct_messages/direct_messages_module.dart';

/// Why the menu's conversation view is restricted (0.7.4 TODO 29). An
/// identity refusal follows the account projection like the main window; a
/// missing chat target is "not found", which has nothing to do with the
/// account.
Map<String, Object?> menuRestrictedView(
  String? code,
  AccountProjection? account,
) {
  if (code != 'identity_unavailable') return {'state': 'restricted'};
  final notice = directIdentityNotice(
    account?.sessionState,
    notOpened: account?.compatibility.relayAccountFeaturesUnavailable == true,
    error: code,
  );
  return {'state': 'restricted', 'reason': notice.name};
}

/// R1 P2: an identity restriction already on screen follows a new account
/// projection; every other view (forbidden, target_changed, notFound, ready)
/// is returned unchanged.
Map<String, Object?> menuRestrictedFollow(
  Map<String, Object?> view,
  AccountProjection? account,
) {
  const identity = {
    'confirming',
    'recovering',
    'expired',
    'notOpened',
    'signedOut',
  };
  if (view['state'] != 'restricted' || !identity.contains(view['reason'])) {
    return view;
  }
  return menuRestrictedView('identity_unavailable', account);
}

/// Failures that close the conversation instead of keeping it readable.
bool menuRestrictedFailure(Object error) =>
    error is DirectReadFailure &&
    const {
      'identity_unavailable',
      'forbidden',
      'target_changed',
    }.contains(error.code);
