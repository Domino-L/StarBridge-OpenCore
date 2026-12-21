import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../onboarding/connection_mode_port.dart';
import '../onboarding/onboarding_copy.dart';
import '../settings/settings_capability_row.dart';
import '../settings/settings_entry_dialog.dart';
import '../settings/v2/settings_layout.dart';
import 'account_authorization_upgrade.dart';
import 'account_migration_controller.dart';
import 'account_models.dart';
import 'account_module.dart';
import 'account_operation_motion.dart';
import 'account_session_views.dart';
import 'account_signed_in_view.dart';
import 'account_view_components.dart';
import 'account_visible_reads.dart';
import 'game_identity_verification.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({
    required this.module,
    this.footer,
    this.localStatus,
    this.localRecognition,
    this.gameIdentity,
    this.migration,
    this.headerCells = const [],
    this.connectionMode,
    super.key,
  });

  /// Display only: tells the page the account changed and needs a restart
  /// (STUCK-PATHS-0742 #5). Grants no traffic or sign-in permission.
  final ConnectionModeControl? connectionMode;

  /// Game log and current game cells shown in the header strip.
  final List<Widget> headerCells;

  final AccountModule module;
  final Widget? footer;
  final Widget? localStatus;
  final Widget? localRecognition;
  final GameIdentityVerificationPort? gameIdentity;
  final AccountMigrationController? migration;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final ScrollController _scrollController = ScrollController();
  // 2026-10-21: after a sign-in this page showed cached details for over a
  // minute while the warm-up queue yielded to the user's clicks. What the page
  // shows is read now and is not cancelled by clicks while it is open.
  late void Function() _releaseVisibleReads;

  // A failed patch uses the same message and retry action as other errors.
  // Keep it beside the selects even when the banner has scrolled offscreen.
  int? _savingGeneration;
  AccountFailure? _preferenceFailure;

  void _trackPreferenceSave() {
    final current = widget.module.projection.value;
    if (_savingGeneration == current.generation && current.isSignedIn) {
      _preferenceFailure = current.failure;
    } else if (!identical(current.failure, _preferenceFailure)) {
      _preferenceFailure = null;
    }
    _savingGeneration = current.operation == AccountOperation.savingPreferences
        ? current.generation
        : null;
  }

  void _attach() {
    _releaseVisibleReads = widget.module.holdVisibleReads();
    _trackPreferenceSave();
    widget.module.projection.addListener(_trackPreferenceSave);
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(AccountPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.module, widget.module)) {
      oldWidget.module.projection.removeListener(_trackPreferenceSave);
      _releaseVisibleReads();
      _preferenceFailure = null;
      _savingGeneration = null;
      _attach();
    }
  }

  @override
  void dispose() {
    widget.module.projection.removeListener(_trackPreferenceSave);
    _releaseVisibleReads();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return ValueListenableBuilder<AccountProjection>(
      valueListenable: widget.module.projection,
      builder: (context, projection, _) {
        final signedIn =
            projection.sessionState == AccountSessionState.signedIn;
        final content = LayoutBuilder(
          builder: (context, constraints) {
            final padding = signedIn
                ? settingsPagePadding
                : EdgeInsetsDirectional.fromSTEB(
                    tokens.space.xl,
                    tokens.space.lg,
                    tokens.space.xl,
                    tokens.space.xxl,
                  );
            return SingleChildScrollView(
              controller: _scrollController,
              padding: EdgeInsetsDirectional.fromSTEB(
                padding.start,
                padding.top,
                math.max(0, padding.end - StarBridgeEdgeScroll.laneOf(context)),
                padding.bottom,
              ),
              child: Align(
                alignment: AlignmentDirectional.topCenter,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: !signedIn
                        ? tokens.density.contentMaxWidth * 1.25
                        : settingsContentMaxWidth,
                  ),
                  child: _content(context, projection),
                ),
              ),
            );
          },
        );
        return LoadingContentProbe(
          route: '/settings/account',
          status: switch (projection.sessionState) {
            AccountSessionState.loading => LoadingContentStatus.waiting,
            AccountSessionState.signedIn ||
            AccountSessionState.legacySignedIn =>
              projection.isBusy
                  ? LoadingContentStatus.partial
                  : LoadingContentStatus.data,
            _ => LoadingContentStatus.unavailable,
          },
          items: projection.profile == null ? 0 : 1,
          child: content,
        );
      },
    );
  }

  Widget? _message(BuildContext context, AccountProjection projection) {
    final owner = widget.module;
    // On the First Use lane the authorization card says it.
    if (projection.failure case final failure?
        when !isAuthorizationUpgradeRefusal(owner, failure)) {
      return AccountMessagePanel(
        kind: AccountNoticeKind.failure,
        messageKey: failure.messageKey,
        message: failure.code.startsWith('firstUse.')
            ? OnboardingCopy(Localizations.localeOf(context))
                  .failure(failure.code)
            : null,
        actionKey: failure.retryable ? 'account.action.retry' : null,
        onActionSource: failure.retryable
            ? (source) {
                if (!mounted ||
                    !identical(widget.module, owner) ||
                    owner.projection.value.generation !=
                        projection.generation ||
                    !identical(owner.projection.value.failure, failure)) {
                  return;
                }
                unawaited(
                  runAccountMotionCommand(
                    owner,
                    failure.code.startsWith('firstUse.')
                        ? AccountOperation.signingIn
                        : AccountOperation.refreshing,
                    source,
                    failure.code.startsWith('firstUse.')
                        ? owner.beginLogin
                        : owner.refresh,
                  ),
                );
              }
            : null,
      );
    } else if (projection.notice case final notice?) {
      return AccountMessagePanel(
        kind: notice.kind,
        messageKey: notice.messageKey,
      );
    }
    return null;
  }

  Widget _content(BuildContext context, AccountProjection projection) {
    final owner = widget.module;
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final signedIn = projection.sessionState == AccountSessionState.signedIn;
    final message = _message(context, projection);
    final byPreferences =
        signedIn &&
        (projection.failure != null
            ? identical(_preferenceFailure, projection.failure)
            : projection.notice?.messageKey.startsWith(
                    'account.preferences.',
                  ) ==
                  true);
    return AccountChangedRestartGate(
      mode: widget.connectionMode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (signedIn) ...[
            Text(
              strings.text('settings.accountIdentity'),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            SizedBox(height: tokens.space.xxs),
            Text(
              strings.text('account.page.description'),
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.colors.textSecondary),
            ),
            SizedBox(height: tokens.space.xl),
          ],
          if (!byPreferences && message != null) ...[
            message,
            SizedBox(height: tokens.space.md),
          ],
          if (projection.needsAuthorizationUpgrade) ...[
            SettingsGroup(
              key: const Key('account-authorization-upgrade-card'),
              rows: [
                SettingsRow(
                  title: strings.text('account.authorizationUpgrade.title'),
                  hint: strings.text(
                    authorizationUpgradeNeedsRestart(owner)
                        ? 'account.authorizationUpgrade.restartRequired'
                        : 'account.authorizationUpgrade.body',
                  ),
                  hintColor: tokens.colors.warning,
                  trailing: authorizationUpgradeNeedsRestart(owner)
                      ? null
                      : StarBridgeActionButton(
                          controlKey: const Key(
                            'account-authorization-upgrade-sign-in',
                          ),
                          onActivate: projection.isBusy
                              ? null
                              : (source) {
                                  if (!owner
                                      .projection
                                      .value
                                      .needsAuthorizationUpgrade) {
                                    return;
                                  }
                                  unawaited(
                                    runAuthorizationUpgrade(owner, source),
                                  );
                                },
                          child: Text(
                            AppStrings.of(context)
                                .text('account.authorizationUpgrade.action'),
                          ),
                        ),
                ),
              ],
            ),
            SizedBox(height: tokens.space.md),
          ],
          switch (projection.sessionState) {
            AccountSessionState.loading => AccountLoadingView(
              projection: projection,
              module: widget.module,
            ),
            AccountSessionState.signedOut => AccountSignedOutView(
              projection: projection,
              module: widget.module,
              reason: AccountSignedOutReason.noSession,
              headerCells: widget.headerCells,
            ),
            AccountSessionState.credentialTemporarilyUnavailable =>
              AccountSignedOutView(
                projection: projection,
                module: widget.module,
                reason: AccountSignedOutReason.credentialTemporarilyUnavailable,
              ),
            AccountSessionState.reauthorizationRequired => AccountSignedOutView(
              projection: projection,
              module: widget.module,
              reason: AccountSignedOutReason.reauthorizationRequired,
            ),
            AccountSessionState.signedIn => AccountSignedInView(
              key: const Key('account-signed-in'),
              preferenceMessage: byPreferences ? message : null,
              footer: widget.footer,
              projection: projection,
              module: widget.module,
              localStatus: widget.localStatus,
              localRecognition: widget.localRecognition,
              gameIdentity: widget.gameIdentity,
              migration: widget.migration,
              headerCells: widget.headerCells,
            ),
            AccountSessionState.legacySignedIn ||
            AccountSessionState.legacyUnavailable => AccountLegacySessionView(
              projection: projection,
              module: widget.module,
            ),
          },
          if (!signedIn &&
              (widget.localStatus != null ||
                  widget.localRecognition != null)) ...[
            SizedBox(height: tokens.space.md),
            // Stacked, never side by side: two cards of different
            // heights left a hole beside the shorter one (D523).
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?widget.localStatus,
                if (widget.localStatus != null &&
                    widget.localRecognition != null)
                  SizedBox(height: tokens.space.md),
                ?widget.localRecognition,
              ],
            ),
          ],
          // 兑换码 shows only once redemption is connected; no
          // 暂未开放 placeholder (D793).
          if (!signedIn &&
              SettingsEntryOverrides.of(context)
                  .containsKey('entitlement-redemption')) ...[
            SizedBox(height: tokens.space.md),
            SettingsGroup(
              title: AppStrings.of(context)
                  .text('settings.v2.group.entitlements'),
              rows: const [SettingsCapabilityRow(id: 'entitlement-redemption')],
            ),
          ],
          if (widget.footer case final footer? when !signedIn) ...[
            SizedBox(height: tokens.space.md),
            footer,
          ],
        ],
      ),
    );
  }
}

/// STUCK-PATHS-0742 #5 (D811 丙): the signed-in account's identity changed
/// while the app ran; only a restart recovers it. The notice says so on top and
/// the rest of the page is greyed and inert, so it does not read as a second
/// problem. Shown for this reason only.
class AccountChangedRestartGate extends StatelessWidget {
  const AccountChangedRestartGate({
    required this.mode,
    required this.child,
    super.key,
  });

  final ConnectionModeControl? mode;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mode = this.mode;
    if (mode == null) return child;
    return ListenableBuilder(
      listenable: mode,
      child: child,
      builder: (context, child) {
        if (!mode.snapshot.accountChangedNeedsRestart) return child!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const AccountMessagePanel(
              key: Key('account-changed-restart'),
              kind: AccountNoticeKind.warning,
              messageKey: 'account.accountChanged.restart',
            ),
            SizedBox(height: context.tokens.space.md),
            ExcludeFocus(
              child: ExcludeSemantics(
                child: AbsorbPointer(
                  child: Opacity(opacity: 0.45, child: child),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
