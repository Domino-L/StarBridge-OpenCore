import 'dart:async';

import 'package:flutter/material.dart';

import '../settings/v2/settings_layout.dart';

import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../app/localization/account_card_title.dart';
import '../../app/routing/local_records_entry.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import 'gameplay_time_controller.dart';
import 'gameplay_account_total.dart';

String gameplayDuration(AppStrings strings, int seconds) => strings
    .text('gameplay.duration')
    .replaceAll('{hours}', '${seconds ~/ 3600}')
    .replaceAll('{minutes}', '${seconds ~/ 60 % 60}');

class GameplayTimePanel extends StatefulWidget {
  const GameplayTimePanel({
    required this.controller,
    this.onConfirmIdentity,
    this.localRecordsBuilder,
    super.key,
  });
  final GameplayTimeController controller;

  final Widget Function(bool? gameplayEnabled)? localRecordsBuilder;

  /// Opens the existing installed game identity review (Usage mode). Without
  /// it the identity error would only ask the user to wait.
  final Future<void> Function(BuildContext)? onConfirmIdentity;

  @override
  State<GameplayTimePanel> createState() => _GameplayTimePanelState();
}

class _GameplayTimePanelState extends State<GameplayTimePanel> {
  bool _dialogOpen = false;
  InteractionSource? _source;

  Future<void> _reset(InteractionSource source) async {
    if (_dialogOpen) return;
    _source = source;
    final controller = widget.controller;
    await controller.resetTime(() async {
      if (!mounted || controller != widget.controller || _dialogOpen) {
        return false;
      }
      _dialogOpen = true;
      try {
        return await showStarBridgeDialog<bool>(
              context,
              source: source,
              builder: (dialogContext) =>
                  ValueListenableBuilder<GameplayTimeView>(
                    valueListenable: controller,
                    builder: (context, value, _) {
                      if (!value.visible ||
                          value.operation != 'resetConfirmation') {
                        final route = ModalRoute.of(dialogContext);
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          // The dialog can still rebuild during its exit animation.
                          // Only remove this route, never pop the page beneath it.
                          if (dialogContext.mounted &&
                              route != null &&
                              route.isActive) {
                            Navigator.of(dialogContext)
                                .removeRoute(route, false);
                          }
                        });
                        return const SizedBox.shrink();
                      }
                      String text(String key) =>
                          AppStrings.of(context).text('gameplay.reset.$key');
                      return AlertDialog(
                        key: const Key('gameplay-reset-confirmation'),
                        title: Text(text('title')),
                        content: Text(text('body')),
                        actions: [
                          StarBridgeActionButton(
                            kind: StarBridgeActionKind.secondary,
                            controlKey: const Key('gameplay-reset-keep'),
                            onActivate: (source) =>
                                dismissStarBridgeDialog<bool>(
                                  dialogContext,
                                  source: source,
                                  result: false,
                                ),
                            child: Text(text('keep')),
                          ),
                          StarBridgeActionButton(
                            kind: StarBridgeActionKind.secondary,
                            tone: ActionTone.danger,
                            controlKey: const Key('gameplay-reset-confirm'),
                            onActivate: (source) =>
                                dismissStarBridgeDialog<bool>(
                                  dialogContext,
                                  source: source,
                                  result: true,
                                ),
                            child: Text(text('action')),
                          ),
                        ],
                      );
                    },
                  ),
            ) ??
            false;
      } finally {
        _dialogOpen = false;
      }
    });
  }

  Future<void> _import(InteractionSource source) async {
    if (_dialogOpen) return;
    _source = source;
    final controller = widget.controller;
    _dialogOpen = true;
    GameplayHistoryPreview? preview;
    try {
      final operation = controller.importHistory();
      if (controller.value.scanProgress != null) {
        await showStarBridgeDialog<void>(
          context,
          source: source,
          barrierDismissible: false,
          builder: (_) =>
              _HistoryScanDialog(controller: controller, source: source),
        );
      }
      await operation;
      if (!mounted || controller != widget.controller) return;
      preview = controller.value.preview;
      if (preview == null) return;
      final readyPreview = preview;
      await showStarBridgeDialog<void>(
        context,
        source: source,
        barrierDismissible: false,
        builder: (_) => _HistoryDialog(
          controller: controller,
          preview: readyPreview,
          source: source,
          onSourceChanged: (source) {
            if (mounted && controller == widget.controller) _source = source;
          },
        ),
      );
    } finally {
      _dialogOpen = false;
      if (preview != null) controller.cancelPreview(preview);
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => ValueListenableBuilder<GameplayTimeView>(
    valueListenable: widget.controller,
    builder: (context, state, _) {
      if (!state.visible) return const SizedBox.shrink();
      final controller = widget.controller;
      final tokens = context.tokens;
      final strings = AppStrings.of(context);
      String text(String key) => strings.text('gameplay.$key');
      final error = state.error;
      final status = state.busy
          ? state.operation ?? 'stats'
          : error == 'unsupported'
          ? 'unsupported'
          : error == 'visibilityUnconfirmed'
          ? 'visibilityError'
          : error == 'gameplay.ownerPending'
          ? 'ownerPending'
          : state.connectionUnavailable
          ? state.pauseReason!
          : error == 'identityUnconfirmed'
          ? 'identityError'
          : error == 'stopUnconfirmed' ||
                error != null && state.consent == 'declined'
          ? 'stopError'
          : error == 'unavailable'
          ? 'readError'
          : error != null
          ? 'error'
          : state.consent == 'unknown' && state.consentPending == 'identity'
          ? 'consentPendingIdentity'
          : state.consent != 'allowed'
          ? 'stopped'
          : state.recording
          ? 'recording'
          : state.gameState == 'unknown'
          ? 'gameUnknown'
          : 'waiting';
      final enabled =
          !state.busy && state.preview == null && error != 'unsupported';
      final theme = Theme.of(context);
      final statusColor = error != null
          ? tokens.colors.warning
          : tokens.colors.textSecondary;
      final records = widget.localRecordsBuilder;
      final showReset = widget.controller.resetSupported;
      final showRecordsEntry =
          records != null && LocalRecordsEntryScope.availableOf(context);
      final explanation = SettingsRow(
        key: const Key('gameplay-time-explanation'),
        id: 'gameplay-time-explanation',
        title: text('explanationTitle'),
        trailing: const SettingsChevron(),
        onActivate: (source) => _showExplanation(context, source),
      );
      final history = !state.historySupported
          ? null
          : SettingsRow(
              id: 'gameplay-history',
              title: text('historyTitle'),
              hint: [
                text('history.${state.historyError ?? state.historyState}'),
                if (state.historicalSeconds > 0)
                  '${text('importedTotal')} '
                      '${gameplayDuration(strings, state.historicalSeconds)}',
              ].join(' · '),
              hintKey: const Key('gameplay-history-status'),
              trailing: state.historyState == 'imported'
                  ? null
                  : StarBridgeActionButton(
                      controlKey: const Key('gameplay-history-import'),
                      onActivate: enabled ? _import : null,
                      child: Text(text('checkImport')),
                    ),
            );
      final reset = !showReset
          ? null
          : SettingsRow(
              id: 'gameplay-reset',
              title: text('reset.action'),
              hint: state.resetState != null && state.resetState != 'idle'
                  ? text('reset.${state.resetState}')
                  : null,
              hintKey: const Key('gameplay-reset-status'),
              trailing: StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: const Key('gameplay-reset-open'),
                onActivate: enabled && state.resetState != 'pending'
                    ? _reset
                    : null,
                child: Text(text('reset.action')),
              ),
            );
      final more = [explanation, ?history, ?reset];
      // Status, retry, identity and unsaved notices stay with the switch.
      final notices = <Widget>[
        if (state.busy && state.operation != 'resetConfirmation')
          _GameplayWaiting(
            key: const Key('gameplay-time-busy'),
            source:
                _source ??
                resolveStarBridgeInitialReadSource(
                  context,
                  InteractionSource.programmatic,
                ),
          ),
        if (error != null && error != 'unsupported')
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              controlKey: const Key('gameplay-time-retry'),
              onActivate: enabled
                  ? (source) {
                      _source = source;
                      controller.retry();
                    }
                  : null,
              child: Text(text('retry')),
            ),
          ),
        if (status == 'identityError' && widget.onConfirmIdentity != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              controlKey: const Key('gameplay-time-confirm-identity'),
              onActivate: (_) => unawaited(widget.onConfirmIdentity!(context)),
              child: Text(text('confirmIdentity')),
            ),
          ),
        if (state.seconds != null &&
            state.savedSeconds != null &&
            state.seconds! > state.savedSeconds! &&
            error != null)
          Text(
            text('unsaved'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: tokens.colors.warning,
            ),
          ),
      ];
      final accountShown =
          !state.scmOnly ||
          state.accountTotalState == 'available' ||
          state.accountTotalState == 'empty';
      return KeyedSubtree(
        key: const Key('gameplay-time-panel'),
        child: SettingsGroup(
          title: text('title'),
          footnote: text('description'),
          rows: [
            SettingsRow(
              id: 'gameplay-time-record-switch',
              title: text('recordSwitch'),
              hint: text(status),
              hintKey: const Key('gameplay-time-status'),
              hintColor: status == 'consentPendingIdentity'
                  ? tokens.colors.textPrimary
                  : statusColor,
              trailing: StarBridgeSwitch(
                controlKey: const Key('gameplay-time-record-switch'),
                label: text('recordSwitch'),
                value: state.consent == 'allowed',
                onChanged: enabled
                    ? (value) {
                        _source = currentStarBridgeActivationSource;
                        controller.setAllowed(value);
                      }
                    : null,
              ),
              below: notices.isEmpty
                  ? null
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: tokens.space.xs,
                      children: notices,
                    ),
            ),
            if (state.seconds != null)
              SettingsRow(
                id: 'gameplay-time-total',
                title: text('localTotal'),
                trailing: SettingsValue(
                  gameplayDuration(strings, state.seconds!),
                  textKey: const Key('gameplay-time-total'),
                ),
              ),
            if (accountShown)
              SettingsRow(
                id: 'gameplay-time-account-total',
                title: text('accountTotalLabel'),
                trailing: SettingsValue(
                  _accountTotalValue(strings, state),
                  textKey: const Key('gameplay-time-account-total'),
                ),
              )
            else
              SettingsRow(
                id: 'gameplay-time-account-total',
                title: withAccountCardTitle(
                  context,
                  gameplayAccountTotal(strings, state),
                ),
                enabled: false,
              ),
            if (records != null)
              records(switch (state.consent) {
                'allowed' => true,
                'declined' => false,
                _ => null,
              }),
            // No separate "show on my profile" switch (user 11-08): the
            // profile's own visibility and layout govern the playtime there.
            if (showRecordsEntry)
              SettingsRow(
                key: const Key('open-local-records'),
                id: 'open-local-records',
                title: strings.text('localRecords.view'),
                trailing: const SettingsChevron(),
                onActivate: (_) =>
                    openLocalRecordsDestination(context, localRecordsRoute),
              ),
            SettingsMoreRows(
              label: strings.text('settings.more'),
              countLabel: strings
                  .text('settings.moreCount')
                  .replaceAll('{count}', '${more.length}'),
              rows: more,
              // A reset in progress or an import to do should not hide.
              initiallyOpen:
                  (state.resetState != null && state.resetState != 'idle') ||
                  (state.historySupported && state.historyState != 'imported'),
            ),
          ],
        ),
      );
    },
  );

  void _showExplanation(BuildContext context, InteractionSource source) {
    final strings = AppStrings.of(context);
    String text(String key) => strings.text('gameplay.$key');
    showStarBridgeDialog<void>(
      context,
      source: source,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(text('explanationTitle')),
        content: Text(text('explanationBody')),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            controlKey: const Key('gameplay-time-explanation-close'),
            onActivate: (source) =>
                dismissStarBridgeDialog<void>(dialogContext, source: source),
            child: Text(
              MaterialLocalizations.of(dialogContext).closeButtonLabel,
            ),
          ),
        ],
      ),
    );
  }

  static String _accountTotalValue(
    AppStrings strings,
    GameplayTimeView state,
  ) => switch ((state.accountTotalState, state.accountTotalSeconds)) {
    ('available', final int seconds) =>
      strings
              .text('gameplay.hoursValue')
              .replaceAll('{hours}', '${seconds ~/ 3600}') +
          (state.accountTotalStale || state.connectionUnavailable
              ? strings.text('gameplay.updatesLater')
              : ''),
    ('empty', _) => strings.text('gameplay.accountEmptyValue'),
    _ => strings.text('gameplay.accountUnavailableValue'),
  };
}

class _HistoryScanDialog extends StatefulWidget {
  const _HistoryScanDialog({required this.controller, required this.source});
  final GameplayTimeController controller;
  final InteractionSource source;
  @override
  State<_HistoryScanDialog> createState() => _HistoryScanDialogState();
}

class _HistoryScanDialogState extends State<_HistoryScanDialog> {
  bool _closing = false;
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() {
    if (widget.controller.value.scanProgress == null && !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scan = widget.controller.value.scanProgress;
    if (scan == null) return const SizedBox.shrink();
    String text(String key) =>
        AppStrings.of(context).text('gameplay.scan.$key');
    final cancelling = scan.phase == 'cancelling';
    final known = scan.phase == 'scanning' && scan.totalBytes > 0;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape):
            widget.controller.cancelHistoryScan,
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) widget.controller.cancelHistoryScan();
          },
          child: AlertDialog(
            key: const Key('gameplay-history-scan'),
            scrollable: true,
            title: Text(text('title')),
            content: SizedBox(
              width: 440,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    text(scan.phase),
                    key: const Key('gameplay-history-scan-phase'),
                  ),
                  SizedBox(height: context.tokens.space.md),
                  _GameplayWaiting(
                    source: widget.source,
                    value: known ? scan.readBytes / scan.totalBytes : null,
                  ),
                  SizedBox(height: context.tokens.space.md),
                  Text(
                    text('files')
                        .replaceAll('{done}', '${scan.processedFiles}')
                        .replaceAll('{total}', '${scan.totalFiles}'),
                    key: const Key('gameplay-history-scan-files'),
                  ),
                  if (known)
                    Text(
                      text('bytes')
                          .replaceAll(
                            '{read}',
                            (scan.readBytes / 1048576).toStringAsFixed(1),
                          )
                          .replaceAll(
                            '{total}',
                            (scan.totalBytes / 1048576).toStringAsFixed(1),
                          ),
                    ),
                  SizedBox(height: context.tokens.space.md),
                  Text(text('notice')),
                ],
              ),
            ),
            actions: [
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: const Key('gameplay-history-scan-cancel'),
                onActivate: cancelling
                    ? null
                    : (_) => widget.controller.cancelHistoryScan(),
                child: Text(text(cancelling ? 'cancelling' : 'cancel')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryDialog extends StatefulWidget {
  const _HistoryDialog({
    required this.controller,
    required this.preview,
    required this.source,
    required this.onSourceChanged,
  });
  final GameplayTimeController controller;
  final GameplayHistoryPreview preview;
  final InteractionSource source;
  final ValueChanged<InteractionSource> onSourceChanged;
  @override
  State<_HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<_HistoryDialog> {
  bool _closing = false;
  late InteractionSource _source = widget.source;
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  void _changed() {
    if (!identical(widget.controller.value.preview, widget.preview) &&
        !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.value;
    if (!identical(state.preview, widget.preview)) {
      return const SizedBox.shrink();
    }
    final strings = AppStrings.of(context);
    String text(String key) => strings.text('gameplay.$key');
    final preview = widget.preview;
    return PopScope(
      canPop: !state.busy,
      child: AlertDialog(
        key: const Key('gameplay-history-preview'),
        scrollable: true,
        title: Text(text('previewTitle')),
        content: SizedBox(
          width: 440,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                gameplayDuration(strings, preview.seconds),
                key: const Key('gameplay-history-preview-duration'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              SizedBox(height: context.tokens.space.sm),
              Text(
                text('previewCounts')
                    .replaceAll('{sessions}', '${preview.sessions}')
                    .replaceAll('{incomplete}', '${preview.incompleteSessions}')
                    .replaceAll('{skipped}', '${preview.skippedFiles}'),
              ),
              SizedBox(height: context.tokens.space.md),
              Text(text('previewCaveat')),
              SizedBox(height: context.tokens.space.sm),
              Text(text('previewOnce')),
              if (state.historyError != null) ...[
                SizedBox(height: context.tokens.space.sm),
                Text(
                  text('history.${state.historyError}'),
                  style: TextStyle(color: context.tokens.colors.warning),
                ),
              ],
              if (state.busy) ...[
                SizedBox(height: context.tokens.space.md),
                _GameplayWaiting(source: _source),
                Text(text('confirming')),
              ],
            ],
          ),
        ),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            controlKey: const Key('gameplay-history-cancel'),
            onActivate: state.busy
                ? null
                : (source) =>
                      dismissStarBridgeDialog<void>(context, source: source),
            child: Text(text('cancel')),
          ),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.primary,
            controlKey: const Key('gameplay-history-confirm'),
            onActivate: state.busy
                ? null
                : (source) {
                    _source = source;
                    widget.onSourceChanged(source);
                    widget.controller.confirmHistory(preview);
                  },
            child: Text(
              text(state.historyError == null ? 'confirm' : 'retryConfirm'),
            ),
          ),
        ],
      ),
    );
  }
}

class _GameplayWaiting extends StatelessWidget {
  const _GameplayWaiting({required this.source, this.value, super.key});
  final InteractionSource source;
  final double? value;
  @override
  Widget build(BuildContext context) => StarBridgeInteractionRegion(
    child: Builder(
      builder: (context) {
        final data = InteractionScope.of(context);
        return InteractionScope(
          data: data.copyWith(
            reduceMotion:
                data.reduceMotion || source == InteractionSource.keyboard,
          ),
          child: SuiteProgressBar(value: value, phase: ProgressPhase.running),
        );
      },
    ),
  );
}
