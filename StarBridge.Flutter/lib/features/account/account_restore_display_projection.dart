import 'package:flutter/foundation.dart';

import 'account_models.dart';

// Set once a read shows a remembered account's restore display. Kept after the
// display is withdrawn (timeout, cancel, retirement) and across retries, until
// a read returns an authoritative session snapshot.
final _restoreDisplaySeen = Expando<bool>();

bool restoreDisplaySeen(
  ValueNotifier<AccountProjection> projection, {
  required bool settledBySnapshot,
}) {
  final seen = _restoreDisplaySeen[projection] == true;
  if (settledBySnapshot) _restoreDisplaySeen[projection] = null;
  return seen;
}

void applyAccountRestoreDisplay(
  ValueNotifier<AccountProjection> projection,
  AccountProjection? display, {
  required AccountHostSnapshot? Function() snapshot,
  required bool Function() readInFlight,
}) {
  if (projection.value.displayHandoff != null &&
      display?.displayHandoff == null) {
    final current = projection.value;
    projection.value = snapshot() == null
        ? const AccountProjection.loading().copyWith(
            generation: current.generation,
            operation: current.operation,
          )
        : current.copyWith(clearDisplayHandoff: true);
  }
  if (!readInFlight() || snapshot() != null) return;
  if (display != null) _restoreDisplaySeen[projection] = true;
  if (display != null &&
      (display.generation == projection.value.generation ||
          display.restoring && display.generation > projection.value.generation) &&
      projection.value.sessionState == AccountSessionState.loading) {
    projection.value = display;
  } else if (projection.value.isPreparingDisplay && display == null) {
    projection.value = const AccountProjection.loading().copyWith(
      generation: projection.value.generation,
    );
  }
}
