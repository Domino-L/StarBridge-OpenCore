import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_native_icon_action.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_art.dart';
import 'swift_leaderboard.dart';
import 'swift_leaderboard_page.dart';
import 'achievement_catalog.dart';
import 'achievement_checklist.dart';
import 'achievement_checklist_data.dart';
import 'achievement_collection_port.dart';
import 'achievement_entry.dart';
import 'achievement_presentation.dart';

class AchievementDetail extends StatelessWidget {
  const AchievementDetail({
    required this.definition,
    required this.collection,
    this.leaderboard,
    this.index = 0,
    this.total = 1,
    this.onPrevious,
    this.onNext,
    super.key,
  });
  final AchievementDefinition definition;
  final AchievementCollection collection;
  final SwiftLeaderboardController? leaderboard;
  final int index, total;
  final VoidCallback? onPrevious, onNext;

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context), tokens = context.tokens;
    final p = AchievementPresentation(definition, collection, s);
    final metric = definition.seriesId == null ? null : definition.metricKey;
    final status = [
      ?p.status,
      if (definition.source == AchievementSource.scm) 'SCM',
      if (definition.source == AchievementSource.scm &&
          definition.rarity != null)
        s.text('achievements.rarity.${definition.rarity!.name}'),
    ].join(' · ');
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status.isNotEmpty) ...[
          Text(status, style: TextStyle(color: tokens.colors.textSecondary)),
          const SizedBox(height: 6),
        ],
        Text(
          p.name,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
        ),
        if (p.note case final note?) ...[
          const SizedBox(height: 6),
          Text(
            note,
            style: TextStyle(fontSize: 12, color: tokens.colors.textSecondary),
          ),
        ],
        AchievementRarityInfo(presentation: p),
        if (definition.source == AchievementSource.bridge)
          for (final track in SwiftTrack.values)
            if (definition.id == 'contract-${track.id}')
              SwiftLeaderboardEntry(controller: leaderboard, track: track),
        const SizedBox(height: 14),
        if (p.earned && p.memory.isNotEmpty) ...[
          Text(p.memory),
          if (p.signature case final signature?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '—— $signature',
                textAlign: TextAlign.start,
                style: TextStyle(
                  fontSize: 12,
                  color: tokens.colors.textSecondary,
                ),
              ),
            ),
          if (p.showCondition) const SizedBox(height: 18),
        ],
        if (p.showCondition) ...[
          Text(
            metric == null || p.concealed
                ? s.text('achievements.condition')
                : s
                      .text('achievements.metricCondition')
                      .replaceAll('{metric}', s.text(metric)),
            style: TextStyle(fontSize: 12, color: tokens.colors.textSecondary),
          ),
          const SizedBox(height: 6),
          Text(p.condition),
          if (p.conditionNote case final note?) ...[
            const SizedBox(height: 4),
            Text(
              note,
              key: Key('achievement-condition-note-${definition.id}'),
              style: TextStyle(
                fontSize: 12,
                color: tokens.colors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 10),
        ],
        if (achievementChecklists.containsKey(definition.id) && !p.concealed)
          AchievementChecklist(
            key: ValueKey('achievement-checklist-of-${definition.id}'),
            presentation: p,
          )
        else
          AchievementProgress(presentation: p, showStations: true),
        if (definition.seriesId != null) ...[
          const SizedBox(height: 10),
          if (p.fraction case final fraction?) ...[
            Text(
              fraction >= 1
                  ? s.text('achievements.awaitingAward')
                  : s
                        .text('achievements.remaining')
                        .replaceAll(
                          '{count}',
                          achievementNumber(definition.target! - p.peak!),
                        )
                        .replaceAll('{unit}', p.unit),
              style: TextStyle(
                fontSize: 12,
                color: tokens.colors.textSecondary,
              ),
            ),
            const SizedBox(height: 10),
          ],
          _SeriesPosition(presentation: p),
        ],
        if (collection.dateFor(definition.id) case final date?) ...[
          const SizedBox(height: 14),
          Text(
            s
                .text('achievements.earnedOn')
                .replaceAll('{date}', achievementDate(context, date)),
            key: Key('achievement-date-${definition.id}'),
            style: TextStyle(fontSize: 12, color: tokens.colors.textSecondary),
          ),
        ],
      ],
    );
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowLeft): _PreviousAchievement(),
        SingleActivator(LogicalKeyboardKey.arrowRight): _NextAchievement(),
      },
      child: Actions(
        actions: {
          _PreviousAchievement: CallbackAction<_PreviousAchievement>(
            onInvoke: (_) {
              onPrevious?.call();
              return null;
            },
          ),
          _NextAchievement: CallbackAction<_NextAchievement>(
            onInvoke: (_) {
              onNext?.call();
              return null;
            },
          ),
        },
        child: Dialog(
          key: const Key('achievement-detail'),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          backgroundColor: tokens.surfaces.floating.fill,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: tokens.surfaces.floating.border),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 800,
              maxHeight: (MediaQuery.sizeOf(context).height - 48).clamp(
                80,
                double.infinity,
              ),
            ),
            child: SingleChildScrollView(
              key: ValueKey('achievement-inspector-scroll-${definition.id}'),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          StarBridgeNativeIconAction(
                            controlKey: const Key('achievement-detail-prev'),
                            label: s.text('achievements.previous'),
                            consumeHintEscape: false,
                            onActivate: onPrevious == null
                                ? null
                                : (_) => onPrevious!(),
                            icon: const StarBridgeIcon(
                              StarBridgeIconSemantic.forward,
                              size: 20,
                              textDirection: TextDirection.rtl,
                            ),
                          ),
                          // Sixty entries make a two-digit counter; let it
                          // wrap at 320 with large text instead of overflowing.
                          Flexible(
                            child: Text(
                              '${index + 1} / $total',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: tokens.colors.textSecondary,
                              ),
                            ),
                          ),
                          StarBridgeNativeIconAction(
                            controlKey: const Key('achievement-detail-next'),
                            label: s.text('achievements.next'),
                            consumeHintEscape: false,
                            onActivate: onNext == null
                                ? null
                                : (_) => onNext!(),
                            icon: const StarBridgeIcon(
                              StarBridgeIconSemantic.forward,
                              size: 20,
                              textDirection: TextDirection.ltr,
                            ),
                          ),
                        ],
                      ),
                      StarBridgeActionButton(
                        controlKey: const Key('achievement-detail-close'),
                        autofocus: true,
                        onActivate: (source) =>
                            dismissStarBridgeDialog(context, source: source),
                        child: Text(s.text('achievements.close')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final stacked =
                          MediaQuery.sizeOf(context).width < 760 ||
                          MediaQuery.textScalerOf(context).scale(1) >= 1.5 ||
                          constraints.maxWidth < 600;
                      final Widget picture = AchievementArt(
                        definition: definition,
                        earned: p.earned,
                        size: stacked
                            ? constraints.maxWidth.clamp(1, 240)
                            : 240,
                      );
                      // Our hidden pictures are dark already; the plain icon
                      // of a hidden SCM achievement is not.
                      final art =
                          p.concealed &&
                              definition.source == AchievementSource.scm
                          ? ColorFiltered(
                              key: const Key('achievement-detail-dark-icon'),
                              colorFilter: AchievementHallPalette.concealedArt,
                              child: picture,
                            )
                          : picture;
                      return stacked
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(child: art),
                                const SizedBox(height: 20),
                                text,
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                art,
                                const SizedBox(width: 24),
                                Expanded(child: text),
                              ],
                            );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PreviousAchievement extends Intent {
  const _PreviousAchievement();
}

class _NextAchievement extends Intent {
  const _NextAchievement();
}

class _SeriesPosition extends StatelessWidget {
  const _SeriesPosition({required this.presentation});
  final AchievementPresentation presentation;

  @override
  Widget build(BuildContext context) {
    final p = presentation;
    final tokens = context.tokens;
    final s = p.strings;
    final secondary = TextStyle(
      fontSize: 12,
      color: tokens.colors.textSecondary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(s.text('achievements.seriesPosition'), style: secondary),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final item in achievementCatalog)
              if (item.seriesId == p.definition.seriesId)
                Semantics(
                  label: [
                    AchievementDefinition.roman(item.level!),
                    if (p.collection.isEarned(item.id))
                      s.text('achievements.earned'),
                  ].join(' · '),
                  selected: item.id == p.definition.id,
                  excludeSemantics: true,
                  child: Container(
                    key: Key('achievement-series-position-${item.id}'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: item.id == p.definition.id
                          ? tokens.colors.accentSoft
                          : null,
                      border: Border.all(
                        color: item.id == p.definition.id
                            ? tokens.colors.accent
                            : tokens.surfaces.panel.border,
                      ),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      AchievementDefinition.roman(item.level!),
                      style: secondary.copyWith(
                        color: p.collection.isEarned(item.id)
                            ? tokens.colors.accent
                            : tokens.colors.textSecondary,
                      ),
                    ),
                  ),
                ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          p.peak == null
              ? s.text('achievements.peakPending')
              : s
                    .text('achievements.peak')
                    .replaceAll('{current}', achievementNumber(p.peak!))
                    .replaceAll('{unit}', p.unit),
          style: secondary,
        ),
        Text(s.text('achievements.peakNote'), style: secondary),
      ],
    );
  }
}
