import '../../../shared/relay_service_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'dart:async';

import '../../presence/account_presence_scope.dart';
import '../../presence/manual_presence_widgets.dart';
import '../../presence/manual_presence.dart';
import 'account_identity_button.dart';
import 'navigation_prefetch.dart';
import '../../../shared/profile_card_header.dart';
import '../../../design_system/interaction/starbridge_segmented_control.dart';

import '../../../shared/embedded_avatar.dart';

import '../../../platform/window/native_viewport_visibility.dart';

import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_activation_origin.dart';
import '../../../design_system/interaction/starbridge_cascading_menu.dart';
import '../../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../../design_system/interaction/starbridge_tooltip.dart';
import '../../../design_system/surfaces/slanted_border.dart';
import '../../feature_registry.dart';
import '../../localization/app_strings.dart';
import '../chrome/shell_chrome_projection.dart';
import '../chrome/presence_color.dart';
import '../chrome/presence_label.dart';

class AccountMenu extends StatelessWidget {
  const AccountMenu({
    required this.destinations,
    required this.projection,
    required this.expanded,
    required this.onSelect,
    required this.onLogin,
    required this.onLogout,
    required this.onIssueAction,
    this.onAuthorizationUpgrade,
    this.manualPresence,
    this.accountHandle,
    this.wallpaperId,
    this.wallpaperBuilder,
    super.key,
  });

  final List<FeatureDescriptor> destinations;
  final ShellChromeProjection projection;
  final bool expanded;
  final ValueChanged<FeatureDescriptor> onSelect;
  final VoidCallback onLogin;
  final VoidCallback onLogout;
  final VoidCallback onIssueAction;
  final VoidCallback? onAuthorizationUpgrade;
  final ManualPresenceController? manualPresence;
  final String? accountHandle;
  final ValueListenable<String>? wallpaperId;
  final Widget Function(String? id)? wallpaperBuilder;

  @override
  Widget build(BuildContext context) {
    final scope = AccountPresenceScope.maybeOf(context);
    final manual = manualPresence ?? scope?.connection?.source.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([?manual, ?scope?.account]),
      builder: (context, _) => _buildMenu(context, scope),
    );
  }

  Widget _buildMenu(BuildContext context, AccountPresenceScope? scope) {
    final manual = manualPresence ?? scope?.connection?.source.controller;
    final offline = manual?.isOffline ?? false;
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    // Sign-in is always offered while signed out; only a re-authorization
    // issue already carries its own sign-in action.
    final auth =
        (!offline || projection.accountSignedIn) &&
        (projection.accountSignedIn ||
            projection.accountIssue?.domain != ConnectionStatusDomain.identity);
    Widget row(Widget label, {Widget? leading, Widget? trailing}) => Row(
      children: [
        if (leading != null) ...[leading, SizedBox(width: tokens.space.sm)],
        Expanded(child: label),
        if (trailing != null) ...[SizedBox(width: tokens.space.sm), trailing],
      ],
    );
    final entries = <StarBridgeCascadeEntry>[
      if (projection.accountIssue case final issue?)
        StarBridgeCascadeEntry(
          id: 'account-issue-action',
          label: strings.text(
            issue.domain == ConnectionStatusDomain.identity
                ? 'account.reauthorization.action'
                : 'account.action.retry',
          ),
          onActivate: projection.accountBusy ? null : (_) => onIssueAction(),
          child: row(
            Text(
              strings.text(
                issue.domain == ConnectionStatusDomain.identity
                    ? 'account.reauthorization.action'
                    : 'account.action.retry',
              ),
              style: TextStyle(
                color: _accountIssueTone(tokens, issue).foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
            leading: StarBridgeIcon(
              issue.domain == ConnectionStatusDomain.identity
                  ? StarBridgeIconSemantic.login
                  : StarBridgeIconSemantic.refresh,
              size: tokens.icons.medium,
              color: _accountIssueTone(tokens, issue).foreground,
            ),
          ),
        ),
      if (projection.accountNeedsAuthorizationUpgrade)
        StarBridgeCascadeEntry(
          id: 'account-authorization-upgrade',
          label: strings.text('account.authorizationUpgrade.menu'),
          onActivate: projection.accountBusy || onAuthorizationUpgrade == null
              ? null
              : (_) => onAuthorizationUpgrade!(),
          child: row(
            Text(strings.text('account.authorizationUpgrade.menu')),
            leading: StarBridgeIcon(
              StarBridgeIconSemantic.login,
              size: tokens.icons.medium,
            ),
          ),
        ),
      for (final descriptor in destinations)
        StarBridgeCascadeEntry(
          id: 'account-menu-${descriptor.id}',
          label: strings.text(descriptor.labelKey),
          before: identical(descriptor, destinations.first)
              ? Divider(height: tokens.space.md)
              : null,
          onActivate: (_) => onSelect(descriptor),
          wrapRow: descriptor.prefetch == null
              ? null
              : (child) => NavigationPrefetch(
                  prepare: descriptor.prefetch,
                  child: child,
                ),
          child: row(
            Text(
              strings.text(descriptor.labelKey),
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
            ),
            leading: StarBridgeIcon(descriptor.icon, size: tokens.icons.medium),
            trailing: StarBridgeIcon(
              StarBridgeIconSemantic.forward,
              size: tokens.icons.small,
            ),
          ),
        ),
      if (auth)
        StarBridgeCascadeEntry(
          id: projection.accountSignedIn
              ? 'account-menu-logout'
              : 'account-menu-login',
          label: strings.text(
            projection.accountSignedIn
                ? 'account.logout.action'
                : 'account.login.menu',
          ),
          before: Divider(height: tokens.space.md),
          // Sign-in opens the account page, which shows any login in progress.
          onActivate: projection.accountBusy && projection.accountSignedIn
              ? null
              : (_) => projection.accountSignedIn ? onLogout() : onLogin(),
          child: row(
            Text(
              strings.text(
                projection.accountSignedIn
                    ? 'account.logout.action'
                    : 'account.login.menu',
              ),
              style: projection.accountSignedIn
                  ? TextStyle(color: tokens.colors.danger)
                  : null,
            ),
            leading: StarBridgeIcon(
              projection.accountSignedIn
                  ? StarBridgeIconSemantic.logout
                  : StarBridgeIconSemantic.login,
              size: tokens.icons.medium,
              color: projection.accountSignedIn ? tokens.colors.danger : null,
            ),
          ),
        ),
    ];
    final header = _AccountMenuHeader(
      projection: projection,
      wallpaperId: wallpaperId,
      wallpaperBuilder: wallpaperBuilder,
      offline: offline,
      manual: manual,
      handle:
          accountHandle ?? scope?.account.value.identity.authoritativeHandle,
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: NativeViewportMenu(
        key: ValueKey((
          manual,
          manual?.snapshot.scope,
          projection.accountSignedIn,
        )),
        builder: (onOpen, onClose) => StarBridgeCascadingMenu(
          key: ValueKey((
            manual,
            manual?.snapshot.scope,
            projection.accountSignedIn,
          )),
          entries: entries,
          label: strings.text('top.account'),
          restorePointerFocus: false,
          header: header,
          headerTraversalEnabled: header.canSwitchPresence,
          onOpen: () {
            onOpen();
            unawaited(scope?.connection?.refresh());
          },
          onClose: onClose,
          builder: (context, controller, focus, toggle) {
            void activate(InteractionSource source) {
              if (source == InteractionSource.pointer) focus.unfocus();
              toggle(source);
            }

            return manual != null && (projection.accountSignedIn || offline)
                ? AccountIdentityButton(
                    avatar: _AccountAvatar(
                      imageData: projection.accountAvatarImageData,
                      label: _accountDisplayLabel(
                        strings,
                        projection,
                        offline: offline,
                      ),
                      signedIn: projection.accountSignedIn,
                      loading:
                          !offline && _accountIdentityIsLoading(projection),
                      presenceColor: presenceColor(
                        tokens.colors,
                        ownShownPresenceKey(manual),
                      ),
                      issueColor: projection.accountIssue == null
                          ? null
                          : _accountIssueTone(
                              tokens,
                              projection.accountIssue!,
                            ).foreground,
                    ),
                    name: _accountDisplayLabel(
                      strings,
                      projection,
                      offline: offline,
                    ),
                    gameId:
                        accountHandle ??
                        scope?.account.value.identity.authoritativeHandle,
                    issueLabel: projection.accountIssue == null
                        ? null
                        : strings.text(projection.accountIssue!.titleKey),
                    compact: !expanded,
                    menuOpen: controller.isOpen,
                    presence: manual,
                    focusNode: focus,
                    onActivate: activate,
                    onPressed: () =>
                        activate(currentStarBridgeActivationSource),
                  )
                : _AccountButton(
                    projection: projection,
                    expanded: expanded,
                    menuOpen: controller.isOpen,
                    focusNode: focus,
                    onActivate: activate,
                    onPressed: () =>
                        activate(currentStarBridgeActivationSource),
                  );
          },
        ),
      ),
    );
  }
}

class _AccountMenuHeader extends StatelessWidget {
  const _AccountMenuHeader({
    required this.projection,
    this.offline = false,
    this.manual,
    this.handle,
    this.wallpaperId,
    this.wallpaperBuilder,
  });

  final ShellChromeProjection projection;
  final bool offline;
  final ManualPresenceController? manual;
  final String? handle;
  final ValueListenable<String>? wallpaperId;
  final Widget Function(String? id)? wallpaperBuilder;

  // Includes cold start while the account identity is being confirmed.
  bool get _recovering =>
      (projection.accountSignedIn || projection.accountIdentityUnconfirmed) &&
      (projection.accountIdentityUnconfirmed || projection.accountBusy);

  bool get canSwitchPresence =>
      projection.accountIssue == null &&
      (projection.accountSignedIn || offline) &&
      !_recovering &&
      (manual?.canChange ?? false);

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final issue = projection.accountIssue;
    final issueTone = issue == null ? null : _accountIssueTone(tokens, issue);
    final accountLabel = _accountDisplayLabel(
      strings,
      projection,
      offline: offline,
    );
    final accountLoading = !offline && _accountIdentityIsLoading(projection);
    final signedOut =
        !projection.accountSignedIn &&
        !projection.accountIdentityUnconfirmed &&
        !accountLoading &&
        !offline;
    final recovering = _recovering;
    // An issue still comes first; signed out says what needs sign-in.
    final status = signedOut && issue == null
        ? strings.text('account.menu.signedOutStatus')
        : ownStatusText(context, projection, manual, offline: offline);
    final control = manual;
    final note = TextStyle(fontSize: 11.5, color: tokens.colors.textSecondary);
    return SizedBox(
      width: 300,
      child: ProfileCardHeader(
        name: accountLabel,
        banner: wallpaperBuilder == null
            ? null
            : wallpaperId == null
            ? wallpaperBuilder!(null)
            : ValueListenableBuilder<String>(
                valueListenable: wallpaperId!,
                builder: (context, id, _) =>
                    wallpaperBuilder!(projection.accountSignedIn ? id : null),
              ),
        handle: signedOut ? '' : handle ?? '',
        avatarImageData: projection.accountAvatarImageData,
        signedOut: signedOut,
        presenceKey: signedOut
            ? null
            : ownPresenceKey(projection, control, offline: offline),
        status: status,
        statusTone: issueTone?.foreground,
        below: Padding(
          padding: EdgeInsets.fromLTRB(
            tokens.space.sm,
            tokens.space.sm,
            tokens.space.sm,
            0,
          ),
          child: Column(
            key: const Key('account-app-presence'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (issue != null)
                Text(
                  issue.detail(strings),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: note,
                )
              else if (signedOut)
                Text(strings.text('account.menu.signedOutNote'), style: note)
              else if (recovering && !projection.accountSignedIn)
                Text(
                  strings.text('account.menu.recoveringNote'),
                  style: note.copyWith(color: tokens.colors.warning),
                )
              else if (control != null &&
                  (projection.accountSignedIn || offline)) ...[
                CallbackShortcuts(
                  // The themed track handles these keys itself. The native
                  // segments use directional focus within the header scope.
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                        FocusManager.instance.primaryFocus?.focusInDirection(
                          TraversalDirection.left,
                        ),
                    const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                        FocusManager.instance.primaryFocus?.focusInDirection(
                          TraversalDirection.right,
                        ),
                  },
                  child: StarBridgeSegmentedControl<PresenceVisibility>(
                    controlKey: const Key('account-presence-switch'),
                    segments: [
                      StarBridgeSegment(
                        value: PresenceVisibility.online,
                        label: manualPresenceText(
                          context,
                          'presence.selectOnline',
                        ),
                      ),
                      StarBridgeSegment(
                        value: PresenceVisibility.invisible,
                        label: manualPresenceText(
                          context,
                          'presence.invisible',
                        ),
                      ),
                    ],
                    value:
                        control.snapshot.confirmedMode ==
                            PresenceVisibility.invisible
                        ? PresenceVisibility.invisible
                        : PresenceVisibility.online,
                    onChanged: canSwitchPresence
                        ? (mode) => unawaited(control.select(mode))
                        : null,
                  ),
                ),
                SizedBox(height: tokens.space.xxs),
                // A pending, failed or unavailable switch says so (same copy
                // and key as the former submenu footer); otherwise the note.
                if (!recovering && (control.busy || control.failed || !control.canChange))
                  Text(
                    manualPresenceText(
                      context,
                      control.busy
                          ? 'presence.working'
                          : control.failed
                          ? 'presence.failed'
                          : 'presence.unavailable',
                    ),
                    key: const Key('manual-presence-feedback'),
                    style: note.copyWith(
                      color: control.failed ? tokens.colors.warning : null,
                    ),
                  )
                else if (RelayService.presence.blocked)
                  Text(serviceTitle(context, RelayService.presence), style: note)
                else
                  Text(
                    strings.text(
                      recovering
                          ? 'account.menu.recoveringNote'
                          : control.snapshot.confirmedMode ==
                                PresenceVisibility.invisible
                          ? 'account.menu.invisibleNote'
                          : 'account.menu.onlineNote',
                    ),
                    style: note.copyWith(
                      color: recovering ? tokens.colors.warning : null,
                    ),
                  ),
                if (control.snapshot.networkTakeover) ...[
                  SizedBox(height: tokens.space.xxs),
                  Text(
                    strings.text('networkTakeover.menu'),
                    key: const Key('account-connection-hint'),
                    style: note.copyWith(color: tokens.colors.warning),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton({
    required this.projection,
    required this.expanded,
    required this.menuOpen,
    required this.onPressed,
    this.onActivate,
    this.focusNode,
  });

  final ShellChromeProjection projection;
  final bool expanded;
  final bool menuOpen;
  final VoidCallback onPressed;
  final ValueChanged<InteractionSource>? onActivate;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final accountLabel = _accountDisplayLabel(strings, projection);
    final accountLoading = _accountIdentityIsLoading(projection);
    final height =
        (tokens.density.controlHeight *
                (MediaQuery.textScalerOf(context).scale(14) / 14))
            .clamp(tokens.density.controlHeight, tokens.density.topBarHeight);
    final issue = projection.accountIssue;
    final issueTone = issue == null ? null : _accountIssueTone(tokens, issue);
    final issueTitle = issue == null ? null : strings.text(issue.titleKey);
    final issueDetail = issue?.detail(strings);
    final presenceTooltip = issue == null
        ? '${strings.text('top.account')} · '
              '${strings.text(projection.presenceKey)} · '
              '${gamePresenceLabel(strings, projection)} · '
              '${strings.text(projection.syncKey)}'
        : '${strings.text('top.account')} · $issueTitle · $issueDetail';
    final upgrade = projection.accountNeedsAuthorizationUpgrade;
    final tooltip = upgrade
        ? '$presenceTooltip · ${strings.text('account.authorizationUpgrade.title')}'
        : presenceTooltip;
    final marker = StarBridgeIcon(
      StarBridgeIconSemantic.warning,
      key: const Key('account-authorization-upgrade-marker'),
      size: 12,
      color: tokens.colors.warning,
    );
    final avatar = _AccountAvatar(
      imageData: projection.accountAvatarImageData,
      label: accountLabel,
      signedIn: projection.accountSignedIn,
      loading: accountLoading,
      presenceColor: presenceColor(
        tokens.colors,
        projection.displayPresenceKey,
      ),
      issueColor: issueTone?.foreground,
    );
    return Semantics(
      container: true,
      liveRegion: issue != null,
      label: tooltip,
      child: StarBridgeTooltip(
        message: tooltip,
        excludeFromSemantics: true,
        consumeEscape: false,
        child: StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          controlKey: const Key('account-command'),
          focusNode: focusNode,
          minHeight: height,
          onActivate: (source) =>
              onActivate != null ? onActivate!(source) : onPressed(),
          nativeStyle: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(
              Size(tokens.density.controlHeight, height),
            ),
            maximumSize: WidgetStatePropertyAll(
              Size(
                expanded
                    ? tokens.density.navigationCompact
                    : tokens.density.controlHeight,
                height,
              ),
            ),
            padding: WidgetStatePropertyAll(
              expanded
                  ? EdgeInsetsDirectional.fromSTEB(
                      tokens.space.xs,
                      tokens.space.xxs,
                      tokens.space.sm,
                      tokens.space.xxs,
                    )
                  : EdgeInsets.zero,
            ),
            // 待办 58 定稿：斜切底块；静止时透明，露出账号区的斜切底板。
            shape: const WidgetStatePropertyAll(SlantedBorder()),
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (menuOpen ||
                  states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)) {
                return tokens.surfaces.selected.fill;
              }
              if (issueTone != null) {
                return issueTone.background.withValues(alpha: 0.72);
              }
              return Colors.transparent;
            }),
            foregroundColor: WidgetStatePropertyAll(tokens.colors.textPrimary),
            side: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return BorderSide(
                  color: tokens.colors.focusRing,
                  width: tokens.stroke.focusWidth,
                );
              }
              return BorderSide.none;
            }),
            overlayColor: WidgetStatePropertyAll(
              tokens.colors.accent.withValues(alpha: 0.10),
            ),
            elevation: const WidgetStatePropertyAll(0),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (upgrade && !expanded)
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    avatar,
                    PositionedDirectional(top: -2, end: -3, child: marker),
                  ],
                )
              else
                avatar,
              if (expanded) ...[
                SizedBox(width: tokens.space.xs),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        accountLabel,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      Text(
                        issueTitle ?? displayPresenceLabel(strings, projection),
                        key: issue == null
                            ? const Key('account-presence')
                            : const Key('account-status-issue'),
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              height: 1,
                              color:
                                  issueTone?.foreground ??
                                  presenceColor(
                                    tokens.colors,
                                    projection.displayPresenceKey,
                                  ),
                              fontWeight: issue == null
                                  ? null
                                  : FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
                if (upgrade) ...[SizedBox(width: tokens.space.xxs), marker],
                SizedBox(width: tokens.space.xxs),
                StarBridgeIcon(
                  StarBridgeIconSemantic.menuDown,
                  size: tokens.icons.small,
                  color: issueTone?.foreground ?? tokens.colors.textSecondary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar({
    this.imageData,
    required this.label,
    required this.signedIn,
    required this.presenceColor,
    this.loading = false,
    this.issueColor,
  });

  final String label;
  final String? imageData;
  final bool signedIn;
  final Color presenceColor;
  final bool loading;
  final Color? issueColor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final hasPhoto = signedIn && (imageData?.trim().isNotEmpty ?? false);
    final staticWait =
        resolveStarBridgeInteraction(context).reduceMotion ||
        resolveStarBridgeInitialReadSource(
              context,
              InteractionSource.programmatic,
            ) ==
            InteractionSource.keyboard;
    return Container(
      key: const Key('account-avatar-status'),
      clipBehavior: Clip.antiAlias,
      width: tokens.icons.large,
      height: tokens.icons.large,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hasPhoto ? null : tokens.surfaces.raised.fill,
        borderRadius: tokens.shape.small,
        border: hasPhoto
            ? null
            : Border.all(
                color: issueColor ?? presenceColor,
                width: issueColor == null
                    ? tokens.stroke.hairline
                    : tokens.stroke.regular,
              ),
      ),
      child: loading
          ? staticWait
                ? StarBridgeIcon(
                    StarBridgeIconSemantic.refresh,
                    size: tokens.icons.small,
                    color: issueColor ?? tokens.colors.info,
                  )
                : SizedBox.square(
                    dimension: tokens.icons.small,
                    child: CircularProgressIndicator(
                      key: const Key('account-avatar-loading'),
                      strokeWidth: tokens.stroke.strong,
                      color: issueColor ?? tokens.colors.info,
                    ),
                  )
          : signedIn
          ? EmbeddedAvatar(
              source: imageData,
              fallback: Text(
                label.characters.first.toUpperCase(),
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(color: tokens.colors.textPrimary),
              ),
            )
          : StarBridgeIcon(
              StarBridgeIconSemantic.account,
              size: tokens.icons.small,
              color: tokens.colors.textSecondary,
            ),
    );
  }
}

String _accountDisplayLabel(
  AppStrings strings,
  ShellChromeProjection projection, {
  bool offline = false,
}) {
  final label = projection.accountLabel.trim();
  if (label.isNotEmpty) {
    return label;
  }
  return strings.text(
    offline
        ? 'account.offlineMode'
        : _accountIdentityIsLoading(projection)
        ? projection.accountActivityKey ?? 'account.loading'
        : projection.accountIdentityUnconfirmed
        ? 'account.connectionPending'
        : 'account.notSignedIn',
  );
}

bool _accountIdentityIsLoading(ShellChromeProjection projection) =>
    projection.accountBusy &&
    !projection.accountSignedIn &&
    projection.accountLabel.trim().isEmpty;

({Color foreground, Color background}) _accountIssueTone(
  StarBridgeTokens tokens,
  ConnectionIssueProjection issue,
) {
  return (
    foreground: connectionIssueColor(tokens, issue),
    background: switch (issue.state) {
      ConnectionVisualState.normal => tokens.surfaces.status.fill,
      ConnectionVisualState.pending => tokens.colors.infoSoft,
      ConnectionVisualState.limited ||
      ConnectionVisualState.stale => tokens.colors.warningSoft,
      ConnectionVisualState.disconnected => tokens.colors.dangerSoft,
    },
  );
}
