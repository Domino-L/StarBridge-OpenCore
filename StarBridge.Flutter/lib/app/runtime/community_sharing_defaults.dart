import '../../features/settings/community_sharing.dart';
import '../../features/settings/local_privacy_controller.dart';

bool canApplyCommunitySharingDefaults(
  LocalPrivacyController privacy, {
  required bool Function() ready,
  required bool disposed,
}) =>
    !disposed &&
    ready() &&
    privacy.canEdit &&
    !privacy.communityTargetsFailed &&
    privacy.savedSettings?.communities != null &&
    privacy.savedPublicationEnabled &&
    privacy.publicationObserved &&
    privacy.publicationReadFailures == 0 &&
    privacy.publicationView.firstUseRequired == false &&
    privacy.publicationView.confirmsSharing(privacy.revision);

bool allowsCommunitySharingDefault(
  LocalPrivacyController privacy,
  CommunitySharingTarget target,
) =>
    !(privacy.savedSettings?.communities?.any(
          (scope) => target.matches(scope) && scope.fields == 0,
        ) ??
        true);
