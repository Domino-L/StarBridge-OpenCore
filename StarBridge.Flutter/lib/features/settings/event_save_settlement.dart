import 'event_scope_editor.dart';

enum EventSaveOutcome { saved, conflict, failed, stale, serverUpgradeRequired }

/// Room has no membership; organization scopes include their membership epoch.
typedef EventSaveScope = ({String? code, String? joinedAt});
typedef EventSaveEdit = ({EventSharingChoice before, EventSharingChoice after});

// Transient settlement facts travel with the explicit intent, never its journal.
final eventInvalidScopes = Expando<Set<String?>>();
final eventConflictScopes = Expando<Set<String?>>();
final eventSettledEdits = Expando<Map<String?, EventSharingChoice>>();
final eventSettlementNotices = Expando<bool>();
final eventConflictTermination = Expando<void Function() Function()>();

/// One transient attempt, including the safe retry after an intersected write fails.
final class EventSaveAttempt {
  Map<String?, EventSharingChoice> edits = const {};
  bool conflict = false;
  int? revision;
}

/// Row ordering is not a settings change and must not trigger a write.
bool sameEventSettings(Map<String, Object?> desired, Object? current) {
  if (current is! Map) return false;
  if (EventSharingChoice.fromJson((desired['room'] as Map).cast()) !=
      EventSharingChoice.fromJson((current['room'] as Map).cast())) {
    return false;
  }
  Map<EventSaveScope, EventSharingChoice> rows(Map settings) => {
    for (final row in settings['communities'] as List)
      (
        code: (row['code'] as String).toLowerCase(),
        joinedAt: row['joinedAt'] as String,
      ): EventSharingChoice.fromJson(
        (row['choice'] as Map).cast(),
      ),
  };
  final before = rows(current);
  final after = rows(desired);
  return before.length == after.length &&
      after.entries.every((entry) => before[entry.key] == entry.value);
}

final class EventSaveBasis {
  EventSaveBasis({
    required this.revision,
    required Map<String, String> memberships,
    required Map<String?, EventSharingChoice> choices,
    required Map<String?, EventSharingChoice> edits,
    Map<String?, int> revisions = const {},
  }) : memberships = Map.unmodifiable(memberships),
       choices = Map.unmodifiable(choices),
       edits = Map.unmodifiable(edits),
       revisions = Map.unmodifiable(revisions);

  final int revision;
  final Map<String, String> memberships;
  final Map<String?, EventSharingChoice> choices;
  final Map<String?, EventSharingChoice> edits;
  final Map<String?, int> revisions;

  int? get basisRevision {
    if (edits.isEmpty) return null;
    return edits.keys
        .map((code) => revisions[code] ?? revision)
        .reduce((a, b) => a < b ? a : b);
  }

  EventSaveScope scope(String? code) =>
      (code: code?.toLowerCase(), joinedAt: memberships[code]);
}

final class EventSaveReceipt {
  EventSaveReceipt(
    this.revisionBefore,
    this.revisionAfter,
    Map<EventSaveScope, EventSaveEdit> edits,
  ) : edits = Map.unmodifiable(edits);

  final int revisionBefore, revisionAfter;
  final Map<EventSaveScope, EventSaveEdit> edits;
}

/// Shared by controllers on a session, partitioned by owner (including generation).
final eventSaveLedgers = Expando<EventSaveLedger>();

final class EventSaveLedger {
  EventSaveLedger(this.owner);
  final String owner;
  final receipts = <EventSaveReceipt>[];

  bool confirms(
    EventSaveBasis basis,
    String? code,
    EventSharingChoice current,
    int revision,
  ) {
    var value = basis.choices[code] ?? EventSharingChoice.unconfirmed;
    if (value == current) return true;
    var cursor = basis.revisions[code] ?? basis.revision;
    for (final receipt in receipts) {
      if (receipt.revisionBefore < cursor || receipt.revisionAfter > revision) {
        continue;
      }
      final edit = receipt.edits[basis.scope(code)];
      if (edit == null || edit.before != value) continue;
      value = edit.after;
      cursor = receipt.revisionAfter;
      if (value == current) return true;
    }
    return false;
  }
}
