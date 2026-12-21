import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'bridge_personal_profile_adapter.dart';
import 'personal_profile_edit_groups.dart';
import 'personal_profile_models.dart';
import 'personal_profile_owner_lock.dart';

final class BridgeProfileAutoZone {
  const BridgeProfileAutoZone(this.session);
  final BridgeClientSession session;

  Future<String> localZone() async {
    final response = await session.request('host.getLocalTimeZone');
    return (response.payload['timeZoneId'] as String).trim();
  }

  /// The editor owns its own revision. Use a separate, short-lived read
  /// lease and share the existing per-owner write queue and confirmations.
  Future<bool?> synchronize(
    int generation,
    String zone,
    bool Function() current,
  ) async {
    if (generation != session.activeGeneration || !current()) return null;
    final adapter = BridgePersonalProfileAdapter(session);
    try {
      final profile = await adapter.read();
      final page = profile.presentation;
      final scope = adapter.readScope;
      if (!current() ||
          page == null ||
          scope?.generation != generation ||
          generation != session.activeGeneration ||
          !profile.allowEditing) {
        return null;
      }
      if (page.origins['schedule'] == 'linkedLegacy') return true;
      if (profile.timeZoneLabel.trim() == zone) return false;
      final route = scope!.route;
      final locks = PersonalProfileOwnerLocks.of(session);
      final owner = locks.forOwner(
        BridgeAccountContext(
          environment: route.environment,
          authority: route.authority,
          subject: route.subject,
        ),
        generation,
      );
      final operation = owner.beginSave();
      try {
        if (operation.previous case final previous?) await previous;
        bool allowed() =>
            current() &&
            locks.isCurrent(owner) &&
            owner.confirmationNewerThan(page) == null &&
            session.activeGeneration == generation;
        if (!allowed()) return null;
        final result = await adapter.savePresentation(
          page,
          personalProfileZoneGroup(profile, zone),
          canDispatch: allowed,
        );
        final saved = result.confirmedProfile;
        if (result.outcome != PersonalProfileActionOutcome.completed ||
            saved == null ||
            !locks.isCurrent(owner)) {
          return null;
        }
        owner.confirm(saved);
        locks.notifySave(owner, this);
        return false;
      } finally {
        operation.finish();
      }
    } finally {
      await adapter.close();
    }
  }
}
