import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../notifications/notification_time.dart';
import 'application_support_copy.dart';
import 'application_support_dialog.dart';
import 'application_support_models.dart';
import 'application_support_module.dart';
import 'application_support_motion.dart';
import 'application_support_page.dart';
import 'v2/settings_layout.dart';

/// The module starts in "loading" even before the first explicit check.
class DiagnosticsCheckRow extends StatefulWidget {
  const DiagnosticsCheckRow({required this.module, super.key});
  final ApplicationSupportModule module;

  @override
  State<DiagnosticsCheckRow> createState() => _DiagnosticsCheckRowState();
}

class _DiagnosticsCheckRowState extends State<DiagnosticsCheckRow> {
  bool _requested = false;
  bool _copying = false;

  Future<void> _copy(InteractionSource source) async {
    final snapshot = widget.module.projection.value.snapshot;
    if (_copying || snapshot == null) return;
    setState(() => _copying = true);
    try {
      await copyApplicationSupportSummary(context, snapshot, source);
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  void didUpdateWidget(DiagnosticsCheckRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.module != oldWidget.module) _requested = false;
  }

  @override
  Widget build(BuildContext context) => ApplicationSupportMotion(
    module: widget.module,
    builder: (context, motion) {
      final projection = widget.module.projection.value;
      final snapshot = projection.snapshot;
      final failure = projection.failure;
      final busy = _requested && projection.loading;
      final tokens = context.tokens;
      final colors = tokens.colors;
      final strings = AppStrings.of(context);
      String t(String key) => strings.text('settings.v2.diagnostics.$key');
      String copy(String key) => applicationSupportCopy(context, key);
      final (status, color) = switch (snapshot) {
        null when busy => (copy('checking'), colors.info),
        null when failure != null => (copy('error.title'), colors.warning),
        null => (t('unchecked'), colors.textSecondary),
        ApplicationSupportSnapshot(hasIssues: true) => (
          copy('summary.issues'),
          colors.warning,
        ),
        ApplicationSupportSnapshot(hasUnavailableChecks: true) => (
          copy('summary.partial'),
          colors.info,
        ),
        _ => (t('healthy'), colors.success),
      };
      final at = projection.checkedAt;
      final hint = switch (failure) {
        ApplicationSupportFailure.hostUnavailable => copy(
          'error.hostUnavailable',
        ),
        ApplicationSupportFailure.timeout => copy('error.timeout'),
        ApplicationSupportFailure.inspectionFailed => copy(
          'error.inspectionFailed',
        ),
        ApplicationSupportFailure.invalidResponse => copy(
          'error.invalidResponse',
        ),
        null when busy => copy('copy.checking'),
        null when snapshot == null => copy('copy.beforeCheck'),
        null when at != null =>
          "${t('lastCheck')} ${eventTimeText(strings.locale, at, DateTime.now())}",
        null => null,
      };
      final summary = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: const SizedBox.square(dimension: 7),
          ),
          SizedBox(width: tokens.space.xs),
          Flexible(child: SettingsValue(status, emphasis: false)),
        ],
      );
      return SettingsRow(
        id: 'diagnostics-run',
        title: t('check'),
        hint: failure == null ? hint : "$hint\n${copy('copy.unavailable')}",
        trailing: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Wrap(
            spacing: tokens.space.md,
            runSpacing: tokens.space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (snapshot != null)
                StarBridgeActionRow(
                  controlKey: const Key('application-support-ready'),
                  semanticLabel: '${t('check')} · $status',
                  onActivate: (context, _) => showApplicationSupportDialog(
                    context,
                    widget.module,
                    refreshOnOpen: false,
                  ),
                  child: summary,
                )
              else
                Semantics(
                  key: busy
                      ? const Key('application-support-loading')
                      : failure == null
                      ? null
                      : const Key('application-support-failure'),
                  liveRegion: true,
                  child: summary,
                ),
              Wrap(
                spacing: tokens.space.sm,
                runSpacing: tokens.space.xs,
                children: [
                  StarBridgeActionButton(
                    controlKey: const Key('diagnostics-copy-summary'),
                    onActivate: snapshot == null || busy || _copying
                        ? null
                        : _copy,
                    child: Text(copy('action.copy')),
                  ),
                  StarBridgeActionButton(
                    controlKey: failure != null
                        ? const Key('application-support-retry')
                        : snapshot != null
                        ? const Key('application-support-refresh')
                        : const Key('diagnostics-run'),
                    onActivate: busy
                        ? null
                        : (_) {
                            setState(() => _requested = true);
                            motion.refresh();
                          },
                    child: Text(copy('action.refresh')),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
