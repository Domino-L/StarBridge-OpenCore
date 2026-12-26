import 'dart:async';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../onboarding/bridge_onboarding_adapter.dart';
import '../onboarding/onboarding_models.dart';
import '../onboarding/onboarding_copy.dart';
import '../onboarding/onboarding_copy_game_log.dart';
import '../onboarding/game_log_search_panel.dart';
import '../onboarding/game_log_reset_button.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// The device-local settings entry borrows the same Host selection/evidence
/// owner as setup. Completing setup is never used as identity authority.
class LocalGameLogSetupPanel extends StatefulWidget {
  const LocalGameLogSetupPanel({
    required this.session,
    this.onConfirmed,
    this.allowOnlineSetup = false,
    super.key,
  });
  final BridgeClientSession session;
  final Future<void> Function()? onConfirmed;
  final bool allowOnlineSetup;
  @override
  State<LocalGameLogSetupPanel> createState() => _LocalGameLogSetupPanelState();
}

class _LocalGameLogSetupPanelState extends State<LocalGameLogSetupPanel> {
  late final _port = BridgeOnboardingAdapter(widget.session);
  OnboardingReply? _reply;
  bool _busy = false;
  String? _errorCode;
  @override
  void initState() {
    super.initState();
    unawaited(_run(OnboardingAction.locateLogs));
  }

  OnboardingCheckpoint _checkpoint(OnboardingStep step) => OnboardingCheckpoint(
    step: step,
    mode: widget.allowOnlineSetup && _reply!.facts.onlineSetupPending
        ? OnboardingMode.online
        : OnboardingMode.local,
    sourceKey: _reply!.facts.sourceKey,
    evidenceKey: _reply!.facts.evidenceKey,
  );

  Future<void> _run([OnboardingAction? action, int? candidateIndex]) async {
    if (_busy) return;
    final displayedHandle = _reply?.facts.handle;
    final path = candidateIndex == null
        ? null
        : _reply!.facts.logCandidates![candidateIndex].path;
    setState(() {
      _busy = true;
      _errorCode = null;
    });
    try {
      OnboardingCheckpoint? attempted;
      var confirmed = false;
      await retryOnboardingObservation(() async {
        _reply = await _port.read();
        final facts = _reply!.facts;
        final currentAction = action;
        if (!mounted || currentAction == null) return;
        int? index;
        if (path != null && currentAction == OnboardingAction.selectLog) {
          index =
              facts.logCandidates?.indexWhere(
                (candidate) =>
                    candidate.path.toLowerCase() == path.toLowerCase(),
              ) ??
              -1;
          if (index < 0) {
            _errorCode = 'logSearch.changed';
            return;
          }
        }
        if (facts.activeMode != OnboardingMode.local ||
            !facts.publicationSuspended ||
            (!widget.allowOnlineSetup && facts.onlineSetupPending)) {
          throw const BridgeClientException('firstUse.context_changed');
        }
        if (currentAction == OnboardingAction.confirmHandle) {
          // Read may have observed an expired Host evidence cache. Confirm only
          // with the refreshed evidence for the handle shown at click time.
          _reply = await _port.execute(
            OnboardingAction.refresh,
            _checkpoint(OnboardingStep.identity),
          );
          if (!mounted) return;
          final refreshed = _reply!.facts;
          final sameHandle =
              displayedHandle != null &&
              refreshed.handle != null &&
              displayedHandle.toLowerCase() == refreshed.handle!.toLowerCase();
          if (!sameHandle) _errorCode = 'firstUse.evidence_changed';
          if (refreshed.evidence != OnboardingEvidence.candidate ||
              refreshed.evidenceKey == null ||
              !sameHandle) {
            return;
          }
        }
        final checkpoint = _checkpoint(
          currentAction == OnboardingAction.selectLog ||
                  currentAction == OnboardingAction.locateLogs ||
                  currentAction == OnboardingAction.resetLogSources
              ? OnboardingStep.log
              : OnboardingStep.identity,
        );
        if ((currentAction == OnboardingAction.confirmHandle ||
                currentAction == OnboardingAction.finishLogSetup) &&
            attempted != null &&
            attempted != checkpoint) {
          throw const BridgeClientException('firstUse.context_changed');
        }
        attempted = checkpoint;
        _reply = index == null
            ? await _port.execute(currentAction, checkpoint)
            : await _port.selectLogCandidate(index, checkpoint);
        confirmed =
            action == OnboardingAction.confirmHandle ||
            action == OnboardingAction.finishLogSetup;
      });
      if (mounted && confirmed) await widget.onConfirmed?.call();
    } on Object catch (error) {
      // Confirmation may have committed identity before a later save failed.
      // Reread the durable pending state so recovery is visible immediately.
      if (mounted &&
          (action == OnboardingAction.confirmHandle ||
              action == OnboardingAction.finishLogSetup)) {
        try {
          _reply = await _port.read();
        } on Object {
          // Keep the last observation if the Host cannot be reached.
        }
      }
      _errorCode = switch (error) {
        BridgeClientException(:final code) => code,
        OnboardingObservationChanged() => 'firstUse.context_changed',
        FormatException() => 'bridge.invalid_response',
        _ => 'firstUse.unavailable',
      };
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<bool> _resetLogSources() async {
    if (_busy || _errorCode != 'firstUse.invalid_state') return false;
    await _run(OnboardingAction.resetLogSources);
    final choiceCleared = _reply?.resetStatisticsChoiceCleared;
    if (!mounted || _errorCode != null || choiceCleared == null) return false;
    await _run(OnboardingAction.locateLogs);
    return choiceCleared;
  }

  @override
  Widget build(BuildContext context) {
    final copy = OnboardingCopy(Localizations.localeOf(context));
    final f = _reply?.facts;
    final logCheckStatus = switch (f?.evidence) {
      OnboardingEvidence.failed => onboardingFailureWithCode(
        copy,
        'firstUse.unavailable',
        'failed',
      ),
      OnboardingEvidence.conflict => onboardingFailureWithCode(
        copy,
        'firstUse.evidence_required',
        'conflict',
      ),
      OnboardingEvidence.missing when f?.scopeChecked == true =>
        onboardingFailureWithCode(
          copy,
          'firstUse.evidence_required',
          'missing',
        ),
      OnboardingEvidence.checking when f?.requiresFreshEvidence == true =>
        copy.text('freshRequired'),
      _ => null,
    };
    final enabled =
        !_busy &&
        f?.activeMode == OnboardingMode.local &&
        f?.publicationSuspended == true &&
        (widget.allowOnlineSetup || f?.onlineSetupPending == false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          copy.text('step.log'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(copy.text('description.log')),
        if (_errorCode != null)
          Text(onboardingFailureText(copy, _errorCode, alwaysShowCode: true))
        else if (!_busy && f?.logReady == true && logCheckStatus != null)
          Text(logCheckStatus),
        if (_errorCode == 'firstUse.invalid_state')
          GameLogResetButton(
            copy: copy,
            enabled: enabled,
            onConfirmed: _resetLogSources,
          ),
        if (_busy) Text(copy.text('busy')),
        if (f?.logDeferred == true)
          Text(copy.text('summary.detail.log.deferred')),
        if (f?.handle != null)
          SelectableText(
            f!.handle!,
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        if (f?.version != null) Text(f!.version!),
        if (f?.localIdentityConfirmed == true)
          Text(copy.text('summary.detail.identity.confirmed')),
        if (f?.logSetupPending == true) Text(copy.text('logSetupPending')),
        SizedBox(height: context.tokens.space.md),
        GameLogSearchPanel(
          copy: copy,
          candidates: f?.logCandidates,
          blocked: f?.logSearchBlocked ?? false,
          logReady: f?.logReady ?? false,
          busy: _busy,
          enabled: enabled,
          onSelect: (index) => _run(OnboardingAction.selectLog, index),
          onManual: () => _run(OnboardingAction.selectLog),
          onSearch: () => _run(OnboardingAction.locateLogs),
          manualKey: const Key('local-settings-select-log'),
          searchKey: const Key('local-settings-refresh-log'),
        ),
        if (f?.hasCandidate == true && f?.localIdentityConfirmed != true)
          Padding(
            padding: EdgeInsets.only(
              top: context.tokens.space.md,
              bottom: context.tokens.space.xs,
            ),
            child: Text(copy.text('confirmStartsListening')),
          ),
        Wrap(
          spacing: context.tokens.space.md,
          children: [
            if (f?.hasCandidate == true && f?.localIdentityConfirmed != true)
              StarBridgeActionButton(
                controlKey: const Key('local-settings-confirm-handle'),
                onActivate: enabled
                    ? (_) => unawaited(_run(OnboardingAction.confirmHandle))
                    : null,
                child: Text(copy.text('confirm')),
              ),
            if (f?.logSetupPending == true)
              StarBridgeActionButton(
                controlKey: const Key('local-settings-finish-log-setup'),
                onActivate: enabled
                    ? (_) => unawaited(_run(OnboardingAction.finishLogSetup))
                    : null,
                child: Text(copy.text('finishLogSetup')),
              ),
          ],
        ),
      ],
    );
  }
}
