import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_local_privacy.dart';
import 'local_privacy_port.dart';
import 'local_privacy_settings.dart';
import 'privacy_publication_port.dart';
import 'community_sharing.dart';
import 'community_member_sharing.dart';
import 'official_runtime_privacy_port.dart';
import 'official_runtime_privacy_module.dart';
import 'local_privacy_official_edits.dart';
import 'local_privacy_community_edits.dart';
import 'local_privacy_community_members.dart';
import 'privacy_publication_monitor.dart';
import 'local_privacy_read_helpers.dart';
import 'coalesced_read.dart';
import 'local_privacy_save.dart';
import 'organization_privacy_editor.dart';

enum LocalPrivacyStatus { initial, loading, ready, unavailable, signedOut }
enum CommunityTargetsFailure { none, serviceUnavailable, retryable }

/// Owns one account's draft; invalidation discards it before any new read starts.
final class LocalPrivacyController extends ChangeNotifier
    with LocalPrivacyOfficialEdits, LocalPrivacyCommunityEdits
    implements LocalPrivacySaveState {
  LocalPrivacyController(this._port)
    : _official = OfficialRuntimePrivacyModule(_port) {
    _subscription = _port.invalidations.listen((_) {
      _epoch++;
      _snapshot = null;
      draft = null;
      saving = false;
      _saveToken = null;
      _finishBackgroundReads();
      errorKey = null;
      publicationView = const PrivacyPublicationView('inactive');
      publicationObserved = false;
      publicationReadFailures = 0;
      publicationBusy = false;
      status = LocalPrivacyStatus.initial;
      communityTargets = null;
      _pendingTargetNames.clear();
      communityDefaultsApplied.clear();
      communityTargetsFailed = false;
      communityTargetsFailure = CommunityTargetsFailure.none;
      _settingsReading = false;
      _official.retire(saving: false);
      notifyListeners();
      if (_opened || _publicationMonitors > 0) unawaited(refresh());
    });
    if (_port case final OfficialRuntimePrivacyPort official) {
      _officialSubscription = official.officialRuntimePrivacyInvalidations
          .listen((_) {
            _official.retireUnder(saving, publicationBusy);
            notifyListeners();
            if (_opened && !saving && !publicationBusy) {
              unawaited(refreshOfficialRuntimePrivacy());
            }
          });
    }
  }
  final LocalPrivacyPort _port;
  late final organizationPrivacy = OrganizationPrivacyEditor(this, _port);
  VoidCallback? requestCommunityConfirmation;
  final communitySharingUnsaved = ValueNotifier(false);
  final communityDefaultsApplied = <String>{};
  void recordCommunityDefaultsApplied(String name) {
    if (communityDefaultsApplied.add(name)) notifyListeners();
  }

  bool get locationConfidenceSupported =>
      _port is LocationConfidencePrivacyPort &&
      (_port as LocationConfidencePrivacyPort).locationConfidenceSupported;
  late final StreamSubscription<void> _subscription;
  LocalPrivacySnapshot? _snapshot;
  @override
  LocalPrivacySettings? draft;
  LocalPrivacyStatus status = LocalPrivacyStatus.initial;
  String? errorKey;
  bool saving = false;
  bool needsReload = false;
  bool _opened = false;
  bool _disposed = false;
  final OfficialRuntimePrivacyModule _official;
  StreamSubscription<void>? _officialSubscription;
  @override
  OfficialRuntimePrivacyModule get officialModule => _official;

  Future<void> refreshOfficialRuntimePrivacy() async {
    if (_disposed ||
        !officialRuntimePrivacySupported ||
        saving ||
        publicationBusy ||
        _settingsReading ||
        officialScopeReading ||
        status != LocalPrivacyStatus.ready) {
      return;
    }
    final epoch = _epoch;
    final read = _official.refresh(revision);
    notifyListeners();
    final result = await read;
    if (!_current(epoch) || result == OfficialPrivacyRefreshResult.retired) {
      return;
    }
    if (result == OfficialPrivacyRefreshResult.conflict) {
      needsReload = true;
      errorKey = 'privacy.local.conflict';
    }
    notifyListeners();
  }

  @override
  CommunitySharingTargets? communityTargets;
  final _pendingTargetNames = <String, String>{};
  void renameCommunity(String code, String name) {
    if (_disposed) return;
    if (_targets.active) _pendingTargetNames[code] = name;
    communityTargets = communityTargets?.renamed(code, name);
    notifyListeners();
  }

  @override
  bool communityTargetsFailed = false;
  CommunityTargetsFailure communityTargetsFailure =
      CommunityTargetsFailure.none;
  final _targets = CoalescedRead();
  bool _settingsReading = false;
  Completer<void>? _settingsReadDone;
  bool _publicationReading = false;
  Completer<void>? _publicationReadDone;
  Object? _saveToken;
  void _finishBackgroundReads() {
    _targets.retire();
    _settingsReadDone?.complete();
    _settingsReadDone = null;
    _publicationReadDone?.complete();
    _publicationReadDone = null;
    _publicationReading = false;
  }

  late final _communityMembers = LocalPrivacyCommunityMembers(_port);
  bool get communitySharingSupported =>
      _port is CommunitySharingPort &&
      (_port as CommunitySharingPort).communitySharingSupported;
  int _epoch = 0;
  Timer? _targetsTimer;
  @override
  bool publicationBusy = false;
  @override
  bool publicationObserved = false;
  @override
  int publicationReadFailures = 0;
  int _publicationMonitors = 0;
  @override
  bool get savedPublicationEnabled =>
      _snapshot?.settings?.publicationEnabled == true;
  /// Receipts confirm saved publication only; drafts never activate grants.
  bool get savedCommunityChoicesPending => hasPendingCommunityChoices(
    _snapshot?.settings,
    communityTargets,
    supported: communitySharingSupported,
    failed: communityTargetsFailed,
  );

  @override
  PrivacyPublicationView publicationView = const PrivacyPublicationView(
    'inactive',
  );
  @override
  bool get publicationSupported =>
      _port is PrivacyPublicationPort &&
      (_port as PrivacyPublicationPort).publicationSupported;
  @override
  int get revision => _snapshot?.revision ?? 0;
  int get scopeEpoch => _epoch;
  bool get communityMemberSharingSupported => _communityMembers.supported;

  Future<List<CommunitySharingMember>> readCommunityMembers(
    CommunitySharingScope scope,
  ) {
    final epoch = _epoch;
    return _communityMembers.read(
      scope,
      isCurrent: () =>
          _current(epoch) &&
          canEdit &&
          (communityTargets?.communities.any(
                (target) => target.matches(scope),
              ) ??
              false),
    );
  }

  @override
  bool get hasSaved => _snapshot?.settings != null;
  LocalPrivacySettings? get savedSettings => _snapshot?.settings;
  @override
  bool get canEdit =>
      status == LocalPrivacyStatus.ready &&
      !saving &&
      !needsReload &&
      !publicationBusy;
  bool get _ordinaryDirty => privacySettingsDiffer(draft, _snapshot?.settings);
  @override
  bool get dirty => _ordinaryDirty || officialDirty;
  bool get canSave =>
      _saveToken == null && !officialScopeReading && canSubmitPrivacyChanges;

  void open() {
    _opened = true;
    _targetsTimer ??= Timer.periodic(const Duration(seconds: 15), (_) async {
      if (draft == null && status != LocalPrivacyStatus.ready) {
        await refresh();
      } else {
        await refresh(silently: true);
        if (_opened && !_disposed) await refreshCommunityTargets();
      }
    });
    _startPublicationTimer();
    if (status == LocalPrivacyStatus.initial) unawaited(refresh());
  }

  void closeEditor() {
    _opened = false;
    if (_publicationMonitors == 0) _stopPublicationMonitoring();
    _targetsTimer?.cancel();
    _targetsTimer = null;
    stopAccountWait();
  }

  /// Read-only app chrome and the editor share one account-bound status timer.
  VoidCallback monitorPublication() {
    if (_disposed) return () {};
    _publicationMonitors++;
    _startPublicationTimer();
    if (status == LocalPrivacyStatus.initial) {
      unawaited(refresh());
    } else {
      unawaited(refreshPublication());
    }
    var released = false;
    return () {
      if (released) return;
      released = true;
      _publicationMonitors--;
      if (!_opened && _publicationMonitors == 0) _stopPublicationMonitoring();
    };
  }

  late final _publicationMonitor = PrivacyPublicationMonitor(
    _port,
    _readPublicationStatus,
  );
  void _readPublicationStatus() {
    if (_disposed) return;
    if (status == LocalPrivacyStatus.initial ||
        status == LocalPrivacyStatus.unavailable) {
      unawaited(refresh());
    } else {
      unawaited(refreshPublication());
    }
  }

  void _startPublicationTimer() {
    if (publicationSupported) _publicationMonitor.start();
  }

  void _stopPublicationMonitoring() => _publicationMonitor.stop();

  Future<bool> refresh({bool silently = false}) async {
    if (_disposed ||
        saving ||
        publicationBusy ||
        _publicationReading ||
        _settingsReading) {
      return false;
    }
    if (silently &&
        (status != LocalPrivacyStatus.ready ||
            dirty ||
            _targets.active ||
            _communityMembers.isReading)) {
      return false;
    }
    var epoch = silently ? _epoch : ++_epoch;
    final originalDraft = draft;
    final originalRevision = _snapshot?.revision;
    final completed = Completer<void>();
    _settingsReadDone = completed;
    _settingsReading = true;
    _targets.retire();
    if (!silently) {
      publicationObserved = false;
      publicationReadFailures = 0;
      status = LocalPrivacyStatus.loading;
      draft = null;
      _snapshot = null;
    }
    if (!silently) {
      errorKey = null;
      needsReload = false;
      notifyListeners();
    }
    try {
      final result = await _port.read();
      if (!_current(epoch)) return false;
      // Same-revision renewal keeps an open confirmation.
      if (silently && result.revision != _snapshot?.revision) epoch = ++_epoch;
      errorKey = null;
      needsReload = false;
      // Reading renews save authority, not authority to replace a new draft.
      final preserveDraft = silently && (draft != originalDraft || saving);
      final same = result.revision == originalRevision;
      if (preserveDraft && !same) {
        needsReload = true;
        errorKey = 'privacy.local.conflict';
      } else {
        _snapshot = result;
        // Same-revision silent reads keep the draft: open editors compare it.
        if (!preserveDraft && !(silently && draft != null && same)) {
          draft = result.settings ?? LocalPrivacySettings.editorDefaults;
        }
      }
      status = LocalPrivacyStatus.ready;
      hasReadOnce = true;
    } catch (error) {
      if (!_current(epoch)) return false;
      if (isLocalPrivacyAccountError(error)) {
        status = LocalPrivacyStatus.signedOut;
        draft = null;
        _snapshot = null;
      } else if (silently) {
        // Read failed: keep the display, block writes until a good read.
        needsReload = true;
      } else {
        status = LocalPrivacyStatus.unavailable;
      }
      errorKey = localPrivacyFailureKey(error, 'privacy.local.readFailed');
    } finally {
      if (_current(epoch)) _settingsReading = false;
      if (identical(_settingsReadDone, completed)) {
        _settingsReadDone = null;
      }
      if (!completed.isCompleted) completed.complete();
    }
    notifyListeners();
    if (status != LocalPrivacyStatus.ready) return false;
    await refreshPublication();
    final directory = await refreshCommunityTargets();
    await refreshOfficialRuntimePrivacy();
    return directory && !needsReload;
  }

  Future<bool> refreshCommunityTargets() async {
    if (_disposed ||
        !communitySharingSupported ||
        _settingsReading ||
        status != LocalPrivacyStatus.ready) {
      return false;
    }
    final epoch = _epoch;
    // A request during a round waits only for the next shared round.
    await _targets.run(
      () async {
        _pendingTargetNames.clear();
        try {
          final result = await (_port as CommunitySharingPort)
              .readCommunityTargets();
          if (!_current(epoch)) return;
          communityTargets = withTargetNames(result, _pendingTargetNames);
          communityTargetsFailed = false;
          communityTargetsFailure = CommunityTargetsFailure.none;
        } catch (error) {
          if (!_current(epoch)) return;
          communityTargetsFailed = true;
          communityTargetsFailure = communityScopesUnavailable(error)
              ? CommunityTargetsFailure.serviceUnavailable
              : CommunityTargetsFailure.retryable;
        }
      },
      current: () => _current(epoch),
      allowed: () =>
          communitySharingSupported &&
          !_settingsReading &&
          status == LocalPrivacyStatus.ready,
    );
    if (_current(epoch)) notifyListeners();
    return _current(epoch) &&
        !_settingsReading &&
        status == LocalPrivacyStatus.ready &&
        !communityTargetsFailed;
  }

  Future<void> refreshPublication() => _publication('status');
  Future<bool> refreshPublicationForDefault() async {
    final epoch = _epoch;
    if (_publicationReadDone case final pending?) {
      await pending.future;
      return _current(epoch) &&
          publicationObserved &&
          publicationReadFailures == 0;
    }
    return await _publication('status') != null;
  }

  bool get canRetryPublication => canRetrySavedPrivacyPublication;
  Future<PrivacyPublicationView?> applyPublication({bool unasked = false}) =>
      _publication(unasked ? 'applyGrantingUnasked' : 'apply');
  Future<void> stopPublication() => _publication('stop');
  Future<PrivacyPublicationView?> _publication(
    String action, {
    bool ignoreDraft = false,
    bool firstOfficialDefault = false,
  }) async {
    if (_disposed ||
        !publicationSupported ||
        publicationBusy ||
        (action == 'status' && _publicationReading) ||
        _settingsReading ||
        saving ||
        status != LocalPrivacyStatus.ready ||
        (action.startsWith('apply') &&
            (dirty && !ignoreDraft ||
                needsReload ||
                !hasSaved && action != 'applyGrantingUnasked'))) {
      return null;
    }
    final epoch = _epoch;
    final reading = action == 'status';
    final priorRead = _publicationReadDone;
    final completed = reading ? Completer<void>() : null;
    if (reading) {
      _publicationReading = true;
      _publicationReadDone = completed;
    } else {
      publicationBusy = true;
      notifyListeners();
    }
    try {
      if (!reading && priorRead != null) {
        await priorRead.future;
        if (!_current(epoch) || needsReload) return null;
      }
      final result = await (_port as PrivacyPublicationPort).publication(
        action,
        revision: revision,
        firstOfficialDefault: firstOfficialDefault,
      );
      if (_current(epoch)) {
        publicationView = result;
        publicationObserved = true;
        publicationReadFailures = 0;
        return result;
      }
    } catch (error) {
      if (_current(epoch)) {
        if (isLocalPrivacyAccountError(error)) {
          status = LocalPrivacyStatus.signedOut;
          draft = null;
          _snapshot = null;
          _official.retire(saving: false);
          publicationView = const PrivacyPublicationView('inactive');
          publicationObserved = false;
          publicationReadFailures = 0;
        } else if (reading && !localPrivacyOwnerUnavailable(error)) {
          // A lost status read is not a failed remote publication.
          publicationReadFailures++;
        } else {
          publicationObserved = true;
          if (localPrivacyOwnerUnavailable(error)) publicationReadFailures = 0;
          publicationView = privacyPublicationFailureView(error);
        }
      }
    } finally {
      if (_current(epoch)) {
        if (reading) {
          _publicationReading = false;
        } else {
          publicationBusy = false;
        }
        notifyListeners();
      }
      if (completed != null) {
        if (identical(_publicationReadDone, completed)) {
          _publicationReadDone = null;
        }
        if (!completed.isCompleted) completed.complete();
      }
    }
    return null;
  }

  @override
  void edit(LocalPrivacySettings value) {
    if (!canEdit) return;
    draft = value;
    errorKey = null;
    notifyListeners();
  }

  void discard() {
    if (_disposed || saving || publicationBusy) return;
    draft = _snapshot == null
        ? null
        : _snapshot!.settings ?? LocalPrivacySettings.editorDefaults;
    _official.discard();
    errorKey = needsReload ? 'privacy.local.conflict' : null;
    notifyListeners();
  }

  /// First fleet choices save only their scope, never unrelated editor defaults.
  Future<bool> confirmOfficialFirstChoice(
    int fields, {
    int? audience,
    bool automaticDefault = false,
  }) => saveOfficialFirstPrivacyChoice(
    fields,
    audience: audience,
    automaticDefault: automaticDefault,
    save: _save,
    onPendingEdits: () {
      errorKey = 'privacy.official.pendingEdits';
      notifyListeners();
    },
  );

  Future<bool> save({
    bool refreshStatus = true,
    bool explicitEditsOnly = false,
    bool officialOnly = false,
    String? onlyCommunity,
    bool keepDraft = false,
    ({int revision, Future<bool> Function() membershipCurrent})?
    defaultAuthority,
    bool Function()? beforeWrite,
    VoidCallback? onLocalCommitted,
  }) => _save(
    refreshStatus: refreshStatus,
    explicitEditsOnly: explicitEditsOnly,
    officialOnly: officialOnly,
    onlyCommunity: onlyCommunity,
    keepDraft: keepDraft,
    defaultAuthority: defaultAuthority,
    beforeWrite: beforeWrite,
    onLocalCommitted: onLocalCommitted,
  );

  Future<bool> _save({
    bool refreshStatus = true,
    bool explicitEditsOnly = false,
    bool officialOnly = false,
    String? onlyCommunity,
    bool keepDraft = false,
    bool requireAppliedPublication = false,
    bool firstOfficialDefault = false,
    ({int revision, Future<bool> Function() membershipCurrent})?
    defaultAuthority,
    bool Function()? beforeWrite,
    VoidCallback? onLocalCommitted,
  }) async {
    if (!canSave || draft == null) return false;
    final authorityView = publicationView;
    final epoch = _epoch;
    final kept = draft!, keptSaved = _snapshot?.settings;
    final scoped = keepDraft || onlyCommunity != null;
    final submitted = prepareLocalPrivacySubmission(
      kept,
      keptSaved,
      onlyCommunity: onlyCommunity,
      explicitEditsOnly: explicitEditsOnly,
      leaveUnanswered: leaveCommunitiesUnanswered,
    );
    if (submitted == null) {
      errorKey = 'privacy.local.readFailed';
      notifyListeners();
      return false;
    }
    final submittedOfficial = officialSubmitRequired && onlyCommunity == null
        ? officialScope
        : null;
    final submittedFields = officialDraftFields;
    final cancelOfficial = officialCancelSavedScope;
    final audience = _official.submitAudience;
    final officialEpoch = _official.epoch;
    if (officialOnly &&
        (submittedOfficial == null || _ordinaryDirty && !keepDraft)) {
      return false;
    }
    final saveOrdinary =
        !officialOnly && (submittedOfficial == null || _ordinaryDirty);
    bool committedOrdinary = false,
        sentOfficial = false,
        committedOfficial = false;
    final saveToken = Object();
    _saveToken = saveToken;
    saving = true;
    errorKey = null;
    if (submittedOfficial != null) {
      _official.stage = OfficialPrivacySaveStage.savingSettings;
    }
    notifyListeners();
    bool currentSave() =>
        _current(epoch) &&
        identical(_saveToken, saveToken) &&
        (submittedOfficial == null || officialEpoch == _official.epoch);
    try {
      // Serialize writes after the read that retires the old revision grant.
      final settingsRead = _settingsReadDone;
      final publicationRead = _publicationReadDone;
      if (settingsRead != null) await settingsRead.future;
      if (publicationRead != null) await publicationRead.future;
      if (!currentSave() || needsReload || status != LocalPrivacyStatus.ready) {
        return false;
      }
      if (defaultAuthority != null) {
        if (!await defaultAuthority.membershipCurrent() ||
            !currentSave() ||
            needsReload ||
            status != LocalPrivacyStatus.ready ||
            !confirmsPrivacyDefaultAuthority(defaultAuthority.revision)) {
          return false;
        }
      }
      if (beforeWrite?.call() == false) return false;
      if (saveOrdinary) {
        final port = _port;
        final LocalPrivacySnapshot result;
        if (defaultAuthority != null && port is GuardedLocalPrivacyPort) {
          final publicationRevision = authorityView.revision;
          if (publicationRevision == null) return false;
          try {
            if (port is BridgeLocalPrivacy) {
              final receipt = authorityView is BridgePrivacyPublicationView
                  ? authorityView.guardReceipt
                  : null;
              final currentView = publicationView;
              if (receipt == null ||
                  currentView is! BridgePrivacyPublicationView ||
                  currentView.guardReceipt != receipt) {
                return false;
              }
              result = await port.saveExpectingPublication(
                submitted,
                publicationRevision: publicationRevision,
                publicationReceipt: receipt,
              );
            } else {
              result = await (port as GuardedLocalPrivacyPort)
                  .saveExpectingPublication(
                    submitted,
                    publicationRevision: publicationRevision,
                  );
            }
          } on BridgeClientException catch (error) {
            if (error.code == 'privacy_local.publication_changed') return false;
            rethrow;
          }
        } else {
          result = await port.save(submitted);
        }
        if (!currentSave()) return false;
        _snapshot = result;
        draft = keepEdits(result.settings, kept, keptSaved, onlyCommunity);
        committedOrdinary = true;
        onLocalCommitted?.call();
      }
      if (submittedOfficial != null) {
        _official.stage = OfficialPrivacySaveStage.savingOfficial;
        notifyListeners();
        sentOfficial = true;
        final receipt = await (_port as OfficialRuntimePrivacyPort)
            .saveOfficialRuntimePrivacy(
              scope: submittedOfficial,
              expectedRevision: revision,
              fields: submittedFields!,
              cancelSavedScope: cancelOfficial,
              audience: audience,
              ownChoice: !firstOfficialDefault,
            );
        if (!currentSave()) return false;
        committedOfficial = true;
        _official.stage = OfficialPrivacySaveStage.localSaved;
        notifyListeners();
        _official.stage = OfficialPrivacySaveStage.renewingLease;
        final result = await _port.read();
        if (!currentSave()) return false;
        verifyLocalPrivacyLease(result, receipt);
        final scope = await (_port as OfficialRuntimePrivacyPort)
            .readOfficialRuntimePrivacy();
        if (!currentSave()) return false;
        verifyOfficialPrivacySave(
          scope,
          receipt,
          submittedOfficial,
          audience: audience,
          cancelOfficial: cancelOfficial,
        );
        _snapshot = result;
        draft = keepDraft
            ? rebaseFirstPrivacyEdits(result.settings!, kept, keptSaved)
            : result.settings;
        _official.acceptSaved(scope);
      }
      saving = false;
      notifyListeners();
      // Only explicit automatic defaults may request first consent from Host.
      bool publicationApplied = false;
      if (refreshStatus) {
        if (officialOnly || onlyCommunity != null) {
          if (canApplySavedOrganizationPrivacy(
            firstDefault: firstOfficialDefault,
          )) {
            if (submittedOfficial != null) {
              _official.stage = OfficialPrivacySaveStage.applying;
            }
            final applied = await _publication(
              'applyPreservingPause',
              ignoreDraft: scoped,
              firstOfficialDefault: firstOfficialDefault,
            );
            publicationApplied =
                currentSave() && applied?.confirmsSharing(revision) == true;
          }
        } else {
          if (submittedOfficial != null) {
            _official.stage = OfficialPrivacySaveStage.applying;
          }
          if (publicationSupported && submitted.publicationEnabled) {
            await _publication('apply', ignoreDraft: scoped);
          } else if (publicationSupported) {
            await stopPublication();
          }
        }
      }
      if (submittedOfficial != null && currentSave()) {
        _official.completeSave(
          refreshStatus && publicationObserved ? publicationView : null,
          revision,
        );
      }
      if (submittedOfficial != null && !currentSave()) return false;
      return !(firstOfficialDefault || requireAppliedPublication) ||
          publicationApplied;
    } catch (error) {
      if (!_current(epoch)) return false;
      saving = false;
      if (isLocalPrivacyAccountError(error)) {
        _snapshot = null;
        draft = null;
        status = LocalPrivacyStatus.signedOut;
        errorKey = 'privacy.local.accountChanged';
      } else {
        needsReload = localPrivacySaveNeedsReload(error);
        errorKey = localPrivacyFailureKey(
          error,
          needsReload ? 'privacy.local.conflict' : 'privacy.local.saveFailed',
        );
      }
      if (submittedOfficial != null) {
        _official.failSave(
          error,
          committedOfficial: committedOfficial,
          committedOrdinary: committedOrdinary,
          sentOfficial: sentOfficial,
        );
        needsReload = true;
      }
      notifyListeners();
      return false;
    } finally {
      if (identical(_saveToken, saveToken)) {
        _saveToken = null;
        saving = false;
        notifyListeners();
      }
    }
  }

  bool _current(int epoch) => !_disposed && epoch == _epoch;

  @override
  void dispose() {
    organizationPrivacy.dispose();
    _disposed = true;
    _epoch++;
    _saveToken = null;
    _finishBackgroundReads();
    _stopPublicationMonitoring();
    _targetsTimer?.cancel();
    unawaited(_subscription.cancel());
    _official.retire(saving: false);
    unawaited(_officialSubscription?.cancel());
    unawaited(_port.close());
    communitySharingUnsaved.dispose();
    super.dispose();
  }
}
