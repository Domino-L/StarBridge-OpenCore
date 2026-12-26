import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../achievements/achievement_catalog.dart';
import '../achievements/achievement_collection_port.dart';
import '../common/user_interaction.dart';
import '../common/user_profile_page.dart';
import '../points_shop/points_shop_presentation.dart' show formatPoints;
import 'personal_profile_achievement_showcase.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_showcase_frame.dart';
import 'personal_profile_showcases.dart';
import 'profile_showcase_extensions.dart';

class ProfileSaluteBand extends StatefulWidget {
  const ProfileSaluteBand({
    required this.summary,
    required this.isSelf,
    this.businessSubjectId,
    this.preview = false,
    super.key,
  });
  final ProfileSalute summary;
  final bool isSelf, preview;
  final String? businessSubjectId;

  @override
  State<ProfileSaluteBand> createState() => _ProfileSaluteBandState();
}

class _ProfileSaluteBandState extends State<ProfileSaluteBand> {
  ProfileSaluteResult? result;
  bool busy = false;
  int revision = 0;

  @override
  void didUpdateWidget(ProfileSaluteBand oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.businessSubjectId != widget.businessSubjectId ||
        oldWidget.summary != widget.summary ||
        oldWidget.isSelf != widget.isSelf ||
        oldWidget.preview != widget.preview) {
      revision++;
      busy = false;
      result = null;
    }
  }

  Future<void> _send(ProfileSalutePort port, String id) async {
    if (busy) return;
    final stamp = ++revision;
    setState(() => busy = true);
    ProfileSaluteResult next;
    try {
      next = await port.salute(id);
    } on Object {
      next = ProfileSaluteResult.unavailable;
    }
    if (!mounted || stamp != revision) return;
    setState(() {
      busy = false;
      result = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    String copy(String key) => profileShowcaseCopy(context, key);
    final scope = context
        .dependOnInheritedWidgetOfExactType<UserProfileTargetScope>();
    final port = scope?.salutePort;
    // A source reference, display name or public page id is never a subject id.
    final id = widget.businessSubjectId;
    final delta = result == ProfileSaluteResult.created ? 1 : 0;
    final done =
        widget.summary.salutedToday ||
        delta == 1 ||
        result == ProfileSaluteResult.alreadyToday;
    final reason = switch (result) {
      ProfileSaluteResult.login => 'login',
      _ when done => 'today',
      _ when busy => 'sending',
      ProfileSaluteResult.denied => 'denied',
      ProfileSaluteResult.self => 'self',
      _ when port == null || id == null || id.trim().isEmpty => 'unavailable',
      _ => null,
    };
    return ProfileShowcaseBand(
      key: const Key('profile-rail-salute'),
      title: copy('salute'),
      trailing: Text(
        "${copy('week')} +${formatPoints(widget.summary.thisWeek + delta)}",
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: tokens.space.sm,
        children: [
          Row(
            children: [
              Expanded(
                child: ProfileBigNumber(
                  value: formatPoints(widget.summary.count + delta),
                  label: copy('received'),
                  shrinkToFit: true,
                ),
              ),
              Text(
                'o7',
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: tokens.colors.accent,
                ),
              ),
            ],
          ),
          if (widget.isSelf)
            ProfileCaption(copy('saluteOwner'))
          else if (!widget.preview) ...[
            StarBridgeActionButton(
              controlKey: const Key('profile-send-salute'),
              kind: StarBridgeActionKind.primary,
              onActivate: reason == null ? (_) => _send(port!, id!) : null,
              child: Text(copy(done ? 'sent' : 'send')),
            ),
            if (reason != null)
              ProfileCaption(copy(reason))
            else if (result == ProfileSaluteResult.unavailable)
              ProfileCaption(copy('unavailable')),
          ],
        ],
      ),
    );
  }
}

String profileProgressTotal(List<ProfileGroupProgress> groups) {
  final earned = groups.fold(0, (n, g) => n + g.earned);
  final total = groups.fold(0, (n, g) => n + g.total);
  return '$earned / $total · ${total == 0 ? 0 : earned * 100 ~/ total}%';
}

class ProfileProgressSection extends StatelessWidget {
  const ProfileProgressSection({
    required this.data,
    required this.owner,
    super.key,
  });
  final PersonalProfileShowcaseData data;
  final bool owner;
  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    if (!owner) {
      final names = {
        for (final d in achievementCatalog)
          d.groupId: strings.text(d.groupNameKey),
      };
      return ProfileAchievementProgressBand(
        groups: data.achievementProgress,
        names: names,
      );
    }
    final source = ProfileAchievementsScope.of(context)?.countedOrCollection;
    if (source == null || data.salute == null) return const SizedBox.shrink();
    return ValueListenableBuilder<AchievementCollection>(
      valueListenable: source,
      builder: (context, collection, _) {
        if (!collection.isReady) return const SizedBox.shrink();
        final grouped = <String, List<AchievementDefinition>>{};
        for (final d in collection.catalog) {
          (grouped['${d.source.name}:${d.groupId}'] ??= []).add(d);
        }
        return ProfileAchievementProgressBand(
          groups: [
            for (final entry in grouped.entries)
              if (entry.value.every((d) => collection.isConfirmed(d.id)))
                (
                  groupId: entry.key,
                  earned: entry.value
                      .where((d) => collection.isEarned(d.id))
                      .length,
                  total: entry.value.length,
                ),
          ],
          names: {
            for (final entry in grouped.entries)
              entry.key: strings.text(entry.value.first.groupNameKey),
          },
        );
      },
    );
  }
}

class ProfileAchievementProgressBand extends StatelessWidget {
  const ProfileAchievementProgressBand({
    required this.groups,
    required this.names,
    super.key,
  });
  final List<ProfileGroupProgress> groups;
  final Map<String, String> names;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();
    final t = context.tokens;
    return ProfileShowcaseBand(
      key: const Key('profile-rail-achievement-progress'),
      title: profileShowcaseCopy(context, 'progress'),
      trailing: Text(profileProgressTotal(groups)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.md,
        children: [for (final group in groups) _row(context, group)],
      ),
    );
  }

  Widget _row(BuildContext context, ProfileGroupProgress group) {
    final t = context.tokens;
    final done = group.total == group.earned;
    final accent = done
        ? AchievementHallPalette.gold.frame
        : t.colors.stateAccent;
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.xs,
      children: [
        Wrap(
          spacing: t.space.sm,
          runSpacing: t.space.xxs,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              names[group.groupId] ?? profileShowcaseCopy(context, 'other'),
              style: text.titleSmall,
            ),
            if (done)
              Text(
                profileShowcaseCopy(context, 'complete'),
                style: text.labelSmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w700,
                ),
              ),
            Text(
              profileProgressTotal([group]),
              style: text.bodySmall?.copyWith(
                color: done ? accent : t.colors.textSecondary,
              ),
            ),
          ],
        ),
        SizedBox(
          height: t.space.xs,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: profileHairline(context)),
              FractionallySizedBox(
                alignment: AlignmentDirectional.centerStart,
                widthFactor: group.earned / group.total,
                child: ColoredBox(color: accent),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
