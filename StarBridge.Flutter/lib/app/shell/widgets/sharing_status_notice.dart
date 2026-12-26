import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';

import '../../../design_system/icons/icon_semantic.dart';
import '../../../design_system/icons/starbridge_icon.dart';
import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../localization/app_strings.dart';

/// Repeated status reads update one persistent strip, never a toast queue.
class SharingStatusNotice extends StatelessWidget {
  static const _recoveringIssues = {
    'reconnecting',
    'network',
    'timeout',
    'server',
    'rateLimited',
  };
  const SharingStatusNotice({
    required this.status,
    required this.onOpenSettings,
    this.onRetry,
    this.unconfirmedNames,
    this.onReviewOrganizations,
    super.key,
  });
  final ValueListenable<String?> status;
  final VoidCallback onOpenSettings;
  final VoidCallback? Function()? onRetry;
  final List<String> Function()? unconfirmedNames;
  final VoidCallback? onReviewOrganizations;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: status,
    builder: (context, issue, _) =>
        issue == null ? const SizedBox.shrink() : _buildNotice(context, issue),
  );

  Widget _buildNotice(BuildContext context, String issue) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final messageIssue = _recoveringIssues.contains(issue) ? 'network' : issue;
    final informational =
        issue == 'identity' ||
        issue == 'paused' ||
        issue == 'identityPending' ||
        _recoveringIssues.contains(issue);
    final foreground = informational
        ? tokens.colors.info
        : tokens.colors.warning;
    final needsConfirmation = issue == 'organizationPending';
    final named =
        needsConfirmation || issue == 'notStopped' || issue == 'maybeShared';
    final settingsAction = StarBridgeActionButton(
      controlKey: const Key('sharing-status-settings'),
      kind: StarBridgeActionKind.quiet,
      onActivate: (_) => (needsConfirmation
          ? onReviewOrganizations ?? onOpenSettings
          : onOpenSettings)(),
      child: Text(
        strings.text(
          needsConfirmation
              ? 'privacy.community.review'
              : 'privacy.notice.settings',
        ),
      ),
    );
    final showRetry =
        onRetry != null &&
        (_recoveringIssues.contains(issue) ||
            const {
              'waiting',
              'failed',
              'statusRead',
              'permission',
              'contract',
              'rejected',
              'service',
            }.contains(issue));
    // The provider owns admission. Evaluate it once under the original issue
    // gate; a null result must remain a visible but disabled action.
    final retry = showRetry ? onRetry!() : null;
    final action = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (showRetry)
          StarBridgeActionButton(
            controlKey: const Key('sharing-status-retry'),
            kind: StarBridgeActionKind.quiet,
            onActivate: retry == null ? null : (_) => retry(),
            child: Text(strings.text('privacy.notice.retry')),
          ),
        settingsAction,
      ],
    );
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        key: const Key('sharing-status-notice'),
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.lg,
          vertical: tokens.space.xs,
        ),
        decoration: BoxDecoration(
          color: informational
              ? tokens.colors.infoSoft
              : tokens.colors.warningSoft,
          border: Border(
            bottom: BorderSide(color: foreground.withValues(alpha: .6)),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 650 ||
                MediaQuery.textScalerOf(context).scale(14) > 20;
            final content = Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: tokens.space.xs),
                  child: StarBridgeIcon(
                    informational
                        ? StarBridgeIconSemantic.privacy
                        : StarBridgeIconSemantic.warning,
                    size: tokens.icons.small,
                    color: foreground,
                  ),
                ),
                SizedBox(width: tokens.space.sm),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.text(
                          needsConfirmation
                              ? 'privacy.community.unconfirmed'
                              : 'privacy.notice.$messageIssue.title',
                        ),
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: foreground,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      Text(
                        named
                            ? (unconfirmedNames?.call() ?? const <String>[])
                                  .join(' · ')
                            : strings.text('privacy.notice.$messageIssue.body'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (!compact) action,
              ],
            );
            return compact
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [content, action],
                  )
                : content;
          },
        ),
      ),
    );
  }
}
