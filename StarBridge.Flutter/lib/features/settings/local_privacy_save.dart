import '../../platform/bridge/bridge_client_session.dart';
import 'local_privacy_read_helpers.dart';
import 'local_privacy_settings.dart';
import 'official_runtime_privacy_module.dart';
import 'official_runtime_privacy_port.dart';
import 'privacy_publication_port.dart';

abstract interface class LocalPrivacySaveState {
  bool get canEdit;
  bool get dirty;
  bool get officialReconfirmRequired;
  bool get hasSaved;
  LocalPrivacySettings? get draft;
  bool get publicationSupported;
  bool get savedPublicationEnabled;
  PrivacyPublicationView get publicationView;
  bool get publicationObserved;
  int get publicationReadFailures;
  bool get publicationBusy;
  int get revision;
  bool get canEditOfficial;
  OfficialRuntimePrivacySnapshot? get officialScope;
  OfficialRuntimePrivacyModule get officialModule;
  void editOfficialFields(int fields);
}

extension LocalPrivacySaveValidation on LocalPrivacySaveState {
  Future<bool> saveOfficialFirstPrivacyChoice(
    int fields, {
    int? audience,
    required bool automaticDefault,
    required Future<bool> Function({
      required bool officialOnly,
      required bool firstOfficialDefault,
      required bool requireAppliedPublication,
    })
    save,
    required void Function() onPendingEdits,
  }) async {
    if (!canEditOfficial ||
        officialScope?.choiceRequired != true &&
            officialScope?.fleetChanged != true ||
        fields < 0 ||
        fields > 15) {
      return false;
    }
    if (dirty) {
      onPendingEdits();
      return false;
    }
    editOfficialFields(fields);
    if (officialScope!.audienceRankSupported) {
      officialModule.editAudience(fields == 0 ? null : audience);
    }
    final scope = officialScope;
    final result = await save(
      officialOnly: true,
      firstOfficialDefault:
          automaticDefault && officialModule.isFirstDefault(fields, audience),
      requireAppliedPublication: scope?.fleetChanged == true,
    );
    if (!result && identical(scope, officialScope)) officialModule.discard();
    return result;
  }

  bool get canSubmitPrivacyChanges =>
      canEdit &&
      (dirty ||
          officialReconfirmRequired ||
          !hasSaved ||
          publicationSupported &&
              draft?.publicationEnabled == true &&
              const {
                'inactive',
                'withdrawn',
                'failed',
              }.contains(publicationView.state));

  bool get canRetrySavedPrivacyPublication =>
      publicationSupported &&
      canEdit &&
      hasSaved &&
      !dirty &&
      !officialReconfirmRequired && // reapplying it only fails again
      savedPublicationEnabled &&
      const {
        'inactive',
        'withdrawn',
        'failed',
        'reconnecting',
      }.contains(publicationView.state);

  bool confirmsPrivacyDefaultAuthority(int expectedRevision) =>
      revision == expectedRevision &&
      !publicationBusy &&
      savedPublicationEnabled &&
      publicationObserved &&
      publicationReadFailures == 0 &&
      publicationView.firstUseRequired == false &&
      publicationView.confirmsSharing(revision);

  bool canApplySavedOrganizationPrivacy({required bool firstDefault}) =>
      publicationSupported &&
      savedPublicationEnabled &&
      publicationObserved &&
      publicationReadFailures == 0 &&
      publicationView.allowsOrganizationApply(firstDefault: firstDefault);
}

LocalPrivacySettings? prepareLocalPrivacySubmission(
  LocalPrivacySettings kept,
  LocalPrivacySettings? keptSaved, {
  required String? onlyCommunity,
  required bool explicitEditsOnly,
  required LocalPrivacySettings? Function(LocalPrivacySettings)
  bindCommunityChoices,
}) {
  // Bind the saved legacy Fleet grant before replacing one community.
  final base = onlyCommunity != null && keptSaved != null
      ? bindCommunityChoices(keptSaved)
      : keptSaved;
  if (onlyCommunity != null && keptSaved != null && base?.communities == null) {
    return null;
  }
  // Partial page saves must not turn untouched first-use suggestions into
  // consent or grants. Reuse the same field-level rebase as scoped saves.
  final ordinaryDraft = explicitEditsOnly
      ? rebaseFirstPrivacyEdits(emptyPrivacySettings, kept, keptSaved)
      : kept;
  return scopedPrivacySubmission(ordinaryDraft, base, onlyCommunity);
}

void verifyLocalPrivacyLease(
  LocalPrivacySnapshot result,
  OfficialRuntimePrivacySaveReceipt receipt,
) {
  if (result.revision != receipt.revision || result.settings == null) {
    throw const FormatException('Unconfirmed common privacy lease.');
  }
}

void verifyOfficialPrivacySave(
  OfficialRuntimePrivacySnapshot scope,
  OfficialRuntimePrivacySaveReceipt receipt,
  OfficialRuntimePrivacySnapshot submittedOfficial, {
  required OfficialFleetAudience? audience,
  required bool cancelOfficial,
}) {
  if (scope.revision != receipt.revision ||
      scope.savedFields != receipt.fields ||
      audience != null && scope.maximumRankValue != audience.maximumRankValue ||
      !cancelOfficial &&
          (scope.scopeRef != submittedOfficial.scopeRef ||
              scope.sourceRef != submittedOfficial.sourceRef ||
              !scope.savedForCurrentSource ||
              scope.fields != receipt.fields)) {
    throw const BridgeClientException('privacy_local.changed');
  }
}

bool isLocalPrivacyAccountError(Object error) =>
    error is BridgeClientException &&
    const {
      'privacy_local.account_changed',
      'privacy_publication.account_changed',
      'bridge.stale_generation',
    }.contains(error.code);

bool localPrivacySaveNeedsReload(Object error) =>
    error is BridgeClientException &&
    const {
      'privacy_local.conflict',
      'privacy_local.refresh_required',
    }.contains(error.code);
