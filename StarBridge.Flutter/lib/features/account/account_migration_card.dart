import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../settings/v2/settings_layout.dart';
import 'account_migration.dart';

/// Replaces the legacy data card while the relay offers migration. With the
/// switch off ([AccountMigrationState.unavailable]) callers keep the old card.
class AccountMigrationCard extends StatelessWidget {
  const AccountMigrationCard({
    required this.view,
    this.onRefresh,
    this.onMigrate,
    this.onRetry,
    this.onShowResult,
    super.key,
  });

  final AccountMigrationView view;
  final ValueChanged<InteractionSource>? onRefresh;
  final void Function(InteractionSource source)? onMigrate;
  final void Function(InteractionSource source)? onRetry;
  final void Function(InteractionSource source)? onShowResult;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final (color, textKey) = switch (view.state) {
      AccountMigrationState.completed => (
        tokens.colors.success,
        'account.migrate.completed',
      ),
      AccountMigrationState.failed => (
        tokens.colors.warning,
        'account.migrate.failed',
      ),
      AccountMigrationState.recoveryRequired => (
        tokens.colors.warning,
        'account.migrate.recoveryRequired',
      ),
      AccountMigrationState.migrating => (
        tokens.colors.stateAccent,
        view.stillWorking
            ? 'account.migrate.stillWorking'
            : 'account.migrate.migrating',
      ),
      _ => (tokens.colors.textSecondary, 'account.migrate.notLinked'),
    };
    final actions = [
      if (view.state == AccountMigrationState.notLinked)
        StarBridgeActionButton(
          controlKey: const Key('account-migrate-refresh'),
          onActivate: onRefresh,
          child: Text(strings.text('account.legacy.refresh')),
        ),
      ?_action(strings),
    ];
    return SettingsGroup(
      key: const Key('account-legacy-group'),
      title: strings.text('account.legacy.group'),
      footnote: strings.text('account.migrate.body'),
      rows: [
        SettingsRow(
          title: strings.text('account.migrate.title'),
          hint: strings.text(textKey),
          hintColor: color,
          trailing: actions.isEmpty
              ? null
              : ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 310),
                  child: Wrap(
                    spacing: tokens.space.sm,
                    runSpacing: tokens.space.sm,
                    children: actions,
                  ),
                ),
          below:
              view.state == AccountMigrationState.migrating &&
                  !view.stillWorking
              ? const LinearProgressIndicator(minHeight: 2)
              : view.state == AccountMigrationState.completed
              ? Text(
                  strings.text('account.migrate.oldVersions'),
                  key: const Key('account-migrate-old-versions'),
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: tokens.colors.textSecondary),
                )
              : null,
        ),
      ],
    );
  }

  Widget? _action(AppStrings strings) => switch (view.state) {
    AccountMigrationState.notLinked => StarBridgeActionButton(
      controlKey: const Key('account-migrate-start'),
      onActivate: onMigrate,
      child: Text(strings.text('account.migrate.action')),
    ),
    AccountMigrationState.failed => StarBridgeActionButton(
      controlKey: const Key('account-migrate-retry'),
      onActivate: onRetry,
      child: Text(strings.text('account.migrate.retry')),
    ),
    AccountMigrationState.completed when view.resultAvailable =>
      StarBridgeActionButton(
        controlKey: const Key('account-migrate-show-result'),
        onActivate: onShowResult,
        child: Text(strings.text('account.migrate.showResult')),
      ),
    _ => null,
  };
}
