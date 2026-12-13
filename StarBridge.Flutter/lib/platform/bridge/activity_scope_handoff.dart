import 'package:flutter/foundation.dart';

import 'bridge_client_session.dart';
import 'bridge_envelope.dart';

const activityScopeMethod = 'organizationActivities.setScope';
const activityReadMethod = 'organizationActivities.read';
const activityInvalidatedEvent = 'organizationActivities.invalidated';

bool sameActivityAccount(
  BridgeAccountContext? left,
  BridgeAccountContext? right,
) =>
    left != null &&
    right != null &&
    left.environment == right.environment &&
    left.authority == right.authority &&
    left.subject == right.subject;

/// The existing Host has one activity scope per session. The primary page
/// yields while the menu owns it and registers its own scope when it returns.
final class ActivityScopeHandoff {
  static final _sessions = Expando<ActivityScopeHandoff>();
  static ActivityScopeHandoff of(BridgeClientSession session) =>
      _sessions[session] ??= ActivityScopeHandoff();

  final menuOwnsScope = ValueNotifier(false);
  // The relay borrows the primary window's scope only while its page is shown.
  bool menuRelayed = false;
  Object? scopeOwner;
  Future<void> _tail = Future.value();

  Future<T> changeScope<T>(Future<T> Function() change) {
    final next = _tail.then((_) => change());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }
}
