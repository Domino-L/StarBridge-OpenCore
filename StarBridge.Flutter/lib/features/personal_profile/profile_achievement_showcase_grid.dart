import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../achievements/achievement_art.dart';
import '../achievements/achievement_points.dart';
import 'personal_profile_achievement_showcase.dart';
import 'personal_profile_public_facts.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_showcases.dart';

class ProfileAchievementGrid extends StatelessWidget {
  const ProfileAchievementGrid({
    required this.items,
    required this.isSelf,
    this.onEmpty,
    super.key,
  });
  final List<ProfileShownAchievement> items;
  final bool isSelf;
  final ValueChanged<int>? onEmpty;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && !isSelf) return const SizedBox.shrink();
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall!;
    final title = text.titleMedium!;
    final scaler = MediaQuery.textScalerOf(context);
    double line(TextStyle style) =>
        (scaler.scale(style.fontSize!) * (style.height ?? 1)).ceilToDouble();
    final caption = line(small) + tokens.space.xs;
    final gap = tokens.space.sm;
    final heroCaption = line(title) + caption + tokens.space.sm;
    final count = isSelf
        ? PersonalProfileShowcases.maximumAchievements
        : items.length;

    Widget tile(int index, double size) {
      final hero = index == 0;
      final item = items.elementAtOrNull(index);
      final date = item?.earnedAt?.toLocal();
      final label = item == null
          ? profileShowcaseCopy(context, hero ? 'heroEmpty' : 'empty')
          : profileAchievementName(context, item.definition);
      final cell = SizedBox(
        width: size,
        child: Column(
          key: item == null
              ? null
              : hero
              ? const Key('profile-achievement-hero')
              : Key('profile-achievement-${item.definition.id}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item != null)
              AchievementArt(
                definition: item.definition,
                earned: true,
                size: size,
              )
            else
              Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: tokens.shape.small,
                  color: tokens.surfaces.raised.fill,
                  border: Border.all(
                    color: tokens.surfaces.raised.border,
                    width: tokens.stroke.hairline,
                  ),
                ),
                child: StarBridgeIcon(
                  StarBridgeIconSemantic.add,
                  size: hero ? tokens.icons.large : tokens.icons.medium,
                  color: tokens.colors.textSecondary,
                ),
              ),
            SizedBox(height: hero ? tokens.space.sm : tokens.space.xs),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: hero
                  ? title.copyWith(fontWeight: FontWeight.w700)
                  : small.copyWith(color: tokens.colors.textSecondary),
            ),
            if (hero && item != null) ...[
              SizedBox(height: tokens.space.xs),
              Text(
                [
                  achievementQualityLabel(
                    AppStrings.of(context),
                    achievementQuality(item.definition),
                  ),
                  if (date != null)
                    personalProfileFactDate(
                      context,
                      date.toIso8601String().split('T').first,
                    ),
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: small.copyWith(color: tokens.colors.textSecondary),
              ),
            ],
          ],
        ),
      );
      if (item != null) return cell;
      final key = ValueKey(('achievement-empty', index));
      if (!isSelf || onEmpty == null) {
        return KeyedSubtree(key: key, child: cell);
      }
      final hint = AppStrings.of(context).text('profile.picker.pick');
      return Semantics(
        key: key,
        button: true,
        label: '$hint ${index + 1}',
        child: StarBridgeTooltip(
          message: hint,
          excludeFromSemantics: true,
          child: Stack(
            children: [
              cell,
              Positioned.fill(
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    mouseCursor: SystemMouseCursors.click,
                    borderRadius: tokens.shape.small,
                    hoverColor: tokens.colors.accent.withValues(alpha: .12),
                    focusColor: tokens.colors.accent.withValues(alpha: .18),
                    onTap: () => onEmpty!(index),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final delta = caption * 2 + gap - heroCaption;
        final size = (width - tokens.space.lg - gap * 3 - delta) / 6;
        final stacked = size < tokens.density.controlHeight;
        final heroSize = stacked ? width / 2 : size * 2 + delta;
        final columns = stacked && width < tokens.density.controlHeight * 5
            ? 2
            : 4;
        final unit = stacked ? (width - gap * (columns - 1)) / columns : size;
        final grid = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: gap,
          children: [
            for (var start = 1; start < count; start += columns)
              Row(
                spacing: gap,
                children: [
                  for (var i = start; i < start + columns && i < count; i++)
                    tile(i, unit),
                ],
              ),
          ],
        );
        return Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: tokens.space.lg,
          children: [tile(0, heroSize), if (count > 1) grid],
        );
      },
    );
  }
}
