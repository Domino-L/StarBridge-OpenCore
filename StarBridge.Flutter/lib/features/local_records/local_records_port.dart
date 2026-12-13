import 'package:flutter/foundation.dart';

typedef LocalRecordsData = Map<String, Object?>;

abstract interface class LocalRecordsPort {
  /// A generation is the lifetime of one installed Host account session.
  int get generation;
  Stream<void> get ownerChanges;
  bool get supported;

  Future<LocalRecordsSettings> settings();
  Future<LocalRecordsSettings> setEnabled(bool enabled);
  Future<void> noticeShown(int generation);
  Future<LocalRecordsSummary> summary({DateTimeRangeSelection? range});
  Future<LocalRecordsImport> import(LocalRecordsImportAction action);
}

@immutable
final class LocalRecordsSettings {
  const LocalRecordsSettings({
    required this.enabled,
    required this.gameplayConsent,
    required this.noticePending,
    this.confirmationRequired = false,
  });

  final bool enabled;
  final bool gameplayConsent;
  final bool noticePending;
  final bool confirmationRequired;
}

enum LocalRecordsState { off, empty, ok, unavailable, confirmationRequired }

@immutable
final class LocalRecordsSummary {
  const LocalRecordsSummary(this.state, [this.data = const {}]);

  final LocalRecordsState state;
  final LocalRecordsData data;

  bool get canImport =>
      (state == LocalRecordsState.empty || state == LocalRecordsState.ok) &&
      data['readOnly'] != true;
}

@immutable
final class DateTimeRangeSelection {
  const DateTimeRangeSelection(this.start, this.end);

  final DateTime start;
  final DateTime end;
}

enum LocalRecordsImportAction { start, cancel, status }

@immutable
final class LocalRecordsImport {
  const LocalRecordsImport({
    required this.running,
    this.filesDone,
    this.filesTotal,
    this.lastFinished,
    this.refused,
  });

  final bool running;
  final int? filesDone;
  final int? filesTotal;
  final String? lastFinished;
  final String? refused;
}
