import 'package:flutter/foundation.dart';

enum BatchStatus {
  success,
  partial,
  failure,
  reconfirm,
  pending,
  skipped,
  unsent,
}

typedef BatchReceipt = ({String label, BatchStatus status, String reason});
typedef BatchResult = ({
  BatchStatus status,
  String reason,
  Map<String, BatchReceipt> receipts,
});

BatchResult summarizeBatch(Map<String, BatchReceipt> receipts) {
  final states = receipts.values.map((r) => r.status).toSet();
  final status = states.length == 1
      ? states.single
      : states.contains(BatchStatus.success)
      ? BatchStatus.partial
      : [
          BatchStatus.pending,
          BatchStatus.failure,
          BatchStatus.reconfirm,
          BatchStatus.skipped,
          BatchStatus.unsent,
        ].firstWhere(states.contains);
  return (
    status: status,
    reason: receipts.length == 1 ? receipts.values.single.reason : '',
    receipts: Map<String, BatchReceipt>.unmodifiable(receipts),
  );
}

typedef BatchWrite = Future<BatchResult> Function(
  String ref,
  bool Function() active,
);
BatchResult batchResult(BatchStatus status, [String reason = '']) =>
    (status: status, reason: reason, receipts: const <String, BatchReceipt>{});

/// A stopped run never restarts by itself. Only receipts and display names
/// need to survive a tab change, not the roster or the queue of callbacks.
class MemberBatchController extends ChangeNotifier {
  final names = <String, String>{};
  final results = <String, BatchResult>{};
  bool busy = false, _closed = false;
  int _run = 0;
  Set<String> refs(BatchStatus status) => {
    for (final entry in results.entries)
      if (entry.value.status == status) entry.key,
  };
  void stop() {
    _run++;
  }

  void clear() {
    stop();
    names.clear();
    results.clear();
  }

  Future<void> start(
    Map<String, String> targets,
    Map<String, String> locked,
    BatchWrite write,
  ) async {
    if (busy || _closed) return;
    clear();
    names.addAll(targets);
    for (final ref in names.keys) {
      results[ref] = locked.containsKey(ref)
          ? batchResult(BatchStatus.skipped, locked[ref]!)
          : batchResult(BatchStatus.unsent);
    }
    await _process(refs(BatchStatus.unsent), write);
  }

  Set<String> get retryable => {
    for (final e in results.entries)
      if (e.value.status == BatchStatus.failure ||
          e.value.status == BatchStatus.partial &&
              e.value.receipts.values.any(
                (r) => r.status == BatchStatus.failure,
              ) &&
              !e.value.receipts.values.any(
                (r) => r.status == BatchStatus.pending,
              ))
        e.key,
  };
  Future<void> retry(BatchWrite write) => _process(retryable, write);
  Future<void> _process(Set<String> targets, BatchWrite write) async {
    if (busy || _closed) return;
    final run = ++_run;
    bool active() => !_closed && run == _run;
    busy = true;
    notifyListeners();
    final queue = targets.iterator;
    Future<void> worker() async {
      while (active() && queue.moveNext()) {
        final ref = queue.current;
        BatchResult result;
        try {
          result = await write(ref, active);
        } on Object {
          result = batchResult(BatchStatus.pending);
        }
        if (_closed || !names.containsKey(ref)) return;
        results[ref] = result;
        notifyListeners();
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
    busy = false;
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    clear();
    super.dispose();
  }
}

/// Created for one explicit selection and operation. Preparation can read
/// per-target capabilities but must not submit a mutation.
class MemberBatchPlan {
  MemberBatchPlan({
    required this.names,
    required this.locked,
    required this.options,
    required this.write,
    this.prepare,
    this.dispose,
    this.finish,
  });
  final Map<String, String> names, locked, options;
  final Future<void> Function(String, bool Function())? prepare;
  final Future<BatchResult> Function(String, Set<String>, bool Function())
  write;
  final VoidCallback? dispose;
  final Future<void> Function()? finish;
}
