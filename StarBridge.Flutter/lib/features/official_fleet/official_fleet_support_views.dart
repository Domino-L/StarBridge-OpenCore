import '../../shared/relay_services.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../shared/guide/guide_empty_state.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/brand/scm_brand_mark.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/social_read_activity.dart';

class OfficialFleetLoadingView extends StatelessWidget {
  const OfficialFleetLoadingView({super.key});

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Row(
        children: [
          SizedBox.square(
            dimension: tokens.icons.medium,
            child: Center(
              child: ExcludeSemantics(
                child: SocialReadActivity(
                  // The existing caller does not publish this read's source.
                  source: InteractionSource.programmatic,
                  opening: false,
                  label: AppStrings.of(context).text('officialFleet.loading'),
                  circularStandard: true,
                  circularSize: tokens.icons.medium,
                  circularStrokeWidth: 2,
                ),
              ),
            ),
          ),
          SizedBox(width: tokens.space.md),
          Text(AppStrings.of(context).text('officialFleet.loading')),
        ],
      ),
    );
  }
}

class OfficialFleetSignedOutView extends StatelessWidget {
  const OfficialFleetSignedOutView({super.key});

  @override
  Widget build(BuildContext context) =>
      guideOnlineRequired(
        context,
        AppStrings.of(context).text('navigation.officialFleet'),
      ) ??
      const OfficialFleetStatePanel(
        icon: StarBridgeIconSemantic.login,
        titleKey: 'officialFleet.signedOut.title',
        bodyKey: 'officialFleet.signedOut.body',
        showScmBrand: true,
      );
}

class OfficialFleetNotMemberView extends StatelessWidget {
  const OfficialFleetNotMemberView({required this.onRetry, super.key});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) =>
      !RelayService.officialFleet.blocked && GuideEmptyState.active(context)
      ? KeyedSubtree(
          key: const Key('official-fleet-not-member'),
          child: GuideEmptyState('fleet', onPrimary: onRetry),
        )
      : OfficialFleetStatePanel(
          key: const Key('official-fleet-not-member'),
          icon: StarBridgeIconSemantic.officialFleet,
          titleKey: 'officialFleet.notMember.title',
          bodyKey: 'officialFleet.notMember.body',
          actionKey: 'officialFleet.action.retry',
          onAction: onRetry,
        );
}

class OfficialFleetUnavailableView extends StatelessWidget {
  const OfficialFleetUnavailableView({
    required this.failureKey,
    required this.onRetry,
    super.key,
  });

  final String failureKey;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => OfficialFleetStatePanel(
    key: const Key('official-fleet-unavailable'),
    icon: StarBridgeIconSemantic.warning,
    color: context.tokens.colors.warning,
    titleKey: 'officialFleet.unavailable.title',
    bodyKey: failureKey,
    actionKey: 'officialFleet.action.retry',
    onAction: onRetry,
  );
}

class OfficialFleetStatePanel extends StatelessWidget {
  const OfficialFleetStatePanel({
    required this.icon,
    required this.titleKey,
    required this.bodyKey,
    this.color,
    this.actionKey,
    this.onAction,
    this.showScmBrand = false,
    super.key,
  });

  final StarBridgeIconSemantic icon;
  final String titleKey;
  final String bodyKey;
  final Color? color;
  final String? actionKey;
  final Future<void> Function()? onAction;
  final bool showScmBrand;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final resolvedColor = color ?? tokens.colors.accent;
    return StarBridgeSurface(
      role: SurfaceRole.raised,
      padding: EdgeInsets.all(tokens.space.xl),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showScmBrand)
              const ScmBrandMark(key: Key('official-fleet-scm-brand'))
            else
              StarBridgeIcon(
                icon,
                size: tokens.icons.large,
                color: resolvedColor,
              ),
            SizedBox(height: tokens.space.md),
            Text(
              strings.text(titleKey),
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            SizedBox(height: tokens.space.xs),
            Text(
              strings.text(bodyKey),
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: tokens.colors.textSecondary),
            ),
            if (actionKey != null && onAction != null) ...[
              SizedBox(height: tokens.space.lg),
              _OfficialFleetRetryMotion(
                label: strings.text(actionKey!),
                onAction: onAction!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Labelled retry on the shared action button (suite motion comes with it);
/// the caller retains the read and its state. A full-page failure keeps the
/// text, like the page states; the icon-only refresh is for toolbars.
class _OfficialFleetRetryMotion extends StatelessWidget {
  const _OfficialFleetRetryMotion({
    required this.label,
    required this.onAction,
  });
  final String label;
  final Future<void> Function() onAction;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: relayServices,
    builder: (context, _) {
      final tokens = context.tokens;
      return MergeSemantics(
        key: const Key('official-fleet-retry-target'),
        child: StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          controlKey: const Key('official-fleet-retry-native'),
          onActivate: RelayService.officialFleet.blocked
              ? null
              : (source) =>
                    unawaited(runStarBridgeActivation<void>(source, onAction)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              StarBridgeIcon(
                StarBridgeIconSemantic.refresh,
                size: tokens.icons.small,
              ),
              SizedBox(width: tokens.space.xs),
              Text(label),
            ],
          ),
        ),
      );
    },
  );
}
