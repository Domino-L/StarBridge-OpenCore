import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/brand/scm_success_motion.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../onboarding/onboarding_copy.dart';
import '../settings/scm_route_port.dart';
import '../settings/login_diagnostics_scope.dart';
import '../settings/scm_route_settings.dart';
import 'account_operation_motion.dart';
import 'account_models.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'account_details_readiness.dart';
import 'account_module.dart';
import 'account_login_browser_link.dart';
import 'account_login_browser_fallback.dart';
import 'account_visible_reads.dart';

// One route per module: repeated clicks must not create competing login flows.
final _openDialogs = Expando<bool>();
bool isAccountLoginDialogOpen(AccountModule module) =>
    _openDialogs[module] == true;

Future<void> showAccountLoginDialog(
  BuildContext context,
  AccountModule module, {
  InteractionSource? source,
}) async {
  if (_openDialogs[module] == true || !module.projection.value.canLogin) return;
  _openDialogs[module] = true;
  try {
    final openingSource =
        source ?? StarBridgeActivationOrigin.sourceOf(context);
    late StarBridgeDialogRoute<void> owned;
    await showStarBridgeDialog<void>(
      context,
      source: openingSource,
      barrierDismissible: false,
      onRouteCreated: (route) => owned = route,
      builder: (_) =>
          _LoginDialog(module: module, route: owned, source: openingSource),
    );
  } finally {
    _openDialogs[module] = null;
  }
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({
    required this.module,
    required this.route,
    required this.source,
  });
  final AccountModule module;
  final StarBridgeDialogRoute<void> route;
  final InteractionSource source;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

// Stage 2 waits for the details the account page shows after sign-in; it
// never holds the user longer than this (the page keeps reading afterwards).
const accountLoginDetailsLimit = Duration(seconds: 20);

class _LoginDialogState extends State<_LoginDialog> {
  // Three stages (user request 2026-10-22): authorize, load details, done.
  bool _authorized = false;
  bool _success = false;
  bool _closing = false;
  bool _detecting = false;
  late final _checking = switch (widget.module) {
    final ScmRouteCheckingProvider provider => provider.routeChecking,
    _ => null,
  };
  void _routeChanged() => setState(() {});
  ScmRouteRedetection? _routeDetection;
  Object? _routeDetectionError;
  void Function()? _releaseReads;
  Timer? _loadingPoll, _loadingLimit;
  Timer? _diagnosticsFeedbackTimer;
  bool _copyingDiagnostics = false;
  String? _diagnosticsFeedback;
  late InteractionSource _motionSource = widget.source;

  @override
  void initState() {
    super.initState();
    widget.module.projection.addListener(_changed);
    _checking?.addListener(_routeChanged);
    // Start only after the dialog is mounted, never on page entry.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closing) {
        unawaited(
          runAccountMotionCommand(
            widget.module,
            AccountOperation.signingIn,
            _motionSource,
            widget.module.beginLogin,
          ),
        );
      }
    });
  }

  void _changed() {
    final succeeded = widget.module.takeLoginSuccessFeedback();
    if (succeeded && !_authorized && mounted) {
      // Read the staged details now, as the account page would.
      _releaseReads = widget.module.holdVisibleReads();
      _loadingLimit = Timer(accountLoginDetailsLimit, _detailsLoaded);
      _loadingPoll = Timer.periodic(
        const Duration(milliseconds: 150),
        (_) => _checkDetails(),
      );
      _authorized = true;
    }
    // Every projection change rebuilds the dialog (waiting, cancelling, ...).
    if (mounted) setState(() {});
    _checkDetails();
  }

  void _checkDetails() {
    if (_authorized && !_success && widget.module.signedInDetailsSettled) {
      _detailsLoaded();
    }
  }

  void _detailsLoaded() {
    _loadingPoll?.cancel();
    _loadingLimit?.cancel();
    if (mounted && !_success) setState(() => _success = true);
  }

  Future<void> _redetect(ScmRouteRedetectionPort port) async {
    if (!mounted || _closing || _detecting || !widget.route.isCurrent) return;
    setState(() {
      _detecting = true;
      _routeDetection = null;
      _routeDetectionError = null;
    });
    try {
      final result = await port.redetect();
      if (mounted) setState(() => _routeDetection = result);
    } catch (error) {
      if (mounted) setState(() => _routeDetectionError = error);
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Future<void> _copyDiagnostics() async {
    if (_copyingDiagnostics || _closing || !widget.route.isCurrent) return;
    final failure = widget.module.projection.value.failure;
    bool stillFailed() =>
        mounted &&
        !_closing &&
        widget.route.isCurrent &&
        failure != null &&
        widget.module.projection.value.failure == failure &&
        widget.module.projection.value.operation !=
            AccountOperation.signingIn &&
        widget.module.projection.value.operation !=
            AccountOperation.cancellingLogin;
    final reader = LoginDiagnosticsScope.maybeReader(context);
    _diagnosticsFeedbackTimer?.cancel();
    setState(() {
      _copyingDiagnostics = true;
      _diagnosticsFeedback = null;
    });
    var message = 'account.login.diagnosticsFailed';
    try {
      if (reader == null) throw StateError('Login diagnostics unavailable');
      final text = await reader();
      if (!stillFailed()) return;
      await Clipboard.setData(ClipboardData(text: text));
      message = 'account.login.diagnosticsCopied';
    } on Object {
      // Keep the original login failure; report only the copy action result.
    } finally {
      if (mounted) {
        setState(() {
          _copyingDiagnostics = false;
          _diagnosticsFeedback = stillFailed() ? message : null;
        });
        _diagnosticsFeedbackTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _diagnosticsFeedback = null);
        });
      }
    }
  }

  Future<void> _close([
    InteractionSource source = InteractionSource.keyboard,
  ]) async {
    if (!mounted || _closing || !widget.route.isActive) return;
    setState(() {
      _closing = true;
      _motionSource = source;
    });
    if (widget.module.projection.value.operation ==
        AccountOperation.signingIn) {
      final result = await runAccountMotionCommand(
        widget.module,
        AccountOperation.cancellingLogin,
        source,
        widget.module.cancelLogin,
      );
      if (result.outcome != AccountActionOutcome.completed &&
          result.outcome != AccountActionOutcome.cancelled) {
        if (mounted) setState(() => _closing = false);
        return;
      }
    }
    if (!mounted) return;
    if (widget.module.projection.value.operation ==
        AccountOperation.cancellingLogin) {
      setState(() => _closing = false);
      return;
    }
    if (widget.route.isCurrent) {
      dismissStarBridgeDialog(context, source: source);
    } else {
      retireStarBridgeDialog(widget.route);
    }
  }

  @override
  void dispose() {
    _diagnosticsFeedbackTimer?.cancel();
    _loadingPoll?.cancel();
    _loadingLimit?.cancel();
    _releaseReads?.call();
    widget.module.projection.removeListener(_changed);
    _checking?.removeListener(_routeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final state = widget.module.projection.value;
    final redetection = switch (widget.module) {
      final ScmRouteRedetectionProvider provider
          when state.failure?.code ==
              'account.login_overseas_route_unreachable' =>
        provider.routeRedetection,
      _ => null,
    };
    final waiting = state.operation == AccountOperation.signingIn;
    final cancelling = state.operation == AccountOperation.cancellingLogin;
    final checking = _checking?.value == true;
    String? stageText() {
      if (_success) return strings.text('account.login.success');
      if (_authorized) return strings.text('account.login.loading');
      if (cancelling) return strings.text('account.login.cancelling');
      if (state.failure case final failure?) {
        return failure.code.startsWith('firstUse.')
            ? OnboardingCopy(Localizations.localeOf(context))
                  .failure(failure.code)
            : strings.text(failure.messageKey);
      }
      return null;
    }

    final stageMessage = stageText();
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_close());
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              unawaited(_close()),
        },
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            key: const Key('account-login-dialog'),
            title: Text(strings.text('account.login.action')),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _LoginStages(
                      stage: _success
                          ? 2
                          : _authorized
                          ? 1
                          : 0,
                    ),
                    const SizedBox(height: 16),
                    MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                        disableAnimations:
                            MediaQuery.disableAnimationsOf(context) ||
                            InteractionScope.of(context).reduceMotion ||
                            _motionSource == InteractionSource.keyboard,
                      ),
                      child: ScmSuccessMotion(
                        key: const Key('account-login-motion'),
                        play: _success,
                        loading:
                            !_success && (waiting || cancelling || _authorized),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (checking)
                      Text(strings.text('settings.scmRoute.checking')),
                    if (stageMessage != null)
                      Text(stageMessage)
                    else if (!checking)
                      Text(
                        strings.text(
                          waiting
                              ? 'account.login.waiting'
                              : 'account.signedOut.body',
                        ),
                      ),
                    AccountLoginBrowserFallback(
                      link: widget.module.loginBrowserLink,
                      signingIn: waiting && !_authorized,
                    ),
                    if (redetection != null)
                      ScmRouteDetectionFeedback(
                        detecting: _detecting,
                        result: _routeDetection,
                        error: _routeDetectionError,
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              if (state.failure != null && !waiting && !cancelling)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      controlKey: const Key('account-login-copy-diagnostics'),
                      onActivate: _closing || _copyingDiagnostics
                          ? null
                          : (_) => unawaited(_copyDiagnostics()),
                      child: Text(
                        strings.text('account.login.copyDiagnostics'),
                      ),
                    ),
                    if (_diagnosticsFeedback != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(strings.text(_diagnosticsFeedback!)),
                      ),
                  ],
                ),
              if (!_success && !_authorized && !waiting && !cancelling)
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.primary,
                  controlKey: const Key('account-login-retry'),
                  onActivate: state.canLogin && !_closing && !_detecting
                      ? (source) {
                          if (!mounted ||
                              _closing ||
                              _detecting ||
                              !widget.route.isCurrent ||
                              !widget.module.projection.value.canLogin) {
                            return;
                          }
                          setState(() {
                            _motionSource = source;
                            _routeDetection = null;
                            _routeDetectionError = null;
                            _diagnosticsFeedback = null;
                          });
                          unawaited(
                            runAccountMotionCommand(
                              widget.module,
                              AccountOperation.signingIn,
                              source,
                              widget.module.beginLogin,
                            ),
                          );
                        }
                      : null,
                  child: Text(strings.text('account.action.retry')),
                ),
              if (!_success &&
                  !_authorized &&
                  !waiting &&
                  !cancelling &&
                  redetection != null)
                StarBridgeActionButton(
                  controlKey: const Key('account-login-redetect-route'),
                  onActivate: _closing || _detecting
                      ? null
                      : (_) => _redetect(redetection),
                  child: Text(strings.text('settings.scmRoute.redetect')),
                ),
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: const Key('account-cancel-login'),
                onActivate: _closing || cancelling ? null : _close,
                child: Text(
                  _success || !waiting
                      ? MaterialLocalizations.of(context).closeButtonLabel
                      : strings.text('account.login.cancel'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Authorize · load details · signed in. Done steps carry a check.
class _LoginStages extends StatelessWidget {
  const _LoginStages({required this.stage});
  final int stage;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final style = Theme.of(context).textTheme.labelMedium;
    return Row(
      key: const Key('account-login-stages'),
      children: [
        for (final (i, key) in const [
          'account.login.stage.authorize',
          'account.login.stage.loading',
          'account.login.stage.done',
        ].indexed) ...[
          if (i > 0)
            SizedBox(
              width: 28,
              child: Divider(
                indent: 6,
                endIndent: 6,
                color: i <= stage ? colors.stateAccent : colors.textDisabled,
              ),
            ),
          Expanded(
            child: Text(
              '${i < stage || stage == 2 ? '✓' : '${i + 1}'} ${strings.text(key)}',
              textAlign: TextAlign.center,
              softWrap: true,
              style: style?.copyWith(
                color: i < stage || stage == 2
                    ? colors.success
                    : i == stage
                    ? colors.stateAccent
                    : colors.textDisabled,
                fontWeight: i == stage ? FontWeight.w600 : null,
              ),
            ),
          ),
        ],
      ],
    );
  }
}
