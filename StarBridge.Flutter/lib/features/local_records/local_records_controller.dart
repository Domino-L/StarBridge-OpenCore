import 'dart:async';

import 'package:flutter/foundation.dart';

import 'local_records_port.dart';

final class LocalRecordsController extends ChangeNotifier {
  LocalRecordsController(this.port) {
    _ownerChanges = port.ownerChanges.listen((_) {
      _epoch++;
      _poll?.cancel();
      summary = null;
      importStatus = null;
      range = null;
      failed = false;
      busy = false;
      importFailed = false;
      _update(() async {
        await _read();
        await _resumeImport();
      });
    });
  }

  final LocalRecordsPort port;
  late final StreamSubscription<void> _ownerChanges;
  Timer? _poll;
  int _epoch = 0;
  bool _disposed = false;

  LocalRecordsSummary? summary;
  LocalRecordsImport? importStatus;
  DateTimeRangeSelection? range;
  bool busy = false;
  bool failed = false;
  bool importFailed = false;

  Future<void> load({DateTimeRangeSelection? selection}) {
    if (_disposed || busy) return Future.value();
    range = selection ?? range;
    return _update(() async {
      await _read();
      await _resumeImport();
    });
  }

  Future<void> changeImport(LocalRecordsImportAction action) async {
    if (_disposed || busy || summary?.canImport != true) return;
    _poll?.cancel();
    await _update(() => _readImport(action), importing: true);
  }

  Future<void> _read() async {
    final epoch = _epoch;
    final generation = port.generation;
    final result = await port.summary(range: range);
    if (!_current(epoch, generation)) return;
    summary = result;
    if (!result.canImport) {
      _poll?.cancel();
      importStatus = null;
      importFailed = false;
    }
  }

  Future<void> _resumeImport() async {
    final info = summary?.data['import'];
    if (summary?.canImport != true || info is! LocalRecordsData) return;
    if (info['running'] == true) {
      await _readImport(LocalRecordsImportAction.status);
    } else {
      importStatus ??= LocalRecordsImport(
        running: false,
        lastFinished: info['lastFinished'] as String?,
      );
    }
  }

  Future<void> _readImport(LocalRecordsImportAction action) async {
    final epoch = _epoch;
    final generation = port.generation;
    final status = await port.import(action);
    if (!_current(epoch, generation)) return;
    importStatus = status;
    if (status.running) {
      _schedulePoll();
    } else if (status.refused == null || status.refused == 'off') {
      await _read();
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    _poll = Timer(const Duration(seconds: 1), () {
      if (_disposed || summary?.canImport != true) return;
      if (busy) {
        _schedulePoll();
        return;
      }
      _update(
        () => _readImport(LocalRecordsImportAction.status),
        importing: true,
      );
    });
  }

  Future<void> _update(
    Future<void> Function() run, {
    bool importing = false,
  }) async {
    if (_disposed) return;
    final epoch = _epoch;
    final generation = port.generation;
    busy = true;
    if (importing) {
      importFailed = false;
    } else {
      failed = false;
    }
    notifyListeners();
    try {
      await run();
    } on Object {
      if (_current(epoch, generation)) {
        if (importing) {
          importFailed = true;
        } else {
          failed = true;
          summary = null;
        }
      }
    } finally {
      if (_current(epoch, generation)) {
        busy = false;
        notifyListeners();
      }
    }
  }

  bool _current(int epoch, int generation) =>
      !_disposed && _epoch == epoch && port.generation == generation;

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    unawaited(_ownerChanges.cancel());
    super.dispose();
  }
}
