import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';

import 'bridge_onboarding_adapter.dart';
import 'onboarding_models.dart';
import 'onboarding_port.dart';

/// One state owner for the linear UI. Completion always requires a Host receipt.
final class OnboardingController extends ValueNotifier<OnboardingView> {
  OnboardingController(
    this._port, {
    this.skipWelcomeIntro = false,
    this.twoStepSetup = false,
    this._openingReply,
  }) : super(const OnboardingView()) {
    _events = _port.invalidations.listen((_) {
      if (_disposed || !_initialized || value.completed) return;
      if (value.busy) {
        _refreshPending = true;
      } else {
        unawaited(refresh());
      }
    });
  }

  final OnboardingPort _port;
  OnboardingReply? _openingReply;
  bool _localRecordsEnabled = true;

  bool get localRecordsEnabled => _localRecordsEnabled;
  bool get supportsLocalRecordsChoice {
    final port = _port;
    return port is OnboardingLocalRecordsPort &&
        (port as OnboardingLocalRecordsPort).supportsLocalRecordsChoice;
  }

  void selectLocalRecords(bool enabled) {
    if (_disposed || value.busy || _localRecordsEnabled == enabled) return;
    _localRecordsEnabled = enabled;
    notifyListeners();
  }

  /// Only skips the obsolete feature introduction, never grants legal consent.
  final bool skipWelcomeIntro;
  final bool twoStepSetup;
  late final StreamSubscription<void> _events;
  bool _refreshPending = false;
  bool _logSearchAttempted = false;
  // A non-null result is the receipt of an in-flight progress save. Other
  // requests only release the Host lane so full exit can save afterwards.
  final _openingReady = Completer<bool?>();
  Completer<bool?>? _pendingRequest;
  // The opening checkpoint writes directly to the port, outside value.busy.
  bool get opening => _initialized && !_openingReady.isCompleted;
  final Set<String> _freshRequiredSources = {};
  bool _disposed = false, _initialized = false;
  int _operation = 0;
  OnboardingAction? _activeAction;

  bool get canCancelLogin =>
      !_disposed && value.busy && _activeAction == OnboardingAction.login;

  bool get canConfirmLocalIdentity =>
      !_disposed &&
      !value.busy &&
      !value.error &&
      value.step == OnboardingStep.identity &&
      value.modeApplied &&
      value.facts.hasCandidate &&
      !value.needsFreshEvidence &&
      !value.facts.localIdentityConfirmed;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;
    final openingReply = _openingReply;
    _openingReply = null;
    await _request(
      openingReply == null ? _port.read : () async => openingReply,
      restore: true,
    );
    await _prepareLogStep();
    final saved = await _saveOpeningCheckpoint();
    if (!twoStepSetup) await _checkPendingIdentity();
    if (!_openingReady.isCompleted) _openingReady.complete(saved);
  }

  bool _restored = false;

  /// A new user's setup must survive any exit, including tray Exit before the
  /// close button saves. Resumable Host progress outranks later device files,
  /// so record the opening checkpoint once, including identity/mode recovered
  /// from domain facts after Host cleared stale UI progress. Failure stays
  /// silent: the regular close-time save still reports problems.
  Future<bool?> _saveOpeningCheckpoint() async {
    final view = value;
    if (_disposed ||
        _restored ||
        view.busy ||
        view.completed ||
        !view.facts.available ||
        !view.facts.canSave ||
        view.facts.eligibility != OnboardingEligibility.firstUse ||
        view.step.index > OnboardingStep.mode.index) {
      return null;
    }
    try {
      final reply = await _port.save(view.checkpoint);
      _restored = true;
      return reply.saved == view.checkpoint &&
          value.checkpoint == view.checkpoint;
    } on Object {
      // Unknown result: the close-time save remains the visible confirmation.
      return false;
    }
  }

  void chooseMode(OnboardingMode mode) {
    if (_disposed || value.busy || value.step != OnboardingStep.mode) return;
    if (mode == OnboardingMode.online && !value.identityReady) return;
    _publish(mode: mode);
  }

  // Reuse the original retirement handshake before the first file/identity
  // action. The durable mode is local; no new checkpoint/storage shape exists.
  // Opening or continuing setup only pauses a plain local session or prepares
  // a device that has no account yet (Host checks that and switches nothing
  // else). An online account or a pending online choice is never switched
  // without the user's own action.
  Future<void> _prepareLogStep({bool explicit = false}) async {
    if (_disposed || value.step != OnboardingStep.log) return;
    final f = value.facts;
    if (f.activeMode == OnboardingMode.local &&
        f.publicationSuspended &&
        !f.onlineSetupPending) {
      return;
    }
    if (f.onlineSetupPending && !explicit) {
      _publish(mode: OnboardingMode.online);
      return;
    }
    if (f.activeMode == OnboardingMode.online && !explicit) {
      _publish(mode: OnboardingMode.local);
      await run(OnboardingAction.prepareLog);
      if (_disposed) return;
      // Still online: a real account stays as it is.
      if (!value.modeApplied) _publish(mode: OnboardingMode.online);
      return;
    }
    _publish(mode: OnboardingMode.local);
    await run(OnboardingAction.applyMode);
    if (!value.modeApplied) _publish(error: true);
  }

  bool get canContinue {
    if (_disposed || value.busy || value.completed || value.error) return false;
    if (value.step != OnboardingStep.welcome &&
        value.step != OnboardingStep.mode &&
        !value.modeApplied) {
      return false;
    }
    final f = value.facts;
    return switch (value.step) {
      OnboardingStep.welcome => true,
      OnboardingStep.mode =>
        value.mode != null &&
            value.localSetupReady &&
            (value.mode == OnboardingMode.local ||
                value.identityReady && value.onlineIdentityReady),
      OnboardingStep.log => f.available && (f.logReady || value.withoutLog),
      OnboardingStep.identity =>
        f.hasCandidate && !value.needsFreshEvidence && !f.logSetupPending,
      OnboardingStep.local => value.localSetupReady && f.localSettingsReady,
      OnboardingStep.online =>
        value.identityReady &&
            value.onlineIdentityReady &&
            f.onlineChoicesReviewed,
      // Optional check: continuing without a pass is an honest skip.
      OnboardingStep.verify =>
        value.identityReady &&
            f.localSettingsReady &&
            (value.mode == OnboardingMode.local || f.onlineChoicesReviewed),
      OnboardingStep.summary => value.readyToFinish,
    };
  }

  Future<void> next() async {
    if (!canContinue) return;
    if (value.step == OnboardingStep.mode && !value.modeApplied) {
      final requestedMode = value.mode;
      await run(OnboardingAction.applyMode);
      if (_disposed) return;
      if (value.step != OnboardingStep.mode || value.mode != requestedMode) {
        return;
      }
      if (!value.modeApplied) {
        _publish(error: true);
        return;
      }
      if (!canContinue) return;
    }
    if (value.step == OnboardingStep.summary) {
      final checkpoint = value.checkpoint;
      await _finish(checkpoint, withLocalRecords: supportsLocalRecordsChoice);
      return;
    }
    if (value.step == OnboardingStep.identity &&
        !value.facts.localIdentityConfirmed) {
      final checkpoint = value.checkpoint;
      await run(OnboardingAction.confirmHandle);
      if (_disposed) return;
      if (value.checkpoint != checkpoint) return;
      if (!canContinue || !value.identityReady) return;
    }
    final steps = value.steps;
    _publish(step: steps[steps.indexOf(value.step) + 1]);
    await _prepareLogStep();
    await _checkPendingIdentity();
  }

  Future<void> finishSetup() async {
    if (!twoStepSetup ||
        value.busy ||
        value.completed ||
        !value.facts.canSave) {
      return;
    }
    final checkpoint = value.checkpoint;
    await _finish(checkpoint);
  }

  Future<void> _finish(
    OnboardingCheckpoint checkpoint, {
    bool withLocalRecords = false,
  }) async {
    var current = checkpoint;
    var reread = false;
    await _request(
      () => retryOnboardingObservation(() async {
        if (reread) {
          final observed = await _port.read();
          if (_disposed) return observed;
          current = OnboardingView(
            step: checkpoint.step,
            mode: checkpoint.mode,
            facts: observed.facts,
          ).checkpoint;
        }
        reread = true;
        return withLocalRecords
            ? (_port as OnboardingLocalRecordsPort).finishWithLocalRecords(
                current,
                _localRecordsEnabled,
              )
            : _port.finish(current);
      }),
      finish: () => current,
    );
  }

  void back() {
    if (_disposed || value.busy || value.completed) return;
    if (!canGoBack) return;
    final steps = value.steps;
    final index = steps.indexOf(value.step);
    if (index > 0) _publish(step: steps[index - 1]);
  }

  void returnToMode() {
    if (!_disposed && !value.busy && !value.completed) {
      _publish(step: OnboardingStep.mode);
    }
  }

  bool get canGoBack =>
      value.step != OnboardingStep.welcome &&
      !(skipWelcomeIntro && value.step == OnboardingStep.log);

  Future<void> run(OnboardingAction action) async {
    if (action == OnboardingAction.cancelLogin && canCancelLogin) {
      _operation++;
      _activeAction = OnboardingAction.cancelLogin;
      _publish(busy: false);
      final checkpoint = value.checkpoint;
      await _request(() => _port.execute(action, checkpoint));
      _activeAction = null;
      return;
    }
    if (_disposed || value.busy || value.completed) return;
    if (!value.facts.available) return;
    // Returning from online review to the log step must still let the user
    // explicitly defer the log. Retire the pending candidate through the same
    // local handshake before asking Host to save a no-log choice.
    if (action == OnboardingAction.skipLog &&
        value.step == OnboardingStep.log &&
        (value.mode != OnboardingMode.local || !value.modeApplied)) {
      if (value.facts.activeMode == OnboardingMode.online) return;
      _publish(mode: OnboardingMode.local, error: false);
      await _prepareLogStep(explicit: true);
      if (_disposed || value.busy || value.error || !value.modeApplied) return;
    }
    if (action == OnboardingAction.applyMode &&
        (value.mode == null ||
            value.step != OnboardingStep.mode &&
                !(value.step == OnboardingStep.log &&
                    value.mode == OnboardingMode.local) ||
            value.mode == OnboardingMode.online && !value.identityReady)) {
      return;
    }
    if (action == OnboardingAction.login &&
        (value.step != OnboardingStep.mode ||
            value.mode != OnboardingMode.online ||
            !value.identityReady)) {
      return;
    }
    if ((action == OnboardingAction.selectLog ||
            action == OnboardingAction.locateLogs ||
            action == OnboardingAction.prepareLog) &&
        value.step != OnboardingStep.log) {
      return;
    }
    if (action == OnboardingAction.skipLog &&
        (value.step != OnboardingStep.log ||
            value.mode != OnboardingMode.local ||
            !value.modeApplied)) {
      return;
    }
    if (action == OnboardingAction.reviewLocalSettings &&
        value.step != OnboardingStep.local) {
      return;
    }
    if (action == OnboardingAction.reviewOnlineChoices &&
        value.step != OnboardingStep.online) {
      return;
    }
    if (action == OnboardingAction.confirmHandle &&
        (value.step != OnboardingStep.identity ||
            !value.modeApplied ||
            !value.facts.hasCandidate ||
            value.needsFreshEvidence)) {
      return;
    }
    if (action == OnboardingAction.finishLogSetup &&
        (value.step != OnboardingStep.identity ||
            !value.modeApplied ||
            !value.facts.localIdentityConfirmed ||
            !value.facts.logSetupPending ||
            value.needsFreshEvidence)) {
      return;
    }
    final checkpoint = value.checkpoint;
    _activeAction = action;
    if (const {
      OnboardingAction.selectLog,
      OnboardingAction.locateLogs,
      OnboardingAction.prepareLog,
      OnboardingAction.skipLog,
      OnboardingAction.confirmHandle,
      OnboardingAction.finishLogSetup,
    }.contains(action)) {
      await _request(() {
        var reread = false;
        return retryOnboardingObservation(() async {
          if (!reread) {
            reread = true;
            return _port.execute(action, checkpoint);
          }
          final observed = await _port.read();
          if (_disposed) return observed;
          final fresh = OnboardingView(
            step: checkpoint.step,
            mode: checkpoint.mode,
            facts: observed.facts,
          );
          if (checkpoint.step == OnboardingStep.identity &&
              checkpoint != fresh.checkpoint) {
            throw const BridgeClientException('firstUse.context_changed');
          }
          return _port.execute(action, fresh.checkpoint);
        });
      });
    } else {
      await _request(() => _port.execute(action, checkpoint));
    }
    if (value.error &&
        (action == OnboardingAction.confirmHandle ||
            action == OnboardingAction.finishLogSetup)) {
      final code = value.errorCode;
      await refresh();
      if (!_disposed) _publish(error: true, errorCode: code);
    }
    if (_activeAction == action) _activeAction = null;
  }

  Future<void> refresh() => _request(_port.read);

  Future<bool> resetLogSources() async {
    if (_disposed ||
        value.busy ||
        value.step != OnboardingStep.log ||
        value.errorCode != 'firstUse.invalid_state') {
      return false;
    }
    final mode = value.mode;
    var statisticsChoiceCleared = false;
    await _request(() async {
      final observed = await _port.read();
      if (_disposed) return observed;
      if (observed.facts.activeMode != OnboardingMode.local ||
          !observed.facts.publicationSuspended) {
        throw const BridgeClientException('firstUse.context_changed');
      }
      final fresh = OnboardingView(
        step: OnboardingStep.log,
        mode: mode,
        facts: observed.facts,
      );
      final reply = await _port.execute(
        OnboardingAction.resetLogSources,
        fresh.checkpoint,
      );
      statisticsChoiceCleared = reply.resetStatisticsChoiceCleared == true;
      return reply;
    });
    if (_disposed || value.error) return false;
    await run(OnboardingAction.locateLogs);
    return statisticsChoiceCleared;
  }

  Future<void> searchLogsOnEntry() async {
    if (!_initialized || _disposed) return;
    // Opening progress and discovery share the Host state-key lane.
    await _openingReady.future;
    if (_logSearchAttempted ||
        _disposed ||
        value.busy ||
        value.step != OnboardingStep.log ||
        !value.facts.available ||
        value.facts.activeMode != OnboardingMode.local ||
        !value.facts.publicationSuspended) {
      return;
    }
    _logSearchAttempted = true;
    await run(OnboardingAction.locateLogs);
  }

  Future<void> selectLogCandidate(int index) async {
    if (_disposed ||
        value.busy ||
        value.completed ||
        value.step != OnboardingStep.log ||
        value.facts.activeMode != OnboardingMode.local ||
        index < 0 ||
        index >= (value.facts.logCandidates?.length ?? 0) ||
        _port is! OnboardingLogCandidatePort) {
      return;
    }
    final path = value.facts.logCandidates![index].path.toLowerCase();
    final mode = value.mode;
    var listChanged = false;
    await _request(
      () => retryOnboardingObservation(() async {
        final observed = await _port.read();
        if (_disposed) return observed;
        final fresh = OnboardingView(
          step: OnboardingStep.log,
          mode: mode,
          facts: observed.facts,
        );
        final currentIndex =
            fresh.facts.logCandidates?.indexWhere(
              (candidate) => candidate.path.toLowerCase() == path,
            ) ??
            -1;
        if (currentIndex < 0) {
          listChanged = true;
          return observed;
        }
        if (fresh.facts.activeMode != OnboardingMode.local ||
            !fresh.facts.publicationSuspended) {
          throw const BridgeClientException('firstUse.context_changed');
        }
        return (_port as OnboardingLogCandidatePort).selectLogCandidate(
          currentIndex,
          fresh.checkpoint,
        );
      }),
      replyErrorCode: () => listChanged ? 'logSearch.changed' : null,
    );
  }

  Future<void> retryLogSetup() async {
    await refresh();
    await _prepareLogStep();
    if (!value.busy &&
        !value.error &&
        value.step == OnboardingStep.log &&
        value.facts.activeMode == OnboardingMode.local) {
      _logSearchAttempted = true;
      await run(OnboardingAction.locateLogs);
    }
  }

  Future<void> _checkPendingIdentity() async {
    if (!_disposed &&
        value.step == OnboardingStep.identity &&
        value.facts.evidence == OnboardingEvidence.checking) {
      await checkEvidence();
    }
  }

  /// Entering identity or explicitly retrying requests a bounded Native scan.
  /// Passive invalidation reads stay side-effect-free. Renew the observation
  /// first because Native evidence keys expire while a page remains open.
  Future<void> checkEvidence() async {
    if (_disposed ||
        value.busy ||
        value.completed ||
        value.step != OnboardingStep.identity ||
        !value.modeApplied) {
      return;
    }
    final source = value.facts.sourceKey;
    final mode = value.mode;
    if (source == null) return;
    await _request(
      () => retryOnboardingObservation(() async {
        final observed = await _port.read();
        if (_disposed) return observed;
        final fresh = OnboardingView(
          step: OnboardingStep.identity,
          mode: mode,
          facts: observed.facts,
        );
        if (!fresh.modeApplied ||
            !fresh.facts.available ||
            !fresh.facts.logReady ||
            fresh.facts.sourceKey != source) {
          return observed;
        }
        return _port.execute(OnboardingAction.refresh, fresh.checkpoint);
      }),
    );
  }

  /// Join a pending save, including the silent opening checkpoint. Never
  /// start a deferred write after the native full-exit window has expired.
  Future<bool> saveForFullExit() async {
    const budget = Duration(seconds: 3);
    final elapsed = Stopwatch()..start();
    while (!_disposed && (opening || value.busy)) {
      final pending = opening ? _openingReady : _pendingRequest!;
      final saved = await pending.future.timeout(
        budget - elapsed.elapsed,
        onTimeout: () => false,
      );
      if (saved != null) return saved;
    }
    // A normal close can pop the route before its exit animation disposes
    // the page. Its controller is already disposed at that point.
    if (_disposed || value.completed) return true;
    final remaining = budget - elapsed.elapsed;
    if (remaining <= Duration.zero) return false;
    return save().timeout(remaining, onTimeout: () => false);
  }

  Future<bool> save() async {
    if (_disposed || value.busy || !value.facts.canSave) return false;
    final checkpoint = value.checkpoint;
    await _request(() => _port.save(checkpoint), save: checkpoint);
    return _saveConfirmed(checkpoint);
  }

  bool _saveConfirmed(OnboardingCheckpoint checkpoint) =>
      !_disposed && value.saved && value.checkpoint == checkpoint;

  Future<void> _request(
    Future<OnboardingReply> Function() request, {
    bool restore = false,
    OnboardingCheckpoint? save,
    OnboardingCheckpoint Function()? finish,
    String? Function()? replyErrorCode,
  }) async {
    if (_disposed || value.busy || value.completed) return;
    final operation = ++_operation;
    final pending = _pendingRequest = Completer<bool?>();
    _publish(busy: true, error: false);
    try {
      final reply = await request();
      if (_disposed || operation != _operation) return;
      final finished = finish?.call();
      final f = reply.facts;
      if (twoStepSetup) {
        final mode = f.activeMode ?? OnboardingMode.local;
        final errorCode = replyErrorCode?.call();
        value = OnboardingView(
          step: OnboardingStep.log,
          mode: mode,
          facts: f,
          saved: save != null && reply.saved == save,
          completed: finish != null && reply.completed != null,
          error: errorCode != null || finish != null && reply.completed == null,
          errorCode: errorCode,
        );
        return;
      }
      final source = f.sourceKey;
      if (source != null) {
        if (f.requiresFreshEvidence ||
            f.scopeChecked && f.evidence == OnboardingEvidence.missing) {
          _freshRequiredSources.add(source);
        }
        // Only a real, fresh, source-scoped identity observation clears the gate.
        if (f.hasCandidate &&
            f.origin == OnboardingEvidenceOrigin.freshSession &&
            !f.requiresFreshEvidence) {
          _freshRequiredSources.remove(source);
        }
      }
      var step = value.step;
      var mode = value.mode;
      if (restore) {
        if (reply.restored case final checkpoint?) {
          _restored = true;
          step = checkpoint.step;
          mode = checkpoint.mode;
          if (checkpoint.sourceKey != null &&
              step != OnboardingStep.mode &&
              (checkpoint.sourceKey != f.sourceKey ||
                  checkpoint.evidenceKey != f.evidenceKey)) {
            step = OnboardingStep.log;
          }
        }
      }
      if (skipWelcomeIntro && step == OnboardingStep.welcome) {
        step = OnboardingStep.log;
      }
      // log/identity checkpoints retain the old non-null mode contract.
      // This implicit local bootstrap is not an online selection.
      if (mode == null && step.index <= OnboardingStep.identity.index) {
        mode = OnboardingMode.local;
      }
      final fresh =
          f.requiresFreshEvidence ||
          source != null && _freshRequiredSources.contains(source);
      // Selecting a new source or confirming a new identity clears stale UI
      // progress on Host. Recover from real domain state even after tray Exit.
      if (restore &&
          reply.restored == null &&
          skipWelcomeIntro &&
          f.available &&
          f.eligibility == OnboardingEligibility.firstUse) {
        final recovered = OnboardingView(
          mode: mode,
          facts: f,
          needsFreshEvidence: fresh,
        );
        if (recovered.modeApplied) {
          if (recovered.localSetupReady) {
            step = OnboardingStep.mode;
          } else if (f.logReady) {
            step = OnboardingStep.identity;
          }
        }
      }
      var next = OnboardingView(
        step: step,
        mode: mode,
        facts: f,
        needsFreshEvidence: fresh,
      );
      // A saved page is not proof of readiness. Clamp on changed or lost facts.
      if (step.index > OnboardingStep.log.index &&
          (!f.available || !f.logReady && !next.withoutLog)) {
        step = OnboardingStep.log;
        mode = OnboardingMode.local;
      } else if (step.index > OnboardingStep.identity.index &&
          !next.localSetupReady) {
        step = OnboardingStep.identity;
        mode = OnboardingMode.local;
      } else if (step.index > OnboardingStep.mode.index &&
          (mode == null ||
              !next.modeApplied ||
              mode == OnboardingMode.online && !next.onlineIdentityReady)) {
        step = OnboardingStep.mode;
      } else if (mode == OnboardingMode.local &&
          step == OnboardingStep.online) {
        step = OnboardingStep.local;
      } else if (step.index > OnboardingStep.local.index &&
          !f.localSettingsReady) {
        step = OnboardingStep.local;
      } else if ((step == OnboardingStep.summary ||
              step == OnboardingStep.verify) &&
          mode == OnboardingMode.online &&
          !f.onlineChoicesReviewed) {
        step = OnboardingStep.online;
      }
      next = OnboardingView(
        step: step,
        mode: mode,
        facts: f,
        needsFreshEvidence: fresh,
      );
      final saved =
          save != null && reply.saved == save && next.checkpoint == save;
      final completed =
          finish != null &&
          reply.completed == finished &&
          next.checkpoint == finished &&
          next.readyToFinish &&
          (mode != OnboardingMode.online ||
              f.activeMode == OnboardingMode.online && !f.onlineSetupPending);
      final errorCode = replyErrorCode?.call();
      value = OnboardingView(
        step: step,
        mode: mode,
        facts: f,
        needsFreshEvidence: fresh,
        saved: saved,
        completed: completed,
        error:
            errorCode != null ||
            save != null && !saved ||
            finish != null && !completed,
        errorCode: errorCode,
      );
    } on Object catch (error) {
      if (!_disposed && operation == _operation) {
        _publish(
          busy: false,
          error: true,
          saved: false,
          errorCode: error is BridgeClientException ? error.code : null,
        );
      }
    } finally {
      pending.complete(save == null ? null : _saveConfirmed(save));
      if (identical(_pendingRequest, pending)) _pendingRequest = null;
      if (!_disposed && operation == _operation && _refreshPending) {
        _refreshPending = false;
        // A saved/completed reply already includes its committed observation;
        // do not replace that receipt before the caller can consume it.
        if (save == null && finish == null && !value.error) {
          unawaited(refresh());
        }
      }
    }
  }

  void _publish({
    OnboardingStep? step,
    OnboardingMode? mode,
    bool? busy,
    bool? error,
    bool? saved,
    String? errorCode,
  }) {
    if (step != null && step != OnboardingStep.log) {
      _logSearchAttempted = false;
    }
    value = OnboardingView(
      step: step ?? value.step,
      mode: mode ?? value.mode,
      facts: value.facts,
      busy: busy ?? value.busy,
      error: error ?? value.error,
      saved: saved ?? false,
      completed: value.completed,
      needsFreshEvidence: value.needsFreshEvidence,
      errorCode: errorCode,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_openingReady.isCompleted) _openingReady.complete();
    _operation++;
    unawaited(_events.cancel());
    super.dispose();
  }
}
