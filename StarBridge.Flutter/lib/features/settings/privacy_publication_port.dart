abstract interface class PrivacyPublicationPort {
  bool get publicationSupported;
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  });
}

/// Optional push of publication status changes. When supported, the status
/// is re-read on change and only a slow fallback timer remains.
abstract interface class PrivacyPublicationChangePort {
  bool get publicationEventsSupported;
  Stream<void> get publicationChanges;
}

class PrivacyPublicationView {
  const PrivacyPublicationView(
    this.state, {
    this.revision,
    this.firstUseRequired,
    this.errorCode,
    this.consentUnasked,
    this.consentGranted,
    this.grantBlocked,
  });
  final String state;
  final int? revision;
  final String? errorCode;
  // Unknown/older Hosts cannot initiate an automatic consent prompt.
  final bool? firstUseRequired;

  /// True only when the Host confirms this account was never asked about
  /// sharing (D563); null from older Hosts never starts anything.
  final bool? consentUnasked;

  /// True only on the apply reply that itself turned a never-asked consent
  /// on; the one-time notice is never inferred from a later read.
  final bool? consentGranted;

  /// With nothing saved, true when the Host would not grant now (paused,
  /// invisible or a consent record), so the client writes nothing.
  final bool? grantBlocked;

  /// Ordinary organization saves can only reapply an existing sharing choice.
  bool allowsOrganizationApply({bool firstDefault = false}) =>
      !const {'withdrawn', 'withdrawalPending'}.contains(state) &&
      (firstDefault &&
              (firstUseRequired == true ||
                  errorCode == 'privacy_publication.consent_required') ||
          firstUseRequired != true &&
              errorCode != 'privacy_publication.consent_required' &&
              (firstUseRequired == false || state != 'inactive'));

  bool confirmsSharing(int expectedRevision) =>
      state == 'applied' && revision == expectedRevision && errorCode == null;
}
