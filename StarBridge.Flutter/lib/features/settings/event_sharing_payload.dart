import 'community_sharing.dart';
import 'event_save_settlement.dart';
import 'event_scope_editor.dart';

typedef EventExplicitSave = Future<EventSaveOutcome> Function(
  String ownerKey,
  Map<CommunitySharingTarget, EventSharingChoice?> choices,
  Future<EventSaveOutcome> Function(
    void Function(int) observeRevision,
    bool Function() scopeCurrent,
  )
  save,
);

final eventExplicitSave = Expando<EventExplicitSave>();
final eventExplicitBases = Expando<EventSaveBasis>();
final eventExplicitReadbacks =
    Expando<Map<CommunitySharingTarget, EventSharingChoice>>();
final eventExplicitDisplayedChoices =
    Expando<Map<CommunitySharingTarget, EventSharingChoice>>();

enum EventWidening { available, serverUpgradeRequired, unknown }

Map<String, Object?> validateEventSharingPayload(Map<String, Object?> payload) {
  if (payload.length != 3 ||
      !EventWidening.values.any((value) => value.name == payload['widening']) ||
      !const {'active', 'inactive', 'unconfirmed'}.contains(payload['state'])) {
    throw const FormatException();
  }
  final value = (payload['snapshot'] as Map).cast<String, Object?>();
  if (value.length != 6 ||
      value['schemaVersion'] != 1 ||
      value['revision'] is! int ||
      (value['revision'] as int) < 0 ||
      value['publicationEnabled'] is! bool) {
    throw const FormatException();
  }
  if (value['revision'] == 0) {
    if (value['settings'] != null ||
        value['operationId'] != null ||
        value['appliedAt'] != null ||
        value['publicationEnabled'] != false) {
      throw const FormatException();
    }
  } else {
    if (value['operationId'] is! String ||
        !RegExp(r'^[0-9a-fA-F]{32}$')
            .hasMatch(value['operationId'] as String) ||
        value['appliedAt'] is! String ||
        DateTime.tryParse(value['appliedAt'] as String) == null) {
      throw const FormatException();
    }
    final settings = value['settings'] as Map;
    if (settings.length != 2) throw const FormatException();
    EventSharingChoice.fromJson((settings['room'] as Map).cast());
    final rows = settings['communities'] as List;
    final targets = <CommunitySharingTarget>[];
    for (final raw in rows) {
      final row = raw as Map;
      if (row.length != 3) throw const FormatException();
      targets.add(
        CommunitySharingTarget(
          code: row['code'] as String,
          name: row['code'] as String,
          joinedAt: row['joinedAt'] as String,
        ),
      );
      EventSharingChoice.fromJson((row['choice'] as Map).cast());
    }
    CommunitySharingTargets(communities: targets);
  }
  return value;
}
