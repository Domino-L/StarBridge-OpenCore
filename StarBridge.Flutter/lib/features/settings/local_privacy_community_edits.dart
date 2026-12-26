import 'package:flutter/foundation.dart';

import 'community_sharing.dart';
import 'local_privacy_settings.dart';

/// For an organization he has not answered for. The same moment for all, so it
/// is never taken for a choice of his. No membership can be this old, as the
/// service did not exist yet, and the Host refuses one from before 1970.
/// Written as .NET does, as the receipt of a save is compared to the letter.
const _unanswered = '2000-01-01T00:00:00+00:00';

/// Community choices and legacy grant projection on the local privacy draft.
/// Reads, save authority and publication remain with the controller.
mixin LocalPrivacyCommunityEdits on ChangeNotifier {
  LocalPrivacySettings? get draft;
  CommunitySharingTargets? get communityTargets;
  bool get communityTargetsFailed;
  bool get canEdit;
  bool get hasSaved;
  void edit(LocalPrivacySettings value);

  /// Organizations where switching sharing off has failed so far: still shared
  /// with, or not known.
  List<String> stillShared = const [], maybeShared = const [];
  void showNotStopped(({List<String> shared, List<String> unknown}) names) {
    if (listEquals(names.shared, stillShared) &&
        listEquals(names.unknown, maybeShared)) {
      return;
    }
    stillShared = names.shared;
    maybeShared = names.unknown;
    notifyListeners();
  }

  /// Explicitly bind legacy organization choices to their current membership.
  /// The closed main-fleet feature is separate and receives no authority here.
  LocalPrivacySettings bindCommunityChoices(
    LocalPrivacySettings value, {
    bool preserveExistingOrganizationChoice = true,
  }) {
    final targets = communityTargets;
    if (value.communities != null ||
        targets == null ||
        communityTargetsFailed) {
      return value;
    }
    final primary = targets.communities
        .where((t) => t.code == targets.primaryFleetCode)
        .firstOrNull;
    return value.copyWith(
      communities: [
        if (primary != null && preserveExistingOrganizationChoice)
          CommunitySharingScope(
            code: primary.code,
            joinedAt: primary.joinedAt,
            fields: value.fleetFields & 15,
            administratorsCanView: value.fleetAdministratorsCanView,
            allMembersCanView: value.fleetAllMembersCanView,
            visibilityGroupIds: value.fleetVisibilityGroupIds,
          ),
      ],
    );
  }

  /// [value] before the answer for one organization is put in. He has answered
  /// for none, so each is left like an organization he was in before: nothing
  /// is shared, and he is asked with nothing ticked. The limits he had stay
  /// with the organization they were for.
  LocalPrivacySettings leaveCommunitiesUnanswered(LocalPrivacySettings value) {
    final targets = communityTargets;
    if (value.communities != null ||
        targets == null ||
        communityTargetsFailed) {
      return value;
    }
    return value.copyWith(
      communities: [
        for (final target in targets.communities)
          CommunitySharingScope(
            code: target.code,
            joinedAt: _unanswered,
            fields: 0,
            administratorsCanView:
                target.code == targets.primaryFleetCode &&
                value.fleetAdministratorsCanView,
            allMembersCanView:
                target.code != targets.primaryFleetCode ||
                value.fleetAllMembersCanView,
            visibilityGroupIds: target.code == targets.primaryFleetCode
                ? value.fleetVisibilityGroupIds
                : const [],
          ),
      ],
    );
  }

  void openCommunityChoices() {
    if (canEdit) edit(leaveCommunitiesUnanswered(draft!));
  }

  void enableCommunityChoices() {
    if (canEdit) {
      edit(
        bindCommunityChoices(
          draft!,
          preserveExistingOrganizationChoice: hasSaved,
        ),
      );
    }
  }

  bool editCommunity(CommunitySharingScope value) {
    if (!canEdit ||
        draft?.communities == null ||
        communityTargetsFailed ||
        !(communityTargets?.communities.any((t) => t.matches(value)) ??
            false)) {
      return false;
    }
    edit(
      draft!.copyWith(
        communities: [
          // Rows for no current membership stay: they share nothing, and tell
          // that he is still to be asked, and with nothing ticked.
          ...draft!.communities!.where(
            (s) => s.code.toLowerCase() != value.code.toLowerCase(),
          ),
          value,
        ],
      ),
    );
    return true;
  }

  List<CommunitySharingTarget> get unconfirmedCommunities =>
      draft == null || communityTargetsFailed
      ? const []
      : (communityTargets?.communities ?? const [])
            .where(
              (target) => !(draft!.communities?.any(target.matches) ?? false),
            )
            .toList();
}
