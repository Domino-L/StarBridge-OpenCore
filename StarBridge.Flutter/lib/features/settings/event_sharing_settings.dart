import '../../platform/bridge/bridge_client_session.dart';
import 'community_sharing.dart';
import 'event_scope_editor.dart';
import 'event_save_settlement.dart';

/// Organizations that moved to the new version leave none to choose here, but
/// sharing with rooms must stay open to be turned off.
Future<CommunitySharingTargets> readEventTargets(
  Future<Map<String, Object?>> directory,
) async {
  try {
    return CommunitySharingTargets.fromJson(await directory);
  } on BridgeClientException catch (error) {
    if (error.code != 'service.retired') rethrow;
    return CommunitySharingTargets(communities: const []);
  }
}

/// Normalize only after the final set of scopes is known (including Host pruning).
bool finalEventPublication(Map settings, bool requested) =>
    requested && hasEffectiveEventSharingScope(settings);

bool confirmsEventSharingSettings(Map sent, Map confirmed, bool requested) =>
    sameEventSettings(sent.cast<String, Object?>(), confirmed) ||
    (!finalEventPublication(confirmed, requested) &&
        !hasEffectiveEventSharingScope(confirmed));

/// Checks persisted scope choices independently of the publication switch.
bool hasEffectiveEventSharingScope(Map settings) =>
    EventSharingChoice.fromJson((settings['room'] as Map).cast())
            .effectiveTypes !=
        0 ||
    (settings['communities'] as List).any(
      (row) =>
          EventSharingChoice.fromJson((row['choice'] as Map).cast())
              .effectiveTypes !=
          0,
    );

/// After any user choice (revision > 0), automatic defaults need an open
/// switch and at least one effective scope on the room or a current
/// membership; a historical all-off snapshot never authorizes new rows.
bool authorizesEventDefaults(Map snapshot, CommunitySharingTargets targets) {
  final settings = snapshot['settings'];
  if (snapshot['publicationEnabled'] != true || settings is! Map) return false;
  bool effective(Object? choice) =>
      EventSharingChoice.fromJson((choice as Map).cast()).effectiveTypes != 0;
  return effective(settings['room']) ||
      (settings['communities'] as List).any((row) =>
          effective(row['choice']) &&
          targets.communities.any((target) =>
              target.code.toLowerCase() ==
                  (row['code'] as String).toLowerCase() &&
              target.joinedAt == row['joinedAt']));
}
