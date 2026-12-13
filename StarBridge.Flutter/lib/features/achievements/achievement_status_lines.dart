import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/account_models.dart';
import '../common/social_read_activity.dart';
import '../onboarding/connection_mode_port.dart';
import 'achievement_collection_controller.dart';
import 'achievement_collection_port.dart';

// Refresh, offline and source notices; shown under the list header and,
// while the hall is open, under the tabs (the hall opens first, D449).
List<Widget> buildAchievementStatusLines(
  BuildContext context,
  AchievementCollection state, {
  required ValueListenable<AccountProjection> account,
  required ConnectionModeControl? mode,
  required VoidCallback? onSignIn,
  required AchievementCollectionController collection,
  required AchievementCollectionController? scm,
  required int refreshPhase,
  required InteractionSource refreshSource,
  required ValueChanged<InteractionSource> onRefresh,
}) {
  final strings = AppStrings.of(context), tokens = context.tokens;
  return [
    if (state.isRefreshing) ...[
      const SizedBox(height: 12),
      if (resolveStarBridgeInteraction(context).reduceMotion)
        Semantics(
          liveRegion: true,
          child: Text(
            strings.text('achievements.syncing'),
            key: const Key('achievement-refresh-static'),
          ),
        )
      else
        SocialReadActivity(
          key: ValueKey(('achievement-refresh-wait', refreshPhase)),
          source: refreshSource,
          opening: false,
          label: strings.text('achievements.syncing'),
          height: 2,
        ),
    ],
    if (state.refreshFailed &&
        (collection.handoffTimedOut || scm?.handoffTimedOut == true)) ...[
      const SizedBox(height: 12),
      Wrap(
        key: const Key('achievement-handoff-timeout'),
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 6,
        children: [
          Text(
            strings.text('achievements.accountRestoring'),
            style: TextStyle(color: tokens.colors.warning),
          ),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.quiet,
            controlKey: const Key('achievement-handoff-retry'),
            onActivate: onRefresh,
            child: Text(strings.text('achievements.retrySync')),
          ),
        ],
      ),
    ] else if (state.refreshFailed && state.synchronizedAtUtc != null) ...[
      const SizedBox(height: 12),
      Text(
        strings
            .text('achievements.syncFailedAt')
            .replaceAll('{time}', _syncTime(context, state.synchronizedAtUtc!)),
        key: const Key('achievement-sync-failed'),
        style: TextStyle(color: tokens.colors.warning),
      ),
    ],
    // A collection kept from the last sync while the cloud cannot be read (D536: no manual offline state).
    if (state.cachedAtUtc case final at?) ...[
      const SizedBox(height: 16),
      Text(
        strings
            .text('achievements.cachedSnapshot')
            .replaceAll('{time}', _syncTime(context, at)),
        key: const Key('achievement-cached-notice'),
      ),
    ],
    if (!state.isReady) ...[
      const SizedBox(height: 16),
      _RecordNotice(
        status: state.status,
        onSignIn:
            account.value.canLogin && (mode == null || mode.allowsOnlineTraffic)
            ? onSignIn
            : null,
      ),
    ],
    if (scm != null && account.value.isSignedIn) ...[
      if (!scm.value.isReady || scm.value.refreshFailed) ...[
        const SizedBox(height: 12),
        Text(
          'SCM · ${strings.text(scm.value.status == AchievementCollectionStatus.loading
              ? 'achievements.loading'
              : scm.value.isReady
              ? 'achievements.sourceSyncFailed'
              : 'achievements.unavailable')}',
          key: const Key('achievement-scm-notice'),
          style: TextStyle(color: tokens.colors.textSecondary),
        ),
      ],
      if (state.isReady && !collection.value.isReady) ...[
        const SizedBox(height: 12),
        Text(
          '${strings.text('achievements.sourceBridge')} · ${strings.text(collection.value.status == AchievementCollectionStatus.loading ? 'achievements.loading' : 'achievements.unavailable')}',
          key: const Key('achievement-bridge-notice'),
        ),
      ],
    ],
  ];
}

String _syncTime(BuildContext context, DateTime at) {
  final local = at.toLocal();
  final labels = MaterialLocalizations.of(context);
  return '${labels.formatShortDate(local)} ${labels.formatTimeOfDay(TimeOfDay.fromDateTime(local))}';
}

class _RecordNotice extends StatelessWidget {
  const _RecordNotice({required this.status, this.onSignIn});
  final AchievementCollectionStatus status;
  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Text(
          strings.text(switch (status) {
            AchievementCollectionStatus.signedOut => 'achievements.signedOut',
            AchievementCollectionStatus.loading => 'achievements.loading',
            _ => 'achievements.unavailable',
          }),
          style: TextStyle(color: context.tokens.colors.textSecondary),
        ),
        if (status == AchievementCollectionStatus.signedOut && onSignIn != null)
          StarBridgeActionButton(
            kind: StarBridgeActionKind.quiet,
            controlKey: const Key('achievement-sign-in'),
            onActivate: onSignIn == null ? null : (_) => onSignIn!(),
            child: Text(strings.text('achievements.signIn')),
          ),
      ],
    );
  }
}
