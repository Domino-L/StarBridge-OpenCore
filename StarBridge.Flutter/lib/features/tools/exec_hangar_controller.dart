import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_request_operation.dart';
import 'exec_hangar_port.dart';

enum ExecHangarSaveFailure {
  hostBusy,
  checking,
  unconfirmed,
  notSaved,
  conflict,
}

enum ExecHangarMonitorFailure { hostBusy, unconfirmed }

final class ExecHangarView {
  const ExecHangarView({
    this.snapshot,
    this.busy = false,
    this.readFailed = false,
    this.monitorFailure,
    this.saveFailure,
    this.saveConfirmed = false,
    this.canRebaseDraft = false,
  });
  final ExecHangarSnapshot? snapshot;
  final bool busy, readFailed, saveConfirmed, canRebaseDraft;
  final ExecHangarMonitorFailure? monitorFailure;
  final ExecHangarSaveFailure? saveFailure;
}

final class ExecHangarController extends ValueNotifier<ExecHangarView> {
  ExecHangarController(this.port, {ExecHangarSnapshot? initialSnapshot})
    : super(ExecHangarView(snapshot: initialSnapshot));
  final ExecHangarPort port;
  bool _disposed = false;
  // Retain a failed readback's submission for later comparison, never as a lock.
  ({ExecHangarReminders reminders, int revision, bool conflict})? _pendingSave;

  Future<bool> read({bool refresh = false}) =>
      _run(() => port.read(refresh: refresh));
  Future<bool> save(
    ExecHangarReminders reminders, {
    int? expectedRevision,
  }) async {
    final revision = expectedRevision ?? value.snapshot?.revision;
    if (_disposed || value.busy || revision == null) {
      return false;
    }
    final previous = value.snapshot;
    _pendingSave = null;
    value = ExecHangarView(snapshot: previous, busy: true);
    try {
      final snapshot = await port.save(reminders, revision);
      if (_disposed) return false;
      value = ExecHangarView(snapshot: snapshot, saveConfirmed: true);
      return true;
    } on BridgeRemoteException catch (error) {
      if (_disposed) return false;
      if (error.code == 'bridge.backpressure') {
        value = ExecHangarView(
          snapshot: previous,
          saveFailure: ExecHangarSaveFailure.hostBusy,
        );
        return false;
      }
      return _checkSave(
        reminders,
        revision: revision,
        conflict: error.code == 'execHangar.conflict',
      );
    } catch (_) {
      return _checkSave(reminders, revision: revision);
    }
  }

  Future<bool> _checkSave(
    ExecHangarReminders reminders, {
    required int revision,
    bool conflict = false,
  }) async {
    if (_disposed) return false;
    final previous = value.snapshot;
    _pendingSave = (
      reminders: reminders,
      revision: revision,
      conflict: conflict,
    );
    value = ExecHangarView(
      snapshot: previous,
      busy: true,
      saveFailure: conflict
          ? ExecHangarSaveFailure.conflict
          : ExecHangarSaveFailure.checking,
    );
    try {
      final snapshot = await port.read(refresh: true);
      if (_disposed) return false;
      return _acceptRead(snapshot);
    } catch (_) {
      if (!_disposed) {
        value = ExecHangarView(
          snapshot: previous,
          saveFailure: ExecHangarSaveFailure.unconfirmed,
        );
      }
      return false;
    }
  }

  bool _acceptRead(ExecHangarSnapshot snapshot, {bool monitoring = false}) {
    final submitted = _pendingSave;
    final previous = value.snapshot;
    final monitorCanRebase =
        monitoring &&
        previous != null &&
        _samePreferences(snapshot.reminders, previous.reminders) &&
        submitted?.conflict != true &&
        value.saveFailure != ExecHangarSaveFailure.conflict;
    final confirmed =
        submitted != null &&
        (monitoring
            ? _samePreferences(snapshot.reminders, submitted.reminders)
            : mapEquals(snapshot.reminders.wire, submitted.reminders.wire));
    _pendingSave = null;
    value = ExecHangarView(
      snapshot: snapshot,
      saveConfirmed: confirmed,
      canRebaseDraft:
          monitorCanRebase ||
          (submitted != null &&
              confirmed &&
              !submitted.conflict &&
              submitted.revision == previous?.revision),
      saveFailure: submitted == null
          ? value.saveFailure
          : confirmed
          ? null
          : submitted.conflict
          ? ExecHangarSaveFailure.conflict
          : ExecHangarSaveFailure.notSaved,
    );
    return confirmed;
  }

  // Monitoring commands can change enabled along with the monitoring state.
  bool _samePreferences(ExecHangarReminders a, ExecHangarReminders b) =>
      mapEquals(a.wire..remove('enabled'), b.wire..remove('enabled'));

  void clearSaveFeedback() {
    if (_disposed || value.busy || value.saveFailure == null) return;
    _pendingSave = null;
    value = ExecHangarView(
      snapshot: value.snapshot,
      readFailed: value.readFailed,
      monitorFailure: value.monitorFailure,
    );
  }

  Future<bool> _run(
    Future<ExecHangarSnapshot> Function() action, {
    bool monitoring = false,
  }) async {
    if (_disposed || value.busy) return false;
    final previous = value.snapshot;
    final saveFailure = value.saveFailure;
    value = ExecHangarView(
      snapshot: previous,
      busy: true,
      saveFailure: saveFailure,
    );
    var monitorFailure = ExecHangarMonitorFailure.unconfirmed;
    try {
      ExecHangarSnapshot snapshot;
      try {
        snapshot = await action();
      } on BridgeClientException catch (error) {
        if (!monitoring) rethrow;
        if (error is BridgeRemoteException &&
            error.code == 'bridge.backpressure') {
          monitorFailure = ExecHangarMonitorFailure.hostBusy;
        }
        if (error is! BridgeStaleGenerationException &&
            error is! BridgeTimeoutException &&
            !(error is BridgeRemoteException &&
                (error.code == 'execHangar.committed_unconfirmed' ||
                    error.code == 'execHangar.stale_generation'))) {
          rethrow;
        }
        if (_disposed) return false;
        snapshot = await port.read(refresh: true);
      }
      if (_disposed) return false;
      _acceptRead(snapshot, monitoring: monitoring);
      return true;
    } catch (_) {
      if (!_disposed) {
        value = ExecHangarView(
          snapshot: previous,
          readFailed: !monitoring,
          monitorFailure: monitoring ? monitorFailure : null,
          saveFailure: saveFailure,
        );
      }
      return false;
    }
  }

  Future<bool> monitor(
    ExecHangarAction action, {
    int durationMinutes = 60,
    bool onlyNext = false,
  }) {
    final revision = value.snapshot?.revision;
    return revision == null
        ? Future.value(false)
        : _run(
            () => port.monitor(
              action,
              revision,
              durationMinutes: durationMinutes,
              onlyNext: onlyNext,
            ),
            monitoring: true,
          );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
