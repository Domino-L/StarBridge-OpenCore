import 'package:flutter/foundation.dart';

import '../../app/presence/manual_presence.dart';
import 'local_privacy_controller.dart';

/// Display projection only. The Host remains the authority at send time.
final sharingConsentViews = Expando<SharingConsentView>();

void bindSharingConsentViews(
  LocalPrivacyController? privacy,
  Iterable<Object?> owners,
  ManualPresenceController? presence,
) {
  if (privacy == null) return;
  final view = SharingConsentView(privacy, presence: presence);
  for (final owner in owners) {
    if (owner != null) sharingConsentViews[owner] = view;
  }
}

String? sharingBlockedKey(String? code) => switch (code) {
  'privacy_publication.consent_required' => 'privacy.sharingBlocked.consent',
  'privacy_local.sharing_paused' => 'privacy.sharingBlocked.paused',
  'privacy_local.invisible' => 'privacy.sharingBlocked.invisible',
  _ => null,
};

final class SharingConsentView {
  SharingConsentView(this.privacy, {this.presence});

  final LocalPrivacyController privacy;
  final ManualPresenceController? presence;
  late final Listenable changes = Listenable.merge([privacy, ?presence]);

  String? get blockedKey {
    final view = privacy.publicationView;
    final reason = sharingBlockedKey(view.errorCode);
    if (reason == 'privacy.sharingBlocked.consent' ||
        privacy.publicationObserved && view.firstUseRequired == true) {
      return 'privacy.sharingBlocked.consent';
    }
    if (reason == 'privacy.sharingBlocked.paused' ||
        privacy.savedSettings?.publicationEnabled == false ||
        privacy.publicationObserved &&
            const {'withdrawn', 'withdrawalPending'}.contains(view.state)) {
      return 'privacy.sharingBlocked.paused';
    }
    if (reason == 'privacy.sharingBlocked.invisible' ||
        presence?.snapshot.confirmedMode == PresenceVisibility.invisible) {
      return 'privacy.sharingBlocked.invisible';
    }
    return null;
  }
}
