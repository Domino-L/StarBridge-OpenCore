import 'event_scope_editor.dart';
import 'event_sharing_controller.dart';
import 'event_save_settlement.dart';
import 'sharing_consent_view.dart';

extension EventInstantEditor on EventSharingController {
  Map<String?, EventSharingChoice> get editorChoices => changes.value({
    null: choice(null),
    for (final target in targets?.communities ?? [])
      target.code: choice(target.code),
  });

  bool get editorReady =>
      snapshot != null && targets != null && (canEdit || changes.busy);

  void editChoice(String? code, EventSharingChoiceEdit apply) =>
      editChoices({code: apply});

  void editChoices(Map<String?, EventSharingChoiceEdit> edits) {
    if (!editorReady) return;
    final owner = accountKey;
    final memberships = {
      for (final target in targets!.communities) target.code: target.joinedAt,
    };
    final revision = snapshot!['revision'] as int;
    final original = {
      null: choice(null),
      for (final code in memberships.keys) code: choice(code),
    };
    final displayed = editorChoices;
    final field = edits.length != 1
        ? 'suggestion'
        : () {
            final entry = edits.entries.single;
            final before = displayed[entry.key]!;
            final after = entry.value(before);
            return 'event-${entry.key}-${before.enabled != after.enabled ? 'enabled' : before.selectedTypes ^ after.selectedTypes}';
          }();
    changes.change(
      (values) => {
        ...values,
        for (final entry in edits.entries)
          if (values.containsKey(entry.key))
            entry.key: entry.value(values[entry.key]!),
      },
      () async {
        if (accountKey != owner) {
          return 'settings.privacy.suggestion.savedElsewhere';
        }
        // Finish an already running read before admitting this CAS operation.
        if (busy) await refresh();
        if (!canEdit) {
          await refresh();
          if (!canEdit) {
            return sharingBlockedKey(error) ??
                'settings.privacy.events.unavailable';
          }
        }
        final desired = {
          for (final entry in edits.entries)
            entry.key: entry.value(
              entry.key == null ||
                      targets!.communities.any(
                        (row) =>
                            row.code == entry.key &&
                            row.joinedAt == memberships[entry.key],
                      )
                  ? choice(entry.key)
                  : original[entry.key]!,
            ),
        };
        final attempt = EventSaveAttempt();
        final outcome = await saveChoicesOutcome(
          desired,
          omitUnconfirmedCommunities: true,
          displayedCodes: memberships.keys,
          basis: EventSaveBasis(
            revision: revision,
            memberships: memberships,
            choices: original,
            edits: desired,
          ),
          attempt: attempt,
        );
        if (outcome == EventSaveOutcome.conflict || attempt.conflict) {
          eventSettlementNotices[session] = null;
          return 'settings.privacy.events.settlementConflict';
        }
        return outcome == EventSaveOutcome.saved
            ? null
            : sharingBlockedKey(error) ??
                  (outcome == EventSaveOutcome.serverUpgradeRequired
                      ? 'settings.privacy.events.serverUpgradeRequired'
                      : 'settings.privacy.events.unavailable');
      },
      field: field,
    );
  }
}
