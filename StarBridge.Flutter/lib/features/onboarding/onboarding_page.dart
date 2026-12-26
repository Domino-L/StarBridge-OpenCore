import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../shared/guide/guide_scope.dart';
import '../../shared/guide/guide_state.dart';
import '../../shared/draft_flush.dart';

import '../../design_system/brand/scm_brand_mark.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/sign_in_verification.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../game_log/game_telemetry_port.dart';
import 'onboarding_telemetry_step.dart';
import 'onboarding_controller.dart';
import 'onboarding_copy.dart';
import 'onboarding_frame.dart';
import 'onboarding_models.dart';
import 'onboarding_step_body.dart';
import 'app_behavior_choice_controller.dart';
import 'device_review_controller.dart';
import 'device_review_port.dart';
import 'local_statistics_controller.dart';
import 'local_history_controller.dart';
import 'native_overlay_check_controller.dart';
import 'online_review_controller.dart';
import 'onboarding_profile_controller.dart';
import 'recognition_check_controller.dart';
import 'recognition_check_panel.dart';

/// Caller owns the controller and the route. This page never creates an account,
/// opens a file, stores a Handle, grants consent, or guesses first-install status.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({
    required this.controller,
    required this.onClose,
    this.appBehavior,
    this.deviceReview,
    this.editDeviceSettings,
    this.localStatistics,
    this.localHistory,
    this.nativeOverlay,
    this.openNativePreview,
    this.onlineReview,
    this.profile,
    this.recognition,
    this.setupSignIn,
    this.telemetry,
    this.isCurrent,
    this.registerWindowClose,
    this.windowBar,
    super.key,
  });
  final OnboardingController controller;
  final VoidCallback onClose;
  final AppBehaviorChoiceController? appBehavior;
  final DeviceReviewController? deviceReview;
  final Future<void> Function(DeviceReviewSection)? editDeviceSettings;
  final LocalStatisticsController? localStatistics;
  final LocalHistoryController? localHistory;
  final NativeOverlayCheckController? nativeOverlay;
  final Future<void> Function()? openNativePreview;
  final OnlineReviewController? onlineReview;
  final OnboardingProfileController? profile;
  final RecognitionCheckController? recognition;
  final Future<String?> Function()? setupSignIn;
  final GameTelemetryPort? telemetry;
  final bool Function()? isCurrent;
  final VoidCallback Function(Future<bool> Function() close)?
  registerWindowClose;

  /// See [OnboardingFrame.windowBar].
  final Widget Function(Widget header)? windowBar;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  bool _closing = false;
  bool _guided = false;
  CompactSetupStep _step = CompactSetupStep.log;
  bool _signingIn = false;
  String? _signInFailure;
  bool _verifyingSignIn = false, _verifyUnavailable = false;
  VoidCallback? _unregisterWindowClose;

  @override
  void initState() {
    super.initState();
    unawaited(widget.controller.initialize());
    widget.controller.addListener(_activateProfile);
    _unregisterWindowClose = widget.registerWindowClose?.call(_close);
    if (widget.controller.twoStepSetup) {
      DraftFlushRegistry.stores.add(_flushProgress);
    }
  }

  Future<void> _flushProgress() async {
    if (!await widget.controller.saveForFullExit()) {
      throw StateError('First-use progress was not saved');
    }
  }

  // The online account is installed by the successful save, so "你的资料"
  // reads only after completion, never during setup.
  void _activateProfile() {
    final view = widget.controller.value;
    // The read-only check polls only while its step is on screen.
    if (view.step == OnboardingStep.verify && !view.completed) {
      widget.recognition?.start();
    } else {
      widget.recognition?.stop();
    }
    if (view.completed && view.mode == OnboardingMode.online) {
      unawaited(widget.profile?.activate());
    }
    // Finishing this setup is what makes a profile a "new user" for the
    // home checklist and automatic tours; old profiles never get them.
    final guide = GuideScope.maybeOf(context)?.controller;
    if (view.completed && !_guided && guide != null) {
      _guided = true;
      // Host installs the profile with this save: re-read it, then record
      // "eligible" for exactly that profile (dropped if the context moves).
      unawaited(
        guide.refresh(
          then: [
            const GuideOp.markEligible(),
            if (widget.recognition?.value.passed ?? false)
              GuideOp.markDone('recognize'),
          ],
        ),
      );
    }
  }

  @override
  void dispose() {
    DraftFlushRegistry.stores.remove(_flushProgress);
    _unregisterWindowClose?.call();
    widget.controller.removeListener(_activateProfile);
    super.dispose();
  }

  Future<bool> _close() async {
    final source = StarBridgeActivationOrigin.sourceOf(context);
    if (_closing ||
        _signingIn ||
        (widget.controller.twoStepSetup && widget.controller.opening) ||
        widget.profile?.value.saving == true ||
        widget.controller.value.busy ||
        widget.appBehavior?.value.busy == true ||
        widget.deviceReview?.value.busy == true ||
        widget.localStatistics?.value.busy == true ||
        widget.localHistory?.value.busy == true ||
        widget.nativeOverlay?.value.busy == true ||
        widget.onlineReview?.value.busy == true) {
      return false;
    }
    _closing = true;
    try {
      final saved =
          widget.controller.value.completed || await widget.controller.save();
      if (!mounted || widget.isCurrent?.call() == false) return false;
      if (saved) {
        widget.onClose();
        return true;
      }
      final copy = OnboardingCopy(Localizations.localeOf(context));
      final leave = await showStarBridgeDialog<bool>(
        context,
        source: source,
        builder: (context) => AlertDialog(
          title: Text(copy.text('notSaved')),
          content: Text(copy.text('notSavedBody')),
          actions: [
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (source) => dismissStarBridgeDialog(
                context,
                source: source,
                result: false,
              ),
              child: Text(copy.text('keep')),
            ),
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              onActivate: (source) => dismissStarBridgeDialog(
                context,
                source: source,
                result: true,
              ),
              child: Text(copy.text('discard')),
            ),
          ],
        ),
      );
      if (!mounted || leave != true || widget.isCurrent?.call() == false) {
        return false;
      }
      widget.onClose();
      return true;
    } finally {
      _closing = false;
    }
  }

  Future<void> _verifySignIn(InteractionSource source) async {
    if (_signingIn || _verifyingSignIn) return;
    setState(() {
      _verifyingSignIn = true;
      _verifyUnavailable = false;
    });
    var verified = false, opened = false;
    try {
      opened = await openSignInVerification(
        context,
        source: source,
        onVerified: () => verified = true,
      );
    } finally {
      if (mounted) {
        setState(() {
          _verifyingSignIn = false;
          _verifyUnavailable = !opened;
        });
      }
    }
    if (mounted && verified) await _setupSignIn();
  }

  Future<void> _setupSignIn() async {
    final signIn = widget.setupSignIn;
    if (signIn == null || _signingIn) return;
    setState(() {
      _signingIn = true;
      _signInFailure = null;
      _verifyUnavailable = false;
    });
    try {
      final failure = await signIn();
      if (!mounted) return;
      if (failure == null) {
        await widget.controller.refresh();
        if (mounted) await _advanceSetup();
      } else {
        setState(() => _signInFailure = failure);
      }
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  /// Step 2 panel: the SCM mark from the partner's own assets, what signing
  /// in uses, the current state, then the action (WG1-7).
  Widget _signInPanel(OnboardingCopy copy, List<Widget> children) {
    final t = context.tokens;
    final text = Theme.of(context).textTheme;
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ScmBrandMark(key: Key('onboarding-scm-brand')),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(copy.text('setupSignInScm'), style: text.titleSmall),
                    SizedBox(height: t.space.xxs),
                    Text(
                      copy.text('setupSignInStatus'),
                      style: text.bodySmall?.copyWith(
                        color: t.colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          for (final child in children) ...[
            SizedBox(height: t.space.md),
            child,
          ],
        ],
      ),
    );
  }

  Future<void> _advanceSetup() async {
    if (_step == CompactSetupStep.log) {
      setState(() => _step = CompactSetupStep.signIn);
    } else if (_step == CompactSetupStep.signIn && widget.telemetry != null) {
      setState(() => _step = CompactSetupStep.telemetry);
    } else {
      await widget.controller.finishSetup();
    }
  }

  Widget _twoStepSetup(OnboardingCopy copy, OnboardingView view) {
    final controller = widget.controller;
    final available = view.facts.available && !view.busy && !_signingIn;
    final signIn = _step == CompactSetupStep.signIn;
    final log = _step == CompactSetupStep.log;
    void advance() => unawaited(_advanceSetup());
    final canSignIn =
        available && !_verifyingSignIn && widget.setupSignIn != null;
    final canVerify =
        signInNeedsVerification(_signInFailure) &&
        SignInVerificationScope.maybeOf(context) != null;
    return PopScope(
      canPop: view.completed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_signingIn) unawaited(_close());
      },
      child: OnboardingFrame(
        view: view,
        copy: copy,
        setupStep: _step,
        setupTotal: widget.telemetry == null
            ? CompactSetupStep.signIn.index + 1
            : CompactSetupStep.values.length,
        canGoBack: !log,
        interactionBlocked: _signingIn,
        canContinue: available && (!log || view.facts.logReady),
        nextLabelKey: signIn ? 'skipStep' : null,
        nextIsPrimary: !signIn,
        windowBar: widget.windowBar,
        onSkip: signIn || !available ? null : advance,
        onBack: () => setState(
          () => _step = signIn ? CompactSetupStep.log : CompactSetupStep.signIn,
        ),
        onClose: () => unawaited(_close()),
        onNext: advance,
        body: view.completed
            ? const SizedBox.shrink()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_step == CompactSetupStep.telemetry)
                    OnboardingTelemetryStep(port: widget.telemetry!)
                  else if (log)
                    OnboardingStepBody(controller: controller, copy: copy)
                  else if (!view.facts.onlineChoicesReviewed)
                    // Same panel as step 1: status line, then the action.
                    _signInPanel(copy, [
                      if (widget.setupSignIn == null)
                        Text(copy.text('unavailable')),
                      if (_signInFailure case final code?)
                        Text(copy.failure(code, alwaysShowCode: true)),
                      if (_verifyUnavailable)
                        Text(copy.text('signInVerifyUnavailable')),
                      Wrap(
                        spacing: context.tokens.space.sm,
                        runSpacing: context.tokens.space.sm,
                        children: [
                          if (canVerify)
                            StarBridgeActionButton(
                              controlKey: const Key(
                                'onboarding-verify-identity',
                              ),
                              kind: StarBridgeActionKind.primary,
                              onActivate: canSignIn
                                  ? (source) => unawaited(_verifySignIn(source))
                                  : null,
                              child: Text(copy.text('signInVerifyAction')),
                            ),
                          StarBridgeActionButton(
                            controlKey: const Key('onboarding-sign-in'),
                            // The step's own action is the page's primary
                            // button; the footer's 跳过此步 is secondary (WG1-7).
                            kind: canVerify
                                ? StarBridgeActionKind.secondary
                                : StarBridgeActionKind.primary,
                            onActivate: canSignIn
                                ? (_) => unawaited(_setupSignIn())
                                : null,
                            child: Text(
                              copy.text(
                                _signInFailure == null
                                    ? 'setupSignIn'
                                    : 'retry',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ]),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final copy = OnboardingCopy(Localizations.localeOf(context));
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        if (widget.appBehavior != null) widget.appBehavior!,
        if (widget.deviceReview != null) widget.deviceReview!,
        if (widget.localStatistics != null) widget.localStatistics!,
        if (widget.localHistory != null) widget.localHistory!,
        if (widget.nativeOverlay != null) widget.nativeOverlay!,
        if (widget.onlineReview != null) widget.onlineReview!,
        if (widget.profile != null) widget.profile!,
        if (widget.recognition != null) widget.recognition!,
      ]),
      builder: (context, _) {
        final view = widget.controller.value;
        if (widget.controller.twoStepSetup) return _twoStepSetup(copy, view);
        final deviceBusy =
            widget.appBehavior?.value.busy == true ||
            widget.deviceReview?.value.busy == true ||
            widget.localStatistics?.value.busy == true ||
            widget.localHistory?.value.busy == true ||
            widget.nativeOverlay?.value.busy == true ||
            widget.onlineReview?.value.busy == true;
        return PopScope(
          canPop: view.completed,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) unawaited(_close());
          },
          child: RadioGroup<OnboardingMode>(
            groupValue: view.mode,
            onChanged: (mode) {
              if (mode != null && widget.onlineReview?.value.busy != true) {
                widget.controller.chooseMode(mode);
                if (mode == OnboardingMode.online) {
                  unawaited(widget.controller.run(OnboardingAction.applyMode));
                }
              }
            },
            child: OnboardingFrame(
              view: view,
              copy: copy,
              body: OnboardingStepBody(
                controller: widget.controller,
                copy: copy,
                appBehavior: widget.appBehavior,
                deviceReview: widget.deviceReview,
                editDeviceSettings: widget.editDeviceSettings,
                localStatistics: widget.localStatistics,
                localHistory: widget.localHistory,
                nativeOverlay: widget.nativeOverlay,
                openNativePreview: widget.openNativePreview,
                onlineReview: widget.onlineReview,
                profile: widget.profile,
                recognition: widget.recognition,
              ),
              verifyStatus: widget.recognition == null
                  ? null
                  : copy.text(recognitionStatusKey(widget.recognition!.value)),
              nextLabelKey:
                  view.step == OnboardingStep.verify &&
                      widget.recognition?.value.passed != true
                  ? 'skipStep'
                  : null,
              interactionBlocked:
                  deviceBusy || widget.profile?.value.saving == true,
              canGoBack: widget.controller.canGoBack,
              showWelcomeIntro: !widget.controller.skipWelcomeIntro,
              canContinue:
                  !deviceBusy &&
                  widget.controller.canContinue &&
                  (view.step != OnboardingStep.mode ||
                      widget.onlineReview?.value.snapshot.retainsSession !=
                          true) &&
                  (view.step != OnboardingStep.online ||
                      view.mode != OnboardingMode.online ||
                      widget.onlineReview == null ||
                      !widget.onlineReview!.value.error &&
                          widget
                              .onlineReview!
                              .value
                              .snapshot
                              .identityConfirmed) &&
                  (view.step != OnboardingStep.local ||
                      widget.appBehavior == null ||
                      widget.appBehavior!.value.saved &&
                          !widget.appBehavior!.value.dirty) &&
                  (view.step != OnboardingStep.local ||
                      widget.deviceReview == null ||
                      widget.deviceReview!.value.snapshot.state ==
                          DeviceReviewState.reviewed) &&
                  (view.step != OnboardingStep.local ||
                      widget.localStatistics == null ||
                      (!widget.localStatistics!.value.error &&
                          widget.localStatistics!.value.snapshot.choiceSaved)),
              onNext: () => unawaited(widget.controller.next()),
              onBack: widget.controller.back,
              onClose: () => unawaited(_close()),
            ),
          ),
        );
      },
    );
  }
}
