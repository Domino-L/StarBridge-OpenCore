import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_switch.dart';
import '../settings/v2/settings_layout.dart';
import 'game_telemetry_copy.dart';
import 'game_telemetry_status.dart';

/// The game telemetry page: what turning it on gives, the current status, how
/// to turn it on in the game, how
/// the data is used, and the independence note. The game owns the switch;
/// StarBridge never edits game files or sends anything to the game.
class GameTelemetryPanel extends StatelessWidget {
  const GameTelemetryPanel({
    required this.status,
    this.achievements = true,
    this.onAchievementsChanged,
    this.inGameHint = true,
    this.onInGameHintChanged,
    this.onOpenPanel,
    super.key,
  });

  /// D1666: opens the live telemetry panel; the button sits in the status row.
  final VoidCallback? onOpenPanel;

  final GameTelemetryStatus status;

  /// D1477: judge achievements with telemetry; on by default, can be turned off.
  final bool achievements;
  final ValueChanged<bool>? onAchievementsChanged;

  /// D1479: the one-time visor hint while telemetry is off; turning it off hides it for good.
  final bool inGameHint;
  final ValueChanged<bool>? onInGameHintChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = GameTelemetryCopy.of(Localizations.localeOf(context));
    final theme = Theme.of(context).textTheme;
    final on = status == GameTelemetryStatus.connected;
    // D1488: the same centred column, width and insets as the other settings pages.
    return SettingsPageLayout(
      title: s.title,
      description: s.lead,
      status: Padding(
        padding: EdgeInsets.only(top: t.space.sm),
        child: Row(
          children: [
            GameTelemetryRecommendedTag(text: s.recommended),
            SizedBox(width: t.space.md),
            Flexible(child: GameTelemetryStatusLine(status: status)),
            if (onOpenPanel case final open?) ...[
              SizedBox(width: t.space.md),
              StarBridgeActionButton(
                kind: StarBridgeActionKind.primary,
                onActivate: (_) => open(),
                child: Text(s.openPanel),
              ),
            ],
          ],
        ),
      ),
      children: [
        SettingsGroupCard(
          title: s.benefitsTitle,
          footnote: s.worksWithout,
          child: GameTelemetryBenefits(lines: s.benefits),
        ),
        if (!on)
          SettingsGroupCard(
            title: s.howTitle,
            footnote: s.keepOff,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, step) in s.steps.indexed) ...[
                  GameTelemetryStep(number: index + 1, text: step),
                  SizedBox(height: t.space.xs),
                ],
                SizedBox(height: t.space.xs),
                _MenuPath(parts: s.menuPath),
              ],
            ),
          ),
        SettingsGroup(
          title: s.optionsTitle,
          rows: [
            SettingsRow(
              id: 'game-telemetry-achievements',
              title: s.achievementsSwitch,
              hint: s.achievementsHint,
              trailing: StarBridgeSwitch(
                value: achievements,
                label: s.achievementsSwitch,
                onChanged: onAchievementsChanged ?? (_) {},
              ),
            ),
            if (!on)
              SettingsRow(
                id: 'game-telemetry-in-game-hint',
                title: s.hintSwitch,
                hint: s.hintSwitchHint,
                trailing: StarBridgeSwitch(
                  value: inGameHint,
                  label: s.hintSwitch,
                  onChanged: onInGameHintChanged ?? (_) {},
                ),
              ),
          ],
        ),
        SettingsGroupCard(
          title: s.readsTitle,
          footnote: s.independence,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in s.reads)
                Padding(
                  padding: EdgeInsets.only(bottom: t.space.xxs),
                  child: Text('· $line', style: theme.bodyMedium),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class GameTelemetryRecommendedTag extends StatelessWidget {
  const GameTelemetryRecommendedTag({required this.text, super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: t.space.sm, vertical: 2),
      decoration: BoxDecoration(
        color: t.colors.accentSoft,
        border: Border.all(color: t.colors.accent),
        borderRadius: BorderRadius.circular(t.shape.radiusSmall),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: t.colors.accent),
      ),
    );
  }
}

class GameTelemetryStatusLine extends StatelessWidget {
  const GameTelemetryStatusLine({required this.status, super.key});
  final GameTelemetryStatus status;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = GameTelemetryCopy.of(Localizations.localeOf(context));
    final (dot, line) = switch (status) {
      GameTelemetryStatus.connected => (t.colors.success, s.connected),
      GameTelemetryStatus.connecting => (t.colors.info, s.connecting),
      GameTelemetryStatus.stale => (t.colors.warning, s.stale),
      GameTelemetryStatus.passphraseChanged => (
        t.colors.warning,
        s.passphraseChanged,
      ),
      GameTelemetryStatus.serviceOff => (t.colors.offline, s.serviceOff),
      GameTelemetryStatus.gameNotRunning => (
        t.colors.offline,
        s.gameNotRunning,
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        SizedBox(width: t.space.xs),
        Flexible(
          child: Text(line, style: Theme.of(context).textTheme.bodySmall),
        ),
      ],
    );
  }
}

class GameTelemetryBenefits extends StatelessWidget {
  const GameTelemetryBenefits({required this.lines, super.key});
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: EdgeInsets.only(bottom: t.space.xxs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: StarBridgeIcon(
                    StarBridgeIconSemantic.check,
                    size: 14,
                    color: t.colors.accent,
                  ),
                ),
                SizedBox(width: t.space.xs),
                Expanded(
                  child: Text(
                    line,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      padding: EdgeInsets.all(t.space.md),
      decoration: BoxDecoration(
        color: t.surfaces.panel.fill,
        border: Border.all(color: t.surfaces.panel.border),
        borderRadius: BorderRadius.circular(t.shape.radiusMedium),
      ),
      child: child,
    );
  }
}

class GameTelemetryStep extends StatelessWidget {
  const GameTelemetryStep({
    required this.number,
    required this.text,
    super.key,
  });
  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: t.colors.accent),
            borderRadius: BorderRadius.circular(t.shape.radiusSmall),
          ),
          child: Text(
            '$number',
            style: TextStyle(color: t.colors.accent, fontSize: 12, height: 1),
          ),
        ),
        SizedBox(width: t.space.sm),
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// The game's own menu path, drawn like the game's tab row so it can be found on screen.
class _MenuPath extends StatelessWidget {
  const _MenuPath({required this.parts});
  final List<String> parts;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final style = Theme.of(context).textTheme.bodySmall;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: t.space.xs,
      runSpacing: t.space.xs,
      children: [
        for (final (index, part) in parts.indexed) ...[
          if (index > 0)
            Text('›', style: style?.copyWith(color: t.colors.textSecondary)),
          Container(
            padding: EdgeInsets.symmetric(
              horizontal: t.space.sm,
              vertical: t.space.xxs,
            ),
            decoration: BoxDecoration(
              color: index == parts.length - 1 ? t.colors.accentSoft : null,
              border: Border.all(
                color: index == parts.length - 1
                    ? t.colors.accent
                    : t.surfaces.panel.border,
              ),
              borderRadius: BorderRadius.circular(t.shape.radiusSmall),
            ),
            child: Text(part, style: style),
          ),
        ],
      ],
    );
  }
}

/// The onboarding block: what it gives, status, and the way to the full how-to.
class GameTelemetryOnboardingPanel extends StatelessWidget {
  const GameTelemetryOnboardingPanel({
    required this.status,
    this.onShowHow,
    super.key,
  });
  final GameTelemetryStatus status;
  final VoidCallback? onShowHow;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final s = GameTelemetryCopy.of(Localizations.localeOf(context));
    final theme = Theme.of(context).textTheme;
    return _Box(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: t.space.sm,
              runSpacing: t.space.sm,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: t.space.sm,
                  children: [
                    Text(s.onboardingTitle, style: theme.titleMedium),
                    GameTelemetryRecommendedTag(text: s.recommended),
                  ],
                ),
                GameTelemetryStatusLine(status: status),
              ],
            ),
          ),
          SizedBox(height: t.space.sm),
          GameTelemetryBenefits(lines: s.onboardingBenefits),
          SizedBox(height: t.space.xs),
          _MenuPath(parts: s.menuPath),
          SizedBox(height: t.space.sm),
          Text(
            s.worksWithout,
            style: theme.bodySmall?.copyWith(color: t.colors.textSecondary),
          ),
          SizedBox(height: t.space.sm),
          StarBridgeActionButton(
            onActivate: (_) => onShowHow?.call(),
            child: Text(s.showHow),
          ),
        ],
      ),
    );
  }
}
