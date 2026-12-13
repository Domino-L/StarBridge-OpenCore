import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/account/account_authorization_upgrade.dart';
import '../../features/account/account_models.dart';
import '../../features/account/account_module.dart';
import '../../features/notifications/starbridge_notification_toast.dart';
import '../localization/app_strings.dart';

class AuthorizationUpgradeNotice extends StatefulWidget {
  const AuthorizationUpgradeNotice({
    required this.account,
    required this.child,
    super.key,
  });

  final AccountModule account;
  final Widget child;

  @override
  State<AuthorizationUpgradeNotice> createState() =>
      _AuthorizationUpgradeNoticeState();
}

class _AuthorizationUpgradeNoticeState
    extends State<AuthorizationUpgradeNotice> {
  int? _notifiedGeneration;
  VoidCallback? _dismiss;
  AccountFailure? _restartNotified;
  VoidCallback? _dismissRestart;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.account.projection.addListener(_schedule);
    _schedule();
  }

  @override
  void didUpdateWidget(AuthorizationUpgradeNotice oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.account, widget.account)) return;
    oldWidget.account.projection.removeListener(_schedule);
    widget.account.projection.addListener(_schedule);
    _notifiedGeneration = null;
    _schedule();
  }

  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _update();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _update() {
    final owner = widget.account;
    final projection = owner.projection.value;
    _updateRestart(projection);
    if (_notifiedGeneration != projection.generation ||
        !projection.needsAuthorizationUpgrade) {
      _dismiss?.call();
      _dismiss = null;
    }
    if (!projection.needsAuthorizationUpgrade ||
        _notifiedGeneration == projection.generation) {
      return;
    }

    final strings = AppStrings.of(context);
    _notifiedGeneration = projection.generation;
    _dismiss = showStarBridgeNotificationToast(
      context,
      alignment: Alignment.bottomRight,
      duration: const Duration(seconds: 8),
      source: InteractionSource.programmatic,
      title: strings.text('account.authorizationUpgrade.title'),
      message: strings.text('account.authorizationUpgrade.body'),
      action: (
        label: strings.text('account.authorizationUpgrade.action'),
        activate: (source) {
          final current = owner.projection.value;
          if (identical(widget.account, owner) &&
              current.generation == projection.generation &&
              current.needsAuthorizationUpgrade) {
            unawaited(runAuthorizationUpgrade(owner, source));
          }
        },
      ),
    );
  }

  /// Each refusal on the First Use lane answers with one notice, whichever
  /// entry asked (menu, settings card or the notice's own button).
  void _updateRestart(AccountProjection projection) {
    final failure = projection.failure;
    if (!isAuthorizationUpgradeRefusal(widget.account, failure) ||
        identical(failure, _restartNotified)) {
      return;
    }
    _restartNotified = failure;
    _dismiss?.call();
    _dismiss = null;
    _dismissRestart?.call();
    final strings = AppStrings.of(context);
    _dismissRestart = showStarBridgeNotificationToast(
      context,
      alignment: Alignment.bottomRight,
      duration: const Duration(seconds: 8),
      source: InteractionSource.programmatic,
      title: strings.text('account.authorizationUpgrade.title'),
      message: strings.text('account.authorizationUpgrade.restartRequired'),
    );
  }

  @override
  void dispose() {
    widget.account.projection.removeListener(_schedule);
    _dismiss?.call();
    _dismissRestart?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
