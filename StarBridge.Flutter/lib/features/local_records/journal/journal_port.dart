import 'dart:async';

import 'journal_models.dart';

abstract interface class JournalPort {
  int get generation;
  Stream<void> get ownerChanges;
  bool get supported;

  /// Omit [month] to use the Host's current month.
  Future<JournalResult<JournalMonth>> month({
    DateTime? month,
    JournalRead? read,
  });
  Future<JournalResult<JournalHistory>> history({JournalRead? read});
}

/// One controller read spans the owner lookup and the journal request.
/// Cancelling it retires only this consumer, even for shared owner lookups.
final class JournalRead {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  Future<void> Function()? _cancel;

  Future<T> track<T>(Future<T> future, Future<void> Function() cancel) async {
    _cancel = cancel;
    try {
      return await future;
    } finally {
      _cancel = null;
    }
  }

  void cancel() {
    _cancelled = true;
    final cancel = _cancel;
    _cancel = null;
    if (cancel != null) unawaited(cancel().catchError((_) {}));
  }
}
