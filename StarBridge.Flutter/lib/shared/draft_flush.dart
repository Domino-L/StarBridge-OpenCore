import 'dart:async';

import 'package:flutter/foundation.dart';

/// One confirmation primitive, shared by full exit and auxiliary reclamation.
Future<void> flushDraftStores(
  Iterable<FutureOr<void> Function()> stores, {
  Duration? timeout,
}) async {
  final work = _flush(stores.toList());
  await (timeout == null ? work : work.timeout(timeout));
}

Future<void> _flush(Iterable<FutureOr<void> Function()> stores) async {
  Object? failure;
  await Future.wait(
    stores.map((flush) async {
      try {
        await flush();
      } catch (error) {
        failure ??= error;
      }
    }),
  );
  if (failure != null) throw failure!;
}

/// Primary engine participants also flush their secondary before confirming.
final class DraftFlushRegistry {
  static final stores = <FutureOr<void> Function()>{};
  static final edits = ValueNotifier<int>(0);
  static void edited() => edits.value++;
  static Future<void> flushAll() => flushDraftStores(stores);
}

final class DraftExitConfirmation {
  Future<bool> confirm({
    Future<void> Function()? flush,
    required Future<void> Function() onFailure,
  }) async {
    try {
      await (flush ?? DraftFlushRegistry.flushAll)();
      return true;
    } catch (_) {
      await onFailure();
      return false;
    }
  }
}
