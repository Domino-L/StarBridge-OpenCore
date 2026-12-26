import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;

import '../../design_system/interaction/starbridge_action_button.dart';

import 'package:flutter/material.dart';

import '../../design_system/brand/brand_lockup.dart';
import '../../design_system/brand/brand_lockup_spec.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../game_log/game_telemetry_copy.dart';
import 'onboarding_copy.dart';
import 'onboarding_models.dart';
import 'onboarding_progress.dart';

enum CompactSetupStep { log, signIn, telemetry }

class OnboardingFrame extends StatelessWidget {
  const OnboardingFrame({
    required this.view,
    required this.copy,
    required this.body,
    required this.canContinue,
    required this.onNext,
    required this.onBack,
    required this.onClose,
    this.interactionBlocked = false,
    this.canGoBack = true,
    this.showWelcomeIntro = true,
    this.verifyStatus,
    this.nextLabelKey,
    this.setupStep,
    this.setupTotal = 0,
    this.onSkip,
    this.nextIsPrimary = true,
    this.windowBar,
    super.key,
  });
  final OnboardingView view;
  final OnboardingCopy copy;
  final Widget body;
  final bool canContinue;
  final VoidCallback onNext, onBack, onClose;
  final bool interactionBlocked;
  final bool canGoBack;
  final bool showWelcomeIntro;

  /// Observed recognition-check result for the progress line, if any.
  final String? verifyStatus;

  /// Copy key overriding the primary button on the current step.
  final String? nextLabelKey;
  final CompactSetupStep? setupStep;
  final int setupTotal;

  /// Compact setup: 跳过此步 sits in the footer next to 继续 (WG1-7).
  final VoidCallback? onSkip;

  /// False when the footer's main action is only a skip; the step's own
  /// action (登录) is then the one primary button on the page.
  final bool nextIsPrimary;

  /// Wraps the page header (brand + 保存进度并关闭) in the window's own
  /// caption: drag, double-click, minimise / maximise / close. Supplied by the
  /// app: this page covers the shell and its top bar, so without it the
  /// window could not be moved or maximised (WG1-7).
  final Widget Function(Widget header)? windowBar;

  /// Compact setup: the step marker sits above the title, in the content
  /// column, with one segment per step (WG1-7).
  Widget _setupMarker(BuildContext context, int step) {
    final t = context.tokens;
    return Padding(
      padding: EdgeInsets.only(bottom: t.space.md),
      child: Row(
        children: [
          Text(
            copy
                .text('setupStep')
                .replaceAll('{step}', '$step')
                .replaceAll('{total}', '$setupTotal'),
            key: const Key('onboarding-setup-step'),
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: t.colors.accent, fontWeight: FontWeight.w600),
          ),
          SizedBox(width: t.space.md),
          for (var i = 1; i <= setupTotal; i++) ...[
            Container(
              width: 32,
              height: 3,
              decoration: BoxDecoration(
                color: i <= step
                    ? t.colors.accent
                    : t.colors.textSecondary.withValues(alpha: .25),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            if (i < setupTotal) const SizedBox(width: 4),
          ],
        ],
      ),
    );
  }

  Widget _content(BuildContext context) {
    final t = context.tokens;
    return SingleChildScrollView(
      key: const Key('onboarding-scroll'),
      padding: EdgeInsets.symmetric(horizontal: t.space.lg),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: setupStep == null ? 820 : 640),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: setupStep == null ? t.space.xl : t.space.xxl),
              if (setupStep case final step? when !view.completed)
                _setupMarker(context, step.index + 1),
              Semantics(
                header: true,
                child: Text(
                  view.completed
                      ? copy.text('done.title')
                      : setupStep == CompactSetupStep.telemetry
                      ? GameTelemetryCopy.of(Localizations.localeOf(context))
                            .title
                      : setupStep == CompactSetupStep.signIn
                      ? copy.text('setupSignInTitle')
                      : copy.title(view.step),
                  style: Theme.of(context).textTheme.displaySmall,
                ),
              ),
              SizedBox(height: t.space.sm),
              Text(
                view.completed
                    ? copy.text(
                        setupStep != null
                            ? 'setupDone'
                            : view.mode == OnboardingMode.online
                            ? 'done.lead.online'
                            : 'done.lead.local',
                      )
                    : setupStep == CompactSetupStep.telemetry
                    ? GameTelemetryCopy.of(Localizations.localeOf(context)).lead
                    : setupStep == CompactSetupStep.signIn
                    ? copy.text('setupSignInBody')
                    : setupStep == CompactSetupStep.log
                    ? copy.text('setupLogBody')
                    : copy.description(view.step),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: t.colors.textSecondary),
              ),
              SizedBox(height: t.space.xl),
              if (view.busy || view.error || !view.facts.available) ...[
                Semantics(
                  liveRegion: true,
                  child: Text(
                    view.busy
                        ? copy.text('busy')
                        : view.error
                        ? copy.failure(
                            view.errorCode ??
                                (setupStep == null
                                    ? null
                                    : 'firstUse.unavailable'),
                            alwaysShowCode: setupStep != null,
                          )
                        : copy.text('unavailable'),
                    style: TextStyle(
                      color: view.error
                          ? t.colors.warning
                          : t.colors.textSecondary,
                    ),
                  ),
                ),
                SizedBox(height: t.space.md),
              ],
              body,
              SizedBox(height: t.space.xxl),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final steps = view.visibleSteps
        .where((step) => showWelcomeIntro || step != OnboardingStep.welcome)
        .toList();
    return Scaffold(
      key: const Key('onboarding-page'),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final kind = onboardingProgressKind(box.maxWidth);
            final step = setupStep;
            final progress = step == null
                ? OnboardingProgress(
                    kind: kind,
                    view: view,
                    copy: copy,
                    steps: steps,
                    verifyStatus: verifyStatus,
                  )
                : const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                (windowBar ?? (Widget header) => header)(
                  Padding(
                    padding: EdgeInsets.all(t.space.lg),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: t.space.md,
                      runSpacing: t.space.sm,
                      children: [
                        // Same mark + wordmark as the app shell navigation.
                        Semantics(
                          label: copy.text('brand'),
                          child: const BrandLockup(
                            scale: BrandLockupScale.navigationExpanded,
                          ),
                        ),
                        // User 12-12 (survey1-firstrun-fix-3 B): in the
                        // first-use window the window close key saves and
                        // closes, so the page has no close button of its own.
                        if (windowBar == null)
                          StarBridgeActionButton(
                            controlKey: const Key('onboarding-close'),
                            kind: StarBridgeActionKind.secondary,
                            onActivate: _tap(
                              view.busy || interactionBlocked ? null : onClose,
                            ),
                            child: Text(
                              copy.text(
                                view.completed ? 'closePlain' : 'close',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (kind != OnboardingProgressKind.rail && step == null)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: t.space.lg),
                    child: progress,
                  ),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (kind == OnboardingProgressKind.rail)
                        SingleChildScrollView(child: progress),
                      Expanded(child: _content(context)),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: EdgeInsets.all(t.space.lg),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: t.space.md,
                    runSpacing: t.space.sm,
                    children: [
                      if (!view.completed &&
                          view.step != OnboardingStep.welcome &&
                          canGoBack)
                        StarBridgeActionButton(
                          controlKey: const Key('onboarding-back'),
                          kind: StarBridgeActionKind.secondary,
                          onActivate: _tap(
                            view.busy || interactionBlocked ? null : onBack,
                          ),
                          child: Text(copy.text('back')),
                        ),
                      if (onSkip case final skip? when !view.completed)
                        StarBridgeActionButton(
                          controlKey: step == CompactSetupStep.telemetry
                              ? const Key('onboarding-skip-telemetry')
                              : const Key('onboarding-skip-log'),
                          kind: StarBridgeActionKind.secondary,
                          onActivate: _tap(
                            view.busy || interactionBlocked ? null : skip,
                          ),
                          child: Text(copy.text('skipStep')),
                        ),
                      StarBridgeActionButton(
                        controlKey: const Key('onboarding-next'),
                        kind: nextIsPrimary || view.completed
                            ? StarBridgeActionKind.primary
                            : StarBridgeActionKind.secondary,
                        onActivate: _tap(
                          view.completed
                              ? onClose
                              : canContinue
                              ? onNext
                              : null,
                        ),
                        child: Text(
                          copy.text(
                            view.completed
                                ? 'enterApp'
                                : nextLabelKey ??
                                      (view.step == OnboardingStep.identity &&
                                              !view.facts.localIdentityConfirmed
                                          ? 'confirm'
                                          : view.step == OnboardingStep.summary
                                          ? 'finish'
                                          : 'next'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Native-style tap callback to a suite activation (source unused here).
ValueChanged<InteractionSource>? _tap(VoidCallback? onPressed) =>
    onPressed == null ? null : (_) => onPressed();
