import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/presence/account_presence_scope.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/account_models.dart';
import 'direct_messages_module.dart';

/// What the direct-message views say when reading is refused for the
/// account (0.7.4 TODO 29, user preview 11-21). The DM layer never decides
/// on its own that the account is dead: only the account projection does.
enum DirectIdentityNotice {
  none,

  /// Still confirming the account: grey, after 3 seconds.
  confirming,

  /// Recovering on its own: grey, after 3 seconds; a retry after a minute.
  recovering,

  /// Recovery really failed: orange, with the shell's reauthorize action.
  expired,

  /// This account has no relay account for messages yet: orange.
  notOpened,

  /// Signed out: the view was cleared to protect the previous account.
  signedOut,
}

DirectIdentityNotice directIdentityNotice(
  AccountSessionState? state, {
  required bool notOpened,
  required String? error,
}) {
  if (error != 'identity_unavailable') return DirectIdentityNotice.none;
  if (state == AccountSessionState.signedOut) {
    return DirectIdentityNotice.signedOut;
  }
  if (state == AccountSessionState.reauthorizationRequired) {
    return DirectIdentityNotice.expired;
  }
  if (notOpened) return DirectIdentityNotice.notOpened;
  if (state == null || state == AccountSessionState.loading) {
    return DirectIdentityNotice.confirming;
  }
  return DirectIdentityNotice.recovering;
}

/// The empty-list hint for an identity refusal: Core messages missing their
/// scope sync after the authorization update, not after "recovery".
String directIdentitySyncHint(BuildContext context, DirectMessagesModule module) =>
    directMessagesUseCore(module.port) &&
        AccountPresenceScope.maybeOf(context)?.account.value
                .needsAuthorizationUpgrade ==
            true
    ? 'identity.upgradeHint'
    : 'identity.syncHint';

/// The account facts for a view outside the shell's [AccountPresenceScope]:
/// the separate chat window gets them from the primary in its snapshot.
class DirectIdentityScope extends InheritedWidget {
  const DirectIdentityScope({
    required this.state,
    required this.notOpened,
    required super.child,
    this.resolveIssue,
    super.key,
  });
  final AccountSessionState? state;
  final bool notOpened;
  final VoidCallback? resolveIssue;
  static DirectIdentityScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DirectIdentityScope>();
  @override
  bool updateShouldNotify(DirectIdentityScope oldWidget) =>
      oldWidget.state != state ||
      oldWidget.notOpened != notOpened ||
      (oldWidget.resolveIssue == null) != (resolveIssue == null);
}

/// Synchronizes account access before the page handles any read or send.
final class DirectMessageAccountAccess {
  DirectMessageAccountAccess(this.module);
  final DirectMessagesModule module;
  ValueListenable<AccountProjection>? _account;
  AccountSessionState? _windowState;

  void bind(BuildContext context) {
    final window = DirectIdentityScope.maybeOf(context);
    final account = window == null
        ? AccountPresenceScope.maybeOf(context)?.account
        : null;
    if (!identical(account, _account)) {
      _account?.removeListener(_changed);
      _account = account?..addListener(_changed);
    }
    _windowState = window?.state;
    _changed();
  }

  void _changed() {
    final state = _account?.value.sessionState ?? _windowState;
    module.updateAccountAccess(
      signedOut: state == AccountSessionState.signedOut,
      authorizationExpired:
          state == AccountSessionState.reauthorizationRequired,
    );
  }

  void dispose() => _account?.removeListener(_changed);
}

/// Timing of the grey notice (user preview: silent first, then grey).
abstract final class DirectIdentityTiming {
  static const grey = Duration(seconds: 3);
  static const retry = Duration(minutes: 1);
}

/// The error line above the conversation. Identity failures follow
/// [directIdentityNotice]; every other error keeps its existing text.
class DirectMessageErrorNotice extends StatefulWidget {
  const DirectMessageErrorNotice({required this.module, super.key});
  final DirectMessagesModule module;

  @override
  State<DirectMessageErrorNotice> createState() =>
      _DirectMessageErrorNoticeState();
}

class _DirectMessageErrorNoticeState extends State<DirectMessageErrorNotice> {
  // Timers, not wall clock: the grey line and the retry appear on schedule.
  Timer? _greyTimer, _retryTimer;
  bool _greyOn = false, _greyShown = false, _retryShown = false;
  bool _why = false;

  @override
  void dispose() {
    _greyTimer?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }

  void _follow(bool grey) {
    if (grey == _greyOn) return;
    _greyOn = grey;
    _greyTimer?.cancel();
    _retryTimer?.cancel();
    _greyShown = _retryShown = false;
    if (!grey) return;
    _greyTimer = Timer(DirectIdentityTiming.grey, () {
      if (mounted) setState(() => _greyShown = true);
    });
    _retryTimer = Timer(DirectIdentityTiming.retry, () {
      if (mounted) setState(() => _retryShown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final window = DirectIdentityScope.maybeOf(context);
    final scope = window == null ? AccountPresenceScope.maybeOf(context) : null;
    // The scope only notifies when its notifier is replaced; follow the
    // projection itself so grey turns orange without another DM read.
    if (scope == null) return _notice(context, window, null);
    return ListenableBuilder(
      listenable: scope.account,
      builder: (context, _) => _notice(context, null, scope),
    );
  }

  Widget _notice(
    BuildContext context,
    DirectIdentityScope? window,
    AccountPresenceScope? scope,
  ) {
    final account = scope?.account.value;
    final module = widget.module;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('direct.$key');
    final colors = context.tokens.colors;
    final notice = directIdentityNotice(
      window?.state ?? account?.sessionState,
      notOpened:
          !directMessagesUseCore(module.port) &&
          (window?.notOpened ??
              account?.compatibility.relayAccountFeaturesUnavailable == true),
      error: module.error,
    );
    // Core messages need the new chat scopes: an older sign-in says so and
    // offers the shell's authorization update instead of "recovering".
    final upgrade =
        module.error == 'identity_unavailable' &&
        directMessagesUseCore(module.port) &&
        account?.needsAuthorizationUpgrade == true;
    final grey =
        !upgrade &&
        (notice == DirectIdentityNotice.confirming ||
            notice == DirectIdentityNotice.recovering);
    _follow(grey);
    if (module.error == null) return const SizedBox.shrink();
    Widget line(Widget child, {double side = 0}) => Padding(
      padding: EdgeInsets.symmetric(vertical: 8, horizontal: side),
      child: child,
    );
    if (upgrade) {
      final action = scope?.upgradeAuthorization;
      return line(
        _WarningBox(
          key: const ValueKey('direct-identity-upgrade'),
          message: t('identity.upgrade'),
          action: action == null
              ? null
              : StarBridgeActionButton(
                  controlKey: const ValueKey('direct-identity-upgrade-action'),
                  onActivate: (_) => action(),
                  child: Text(t('identity.upgradeAction')),
                ),
        ),
      );
    }
    switch (notice) {
      case DirectIdentityNotice.none:
        return line(
          Text(
            t('error.${module.error}'),
            style: TextStyle(color: colors.warning),
          ),
        );
      case DirectIdentityNotice.confirming:
      case DirectIdentityNotice.recovering:
        if (!_greyShown) {
          return const SizedBox.shrink(key: ValueKey('direct-identity-quiet'));
        }
        return line(
          Row(
            key: const ValueKey('direct-identity-grey'),
            children: [
              SizedBox.square(
                dimension: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  t(
                    notice == DirectIdentityNotice.confirming
                        ? 'identity.confirming'
                        : 'identity.recovering',
                  ),
                  style: TextStyle(color: colors.textSecondary),
                ),
              ),
              if (_retryShown) ...[
                const SizedBox(width: 8),
                StarBridgeActionButton(
                  controlKey: const ValueKey('direct-identity-retry'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: (_) => unawaited(module.retryIdentity()),
                  child: Text(t('identity.retry')),
                ),
              ],
            ],
          ),
          side: 12,
        );
      case DirectIdentityNotice.expired:
      case DirectIdentityNotice.notOpened:
        final expired = notice == DirectIdentityNotice.expired;
        final reauthorize = window?.resolveIssue ?? scope?.resolveIssue;
        return line(
          Container(
            key: ValueKey(
              expired ? 'direct-identity-expired' : 'direct-identity-closed',
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.warningSoft,
              borderRadius: context.tokens.shape.small,
              border: Border.all(color: colors.warning),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    StandardIcon(
                      StandardIconSemantic.warningAmber,
                      size: 16,
                      color: colors.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t(expired ? 'identity.expired' : 'identity.notOpened'),
                        style: TextStyle(color: colors.warning),
                      ),
                    ),
                    if (!expired || reauthorize != null) ...[
                      const SizedBox(width: 8),
                      StarBridgeActionButton(
                        controlKey: ValueKey(
                          expired
                              ? 'direct-identity-reauthorize'
                              : 'direct-identity-why',
                        ),
                        onActivate: (_) => expired
                            ? reauthorize!()
                            : setState(() => _why = !_why),
                        child: Text(
                          t(expired ? 'identity.reauthorize' : 'identity.why'),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!expired && _why)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      t('identity.whyBody'),
                      key: const ValueKey('direct-identity-why-body'),
                      style: TextStyle(color: colors.textSecondary),
                    ),
                  ),
              ],
            ),
          ),
        );
      case DirectIdentityNotice.signedOut:
        return line(
          Column(
            key: const ValueKey('direct-identity-signed-out'),
            children: [
              Text(
                t('identity.signedOut'),
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                t('identity.signedOutBody'),
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.textSecondary),
              ),
            ],
          ),
        );
    }
  }
}

class _WarningBox extends StatelessWidget {
  const _WarningBox({required this.message, this.action, super.key});
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.warningSoft,
        borderRadius: context.tokens.shape.small,
        border: Border.all(color: colors.warning),
      ),
      child: Row(
        children: [
          StandardIcon(
            StandardIconSemantic.warningAmber,
            size: 16,
            color: colors.warning,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: colors.warning)),
          ),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ],
      ),
    );
  }
}
