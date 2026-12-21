import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/account_header_strip.dart';
import 'game_log_controller.dart';

/// Game log and current game cells for the account header strip.
class GameLogHeaderCell extends StatelessWidget {
  const GameLogHeaderCell.log({
    required this.controller,
    this.onPendingIdentity,
    super.key,
  }) : session = false;
  const GameLogHeaderCell.session({required this.controller, super.key})
    : session = true,
      onPendingIdentity = null;

  final GameLogController controller;
  final bool session;
  final VoidCallback? onPendingIdentity;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<GameLogView>(
    valueListenable: controller,
    builder: (context, value, _) {
      final t = context.tokens;
      final strings = AppStrings.of(context);
      String text(String key) => strings.text('gameLog.$key');
      final channel = value.channel;
      if (!session) {
        final pendingIdentity =
            value.visible &&
            value.error == null &&
            value.match != 'mismatch' &&
            value.enabled &&
            value.path == null &&
            value.localIdentityConfirmed == false;
        final (label, color) = !value.visible
            ? (text('sessionLoading'), t.colors.textSecondary)
            : value.error == 'ownerPending'
            ? (text('ownerPendingShort'), t.colors.textSecondary)
            : value.error != null || value.match == 'mismatch'
            ? (text('header.logAttention'), t.colors.warning)
            : !value.enabled &&
                  !(value.state == 'notSelected' &&
                      value.localIdentityConfirmed == false)
            ? (text('header.logStopped'), t.colors.textSecondary)
            : value.path != null ||
                  value.enabled && value.localIdentityConfirmed == true
            ? (
                text('header.logConnected').replaceAll('{channel}', channel),
                t.colors.success,
              )
            : pendingIdentity
            ? value.localIdentityBlocked == 'handleChanged'
                  ? (text('header.logHandleChanged'), t.colors.warning)
                  : value.localIdentityBlocked == 'confirmRequired'
                  ? (text('header.logConfirmRequired'), t.colors.warning)
                  : (text('header.logPendingAuto'), t.colors.textSecondary)
            : (text('header.logMissing'), t.colors.warning);
        return AccountHeaderCell(
          key: const Key('account-header-log'),
          label: text('header.log'),
          value: label,
          color: color,
          onTap: pendingIdentity ? onPendingIdentity : null,
        );
      }
      final locale = Localizations.localeOf(context);
      final place = value.locationDisplayName(
        locale.languageCode,
        locale.countryCode,
      );
      final playing = value.visible && value.state == 'identified';
      final label = !value.visible
          ? text('sessionLoading')
          : value.error == 'ownerPending'
          ? text('ownerPendingShort')
          : value.error != null
          ? text('sessionUnavailable')
          : playing
          ? [text('sessionPlaying'), ?place].join(' · ')
          : switch (value.state) {
              'notRunning' => text('sessionNotRunning'),
              'stopped' => text('sessionStopped'),
              'notSelected' => text('sessionNotConfigured'),
              _ => text('sessionDetecting'),
            };
      return AccountHeaderCell(
        key: const Key('account-header-session'),
        label: text('header.session'),
        value: label,
        color: playing
            ? t.colors.success
            : value.error != null
            ? t.colors.warning
            : t.colors.textSecondary,
      );
    },
  );
}
