import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/brand/scm_success_motion.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/embedded_avatar.dart';
import '../common/user_avatar_menu.dart';
import '../settings/settings_capability_row.dart';
import '../settings/settings_entry_dialog.dart';
import '../settings/v2/settings_layout.dart';
import 'account_compatibility_card.dart';
import 'account_header_strip.dart';
import 'account_login_dialog.dart';
import 'account_migration_controller.dart';
import 'account_migration_entry.dart';
import 'account_models.dart';
import 'account_module.dart';
import 'account_operation_motion.dart';
import 'account_profile_preferences_card.dart';
import 'account_view_components.dart';
import 'game_identity_verification.dart';
import 'game_identity_verification_dialog.dart';

class AccountSignedInView extends StatelessWidget {
  const AccountSignedInView({
    required this.projection,
    required this.module,
    this.preferenceMessage,
    this.footer,
    this.localStatus,
    this.localRecognition,
    this.gameIdentity,
    this.headerCells = const [],
    this.migration,
    super.key,
  });

  final AccountProjection projection;
  final AccountModule module;
  final Widget? preferenceMessage;
  final Widget? footer;
  final Widget? localStatus;
  final Widget? localRecognition;
  final GameIdentityVerificationPort? gameIdentity;

  /// Extra cells for the header strip (game log, current game).
  final List<Widget> headerCells;

  /// Old-account migration (plan item 9); null keeps the existing card.
  final AccountMigrationController? migration;

  @override
  Widget build(BuildContext context) {
    final gap = context.tokens.space.xl;
    final legacy = AccountCompatibilityCard(
      projection: projection,
      module: module,
      existingAccountOnly: true,
      compact: true,
    );
    Widget stack(List<Widget> groups) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, group) in groups.indexed) ...[
          if (index > 0) SizedBox(height: gap),
          group,
        ],
      ],
    );
    final preferences = AccountProfilePreferencesCard(
      key: ValueKey((module, projection.generation)),
      message: preferenceMessage,
      projection: projection,
      module: module,
    );
    final identity = _IdentityCard(
      identity: projection.identity,
      module: module,
      generation: projection.generation,
      verification: gameIdentity,
    );
    // D839-10 note: 关联旧账号 sits at the very bottom of the page.
    final oldAccount = migration == null
        ? legacy
        : AccountMigrationEntry(
            controller: migration!,
            module: module,
            fallback: legacy,
          );
    final overrides = SettingsEntryOverrides.of(context);
    final serviceRows = [
      if (overrides.containsKey('entitlement-redemption'))
        const SettingsCapabilityRow(id: 'entitlement-redemption'),
      if (overrides.containsKey('account-safety'))
        const SettingsCapabilityRow(id: 'account-safety'),
    ];
    // D954 (user picked 甲, SCM 资料偏好 moved below the game groups): one
    // column, every group the same width as the other settings pages.
    return stack([
      AccountHeader(
        key: const Key('account-header'),
        projection: projection,
        module: module,
        cells: headerCells,
      ),
      identity,
      ?localStatus,
      ?localRecognition,
      preferences,
      if (serviceRows.isNotEmpty)
        SettingsGroup(
          key: const Key('account-services'),
          title: AppStrings.of(context)
              .text('settings.v2.group.accountServices'),
          rows: serviceRows,
        ),
      _SessionCard(projection: projection, module: module),
      oldAccount,
    ]);
  }
}

class AccountHeader extends StatelessWidget {
  const AccountHeader({
    required this.projection,
    required this.module,
    this.cells = const [],
    super.key,
  });

  final AccountProjection projection;
  final AccountModule module;
  final List<Widget> cells;

  @override
  Widget build(BuildContext context) {
    final profile = projection.profile;
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    final displayName = profile?.displayName?.trim().isNotEmpty == true
        ? profile!.displayName!.trim()
        : strings.text('account.value.notSet');
    final live = projection.profileFreshness == AccountProfileFreshness.live;
    // D839 banner (user 12-12 "加高一些"): a larger avatar.
    final avatarSize = tokens.density.controlHeight * 2;
    final avatar = SizedBox.square(
      dimension: avatarSize + 6,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              alignment: Alignment.center,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: tokens.colors.accentSoft,
                borderRadius: tokens.shape.medium,
                border: Border.all(
                  color: tokens.colors.accent,
                  width: tokens.stroke.hairline,
                ),
                boxShadow: [
                  BoxShadow(
                    color: tokens.colors.accent.withValues(alpha: 0.18),
                    spreadRadius: 3,
                  ),
                ],
              ),
              child: UserAvatarMenu(
                name: displayName,
                isSelf: true,
                child: EmbeddedAvatar(
                  source: profile?.avatarImageData,
                  fallback: Text(
                    displayName.characters.first.toUpperCase(),
                    style: theme.headlineSmall?.copyWith(
                      color: tokens.colors.accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (live)
            PositionedDirectional(
              end: -3,
              bottom: -3,
              child: Container(
                key: const Key('account-header-presence'),
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: tokens.colors.success,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: tokens.surfaces.raised.fill,
                    width: 3,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final handle = projection.identity.authoritativeHandle;
    final identity = Row(
      children: [
        avatar,
        SizedBox(width: tokens.space.md + tokens.space.xxs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                displayName,
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: theme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: tokens.space.xxs),
              Text(
                profile?.email ?? strings.text('account.email.notShared'),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: theme.bodySmall?.copyWith(
                  color: tokens.colors.textSecondary,
                ),
              ),
              if (handle != null) ...[
                SizedBox(height: tokens.space.xs),
                _HandleChip(
                  label: strings.text('account.identity.handle'),
                  handle: handle,
                  confirmed:
                      projection.identity.state == AccountIdentityState.match,
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final refresh = StarBridgeIconAction(
      controlKey: const Key('account-refresh'),
      onActivate: projection.isBusy
          ? null
          : (source) {
              if (module.projection.value.isBusy) return;
              unawaited(
                runAccountMotionCommand(
                  module,
                  AccountOperation.refreshing,
                  source,
                  module.refresh,
                ),
              );
            },
      label: strings.text('account.action.refresh'),
      icon: StarBridgeIcon(StarBridgeIconSemantic.refresh),
    );
    return AccountHeroFrame(
      strip: AccountHeaderStrip(
        cells: [
          AccountIdentityHeaderCell(identity: projection.identity),
          ...cells,
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth <
              640 * MediaQuery.textScalerOf(context).scale(1)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                identity,
                SizedBox(height: tokens.space.sm),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: tokens.space.sm,
                  runSpacing: tokens.space.xs,
                  children: [
                    _ScmLoginBrand(
                      module: module,
                      key: const ValueKey('account-page-brand'),
                    ),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: tokens.space.sm,
                      runSpacing: tokens.space.xs,
                      children: [
                        AccountFreshnessBadge(
                          freshness: projection.profileFreshness,
                        ),
                        refresh,
                      ],
                    ),
                  ],
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: identity),
              _ScmLoginBrand(
                module: module,
                key: const ValueKey('account-page-brand'),
              ),
              SizedBox(width: tokens.space.md),
              AccountFreshnessBadge(freshness: projection.profileFreshness),
              SizedBox(width: tokens.space.sm),
              refresh,
            ],
          );
        },
      ),
    );
  }
}

class _HandleChip extends StatelessWidget {
  const _HandleChip({
    required this.label,
    required this.handle,
    required this.confirmed,
  });

  final String label;
  final String handle;
  final bool confirmed;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    final color = confirmed ? tokens.colors.success : tokens.colors.warning;
    return Container(
      key: const Key('account-header-handle'),
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.sm,
        vertical: tokens.space.xxs,
      ),
      decoration: BoxDecoration(
        color: tokens.surfaces.ground.fill.withValues(alpha: 0.5),
        border: Border.all(
          color: tokens.surfaces.raised.border,
          width: tokens.stroke.hairline,
        ),
        borderRadius: BorderRadius.circular(tokens.shape.radiusPill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(width: tokens.space.xs),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.labelSmall?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ),
          SizedBox(width: tokens.space.xs),
          Flexible(
            child: Text(
              handle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.labelSmall?.copyWith(
                color: tokens.colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScmLoginBrand extends StatefulWidget {
  const _ScmLoginBrand({required this.module, super.key});
  final AccountModule module;
  @override
  State<_ScmLoginBrand> createState() => _ScmLoginBrandState();
}

class _ScmLoginBrandState extends State<_ScmLoginBrand> {
  late final bool _play = !isAccountLoginDialogOpen(widget.module);
  @override
  Widget build(BuildContext context) => ScmSuccessMotion(
    key: const Key('scm-account-brand'),
    play: _play,
    brief: true,
  );
}

class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.identity,
    required this.module,
    required this.generation,
    this.verification,
  });

  final AccountIdentityProjection identity;
  final AccountModule module;
  final int? generation;
  final GameIdentityVerificationPort? verification;

  bool get _canVerify =>
      verification?.supportsGameIdentityVerification == true &&
      const {
        AccountIdentityState.verificationRequired,
        AccountIdentityState.reverifyRequired,
        AccountIdentityState.revoked,
      }.contains(identity.state);

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final presentation = accountIdentityPresentation(identity.state, tokens);
    final allowed = identity.sensitiveWritesAllowed;
    return SettingsGroup(
      key: const Key('account-identity-group'),
      title: strings.text('account.identity.title'),
      rows: [
        SettingsRow(
          title: strings.text(presentation.bodyKey),
          hint: strings.text(
            allowed
                ? 'account.identity.writesAllowed'
                : 'account.identity.writesBlocked',
          ),
          hintColor: allowed ? tokens.colors.success : presentation.color,
          trailing: verification == null
              ? null
              : StreamBuilder<void>(
                  stream: verification!.supportChanges,
                  builder: (context, _) {
                    final port = verification!;
                    if (!_canVerify) return const SizedBox.shrink();
                    return StarBridgeActionButton(
                      controlKey: const Key('account-verify-game-identity'),
                      onActivate: (source) => unawaited(
                        showGameIdentityVerificationDialog(
                          context,
                          port,
                          initialHandle: identity.detectedHandle,
                          source: source,
                          isCurrent: () =>
                              module.projection.value.generation == generation,
                          ownerChanges: module.projection,
                          onVerified: () => unawaited(module.refresh()),
                        ),
                      ),
                      child: Text(strings.text('account.gameIdentity.action')),
                    );
                  },
                ),
        ),
        if (identity.authoritativeHandle case final handle?)
          SettingsRow(
            title: strings.text('account.identity.handle'),
            trailing: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 310),
              child: SettingsValue(handle),
            ),
          ),
      ],
    );
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({required this.projection, required this.module});

  final AccountProjection projection;
  final AccountModule module;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final clearing = projection.operation == AccountOperation.clearingCache;
    final signingOut = projection.operation == AccountOperation.signingOut;
    return SettingsGroup(
      key: const Key('account-device-group'),
      title: strings.text('account.session.title'),
      rows: [
        SettingsRow(
          id: 'account-clear-cache',
          title: strings.text('account.cache.clear'),
          hint: strings.text('account.session.body'),
          below: !projection.supportsCacheClear
              ? Text(strings.text('account.action.unavailable'))
              : clearing
              ? AccountOperationWaiting(module: module)
              : null,
          trailing: StarBridgeActionButton(
            controlKey: const Key('account-clear-cache'),
            onActivate: projection.canClearProfileCache
                ? (source) => unawaited(
                    runAccountMotionCommand(
                      module,
                      AccountOperation.clearingCache,
                      source,
                      module.clearLocalCache,
                    ),
                  )
                : null,
            child: Text(
              strings.text(
                clearing ? 'account.cache.clearing' : 'account.cache.short',
              ),
            ),
          ),
        ),
        SettingsRow(
          id: 'account-logout',
          title: strings.text('account.logout.action'),
          trailing: StarBridgeActionButton(
            controlKey: const Key('account-logout'),
            tone: ActionTone.danger,
            onActivate: projection.canLogout
                ? (source) => unawaited(
                    runAccountMotionCommand(
                      module,
                      AccountOperation.signingOut,
                      source,
                      module.logout,
                    ),
                  )
                : null,
            child: Text(
              strings.text(
                signingOut
                    ? 'account.logout.signingOut'
                    : 'account.logout.short',
              ),
            ),
          ),
        ),
      ],
    );
  }
}
