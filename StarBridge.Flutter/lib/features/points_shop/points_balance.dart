import 'package:flutter/foundation.dart';

/// What the title bar knows about the player's own citizen points balance.
/// Only the player sees it; it never reaches profiles, visitors or chat.
sealed class PointsBalanceState {
  const PointsBalanceState();
}

/// Not shown: the points service answered 404 (not live yet), or the host
/// cannot read points balances.
final class PointsBalanceHidden extends PointsBalanceState {
  const PointsBalanceHidden();
}

/// Signed out; the entry stays visible, dimmed, and leads to sign-in.
final class PointsBalanceSignedOut extends PointsBalanceState {
  const PointsBalanceSignedOut();
}

/// Read at least once. [stale] is true when the latest refresh failed
/// (offline, timeout, 5xx) and the last known balance is still shown.
final class PointsBalanceKnown extends PointsBalanceState {
  const PointsBalanceKnown(this.balance, {this.stale = false});
  final int balance;
  final bool stale;

  @override
  bool operator ==(Object other) =>
      other is PointsBalanceKnown &&
      other.balance == balance &&
      other.stale == stale;

  @override
  int get hashCode => Object.hash(balance, stale);
}

/// The service exists but nothing has been read this session (offline,
/// timeout, 5xx). Shown as a dim placeholder, never as "no feature".
final class PointsBalanceUnreadable extends PointsBalanceState {
  const PointsBalanceUnreadable();
}

/// Owner of the balance (the host bridge to HK `GET /points`, a later
/// package). The capsule only listens.
abstract interface class PointsBalanceSource {
  ValueListenable<PointsBalanceState> get state;
}

/// Reports service failures to the balance owner, shared by all shop entries.
abstract interface class PointsServiceStatusReporter {
  void reportNotLive({bool sticky = false, bool catalog = false});
}

/// Groups digits as "12,340".
String formatPointsBalance(int value) {
  final digits = value.abs().toString();
  final out = StringBuffer(value < 0 ? '−' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return out.toString();
}
