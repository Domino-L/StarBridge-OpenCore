import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../achievements/achievement_art.dart';
import '../achievements/achievement_catalog.dart';
import '../achievements/achievement_collection_port.dart';
import '../achievements/achievement_hall_object.dart';
import '../achievements/achievement_points.dart';
import 'personal_profile_achievement_showcase.dart';
import 'personal_profile_showcases.dart';

import 'profile_picker_widgets.dart';
import 'profile_slot_picker_drag.dart';

const _limit = PersonalProfileShowcases.maximumAchievements;

Future<List<String>?> showProfileAchievementPicker(
  BuildContext context, {
  required AchievementCollection collection,
  required List<String> selected,
  Map<String, int> usedElsewhere = const {},
  int? initialSlot,
}) {
  // The profile's shell actions may be outside the dialog route.
  const intent = OpenDestinationIntent('/achievements');
  final action = Actions.maybeFind<OpenDestinationIntent>(
    context,
    intent: intent,
  );
  return showStarBridgeDialog<List<String>>(
    context,
    builder: (_) => _ProfileAchievementPicker(
      collection: collection,
      initial: selected,
      usedElsewhere: usedElsewhere,
      initialSlot: initialSlot,
      openAchievements: action?.isEnabled(intent) == true
          ? () {
              if (context.mounted) Actions.maybeInvoke(context, intent);
            }
          : null,
    ),
  );
}

class _ProfileAchievementPicker extends StatefulWidget {
  const _ProfileAchievementPicker({
    required this.collection,
    required this.initial,
    required this.usedElsewhere,
    required this.initialSlot,
    required this.openAchievements,
  });

  final AchievementCollection collection;
  final List<String> initial;
  final Map<String, int> usedElsewhere;
  final int? initialSlot;
  final VoidCallback? openAchievements;

  @override
  State<_ProfileAchievementPicker> createState() =>
      _ProfileAchievementPickerState();
}

class _ProfileAchievementPickerState extends State<_ProfileAchievementPicker> {
  late final _earned = profileEarnedAchievements(widget.collection);
  // Empty keeps the showcase in automatic recents mode.
  late final _slots = ProfilePickerSlots(
    prefix: 'profile-achievement-picker',
    capacity: _limit,
    initialSlot: widget.initialSlot,
    initial: [
      if (widget.initial.isNotEmpty)
        for (final item in profileOwnerAchievements(
          widget.collection,
          widget.initial,
        ))
          item.definition.id,
    ],
  );
  final _search = TextEditingController();
  String? _group;
  String? _reason;
  void _filter(String? group) => setState(() {
    _group = group;
    _reason = null;
  });

  @override
  void dispose() {
    _slots.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final byId = {
      for (final item in _earned) item.definition.id: item.definition,
    };
    return ListenableBuilder(
      listenable: _slots,
      builder: (_, _) => ProfilePickerFrame(
        slots: _slots,
        actionsPrefix: _slots.prefix,
        title: strings.text('profile.achievements.pickerTitle'),
        hint: strings.text('profile.achievements.pickHint'),
        submit: strings.text('profile.achievements.save'),
        footer:
            _reason ??
            (_slots.full ? strings.text('profile.achievements.full') : ''),
        child: LayoutBuilder(
          builder: (context, bounds) => Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _browser(context)),
              SizedBox(width: tokens.space.lg),
              SizedBox(
                width: (bounds.maxWidth * .30).clamp(0.0, 268.0),
                child: _OrderPanel(slots: _slots, byId: byId),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _browser(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    if (_earned.isEmpty) {
      return ProfilePickerEmpty(
        title: strings.text('profile.achievements.none'),
        body: strings.text('profile.achievements.noneHint'),
        openAchievements: widget.openAchievements,
      );
    }

    final groups = <String, List<ProfileShownAchievement>>{};
    for (final item in _earned) {
      (groups[item.definition.groupId] ??= []).add(item);
    }
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final item in groups[_group] ?? _earned)
        if (query.isEmpty ||
            profileAchievementName(
              context,
              item.definition,
            ).toLowerCase().contains(query))
          item,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProfilePickerSearch(
          fieldKey: const Key('profile-achievement-picker-search'),
          controller: _search,
          label: strings.text('profile.achievements.search'),
          onChanged: () => _filter(_group),
        ),
        SizedBox(height: tokens.space.sm),
        Wrap(
          spacing: tokens.space.sm,
          runSpacing: tokens.space.sm,
          children: [
            StarBridgeChoiceChip(
              controlKey: const Key('profile-achievement-picker-group-all'),
              label: strings
                  .text('profile.achievements.all')
                  .replaceAll('{count}', '${_earned.length}'),
              selected: _group == null,
              showCheckmark: false,
              onSelected: (_) => _filter(null),
            ),
            for (final entry in groups.entries)
              StarBridgeChoiceChip(
                controlKey: Key(
                  'profile-achievement-picker-group-${entry.key}',
                ),
                label: strings
                    .text('profile.achievements.group')
                    .replaceAll(
                      '{group}',
                      strings.text(entry.value.first.definition.groupNameKey),
                    )
                    .replaceAll('{count}', '${entry.value.length}'),
                selected: _group == entry.key,
                showCheckmark: false,
                onSelected: (_) => _filter(entry.key),
              ),
          ],
        ),
        SizedBox(height: tokens.space.md),
        Expanded(
          child: shown.isEmpty
              ? ProfilePickerEmpty(
                  title: strings
                      .text('profile.achievements.noMatch')
                      .replaceAll('{query}', _search.text.trim()),
                  body: strings.text('profile.achievements.noMatchHint'),
                )
              : GridView.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 132,
                    mainAxisSpacing: tokens.space.sm,
                    crossAxisSpacing: tokens.space.sm,
                    childAspectRatio: 0.72,
                  ),
                  itemCount: shown.length,
                  itemBuilder: (_, index) {
                    final item = shown[index];
                    final id = item.definition.id;
                    final order = _slots.indexOf(id);
                    final number = order < 0 ? widget.usedElsewhere[id] : null;
                    String? used(String key) => number == null
                        ? null
                        : strings.text(key).replaceAll('{n}', '$number');
                    final reason = used('profile.achievements.used');
                    return _Tile(
                      key: ValueKey(id),
                      reason: reason,
                      badge: used('profile.achievements.usedBadge'),
                      onReason: (active) {
                        if (mounted && (active || _reason == reason)) {
                          setState(() => _reason = active ? reason : null);
                        }
                      },
                      definition: item.definition,
                      earnedAt: item.earnedAt,
                      order: order < 0 ? null : order + 1,
                      slots: _slots,
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required super.key,
    required this.reason,
    required this.badge,
    required this.onReason,
    required this.definition,
    required this.earnedAt,
    required this.order,
    required this.slots,
  });

  final String? reason, badge;
  final ValueChanged<bool> onReason;
  final AchievementDefinition definition;
  final DateTime? earnedAt;
  final int? order;
  final ProfilePickerSlots slots;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final tier = achievementQuality(definition);
    final quality = achievementQualityLabel(strings, tier);
    // D920: the tier word wears its tier colour, as in the achievement hall
    // (deep ink on light surfaces, the frame colour on dark ones).
    final finish = AchievementHallObject.finishFor(tier);
    final tierColor = Theme.of(context).brightness == Brightness.light
        ? finish.ink
        : finish.frame;
    return ProfilePickerCard(
      slots: slots,
      id: definition.id,
      reason: reason,
      onReason: onReason,
      onReasonTap: reason == null ? null : () => onReason(true),
      controlKey: Key('profile-achievement-pick-${definition.id}'),
      art: AchievementArt(definition: definition, earned: true, size: 76),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Stack(
              children: [
                LayoutBuilder(
                  builder: (context, c) => AchievementArt(
                    definition: definition,
                    earned: true,
                    size: c.biggest.shortestSide,
                  ),
                ),
                if (badge case final label?)
                  ProfilePickerUsedBadge(label, stretch: true),
                if (order case final order?)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: ProfilePickerNumber(order),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            profileAchievementName(context, definition),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: tokens.colors.textPrimary,
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: quality,
                  style: TextStyle(
                    color: tierColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (earnedAt case final at?)
                  TextSpan(
                    text:
                        ' · ${MaterialLocalizations.of(context).formatShortMonthDay(at.toLocal())}',
                  ),
              ],
            ),
            key: Key('profile-achievement-pick-tier-${definition.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: tokens.colors.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// The draft keeps the large first slot and all eight small slots in place.
class _OrderPanel extends StatelessWidget {
  const _OrderPanel({required this.slots, required this.byId});
  final ProfilePickerSlots slots;
  final Map<String, AchievementDefinition> byId;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final strings = AppStrings.of(context);
    final hero = byId[slots[0]];
    Widget place(int index, double size) {
      final d = byId[slots[index]];
      return SizedBox.square(
        dimension: size,
        child: ProfilePickerSlot(
          slots: slots,
          index: index,
          label: d == null ? null : profileAchievementName(context, d),
          art: d == null
              ? null
              : AchievementArt(definition: d, earned: true, size: 76),
          child: d != null
              ? AchievementArt(definition: d, earned: true, size: size)
              : DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: tokens.colors.textPrimary.withValues(alpha: .14),
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '${index + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.colors.textSecondary.withValues(
                          alpha: .6,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      );
    }

    return DecoratedBox(
      key: slots.panel,
      decoration: BoxDecoration(
        color: tokens.colors.textPrimary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: EdgeInsets.all(tokens.space.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    strings.text(
                      slots.outside
                          ? 'profile.picker.out'
                          : 'profile.achievements.preview',
                    ),
                    style: text.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  '${slots.count} / $_limit',
                  style: text.titleSmall?.copyWith(
                    color: tokens.colors.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            SizedBox(height: tokens.space.sm),
            Expanded(
              child: Align(
                alignment: Alignment.topLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SizedBox(
                    width: 236,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        place(0, 236),
                        const SizedBox(height: 6),
                        if (hero != null)
                          Text(
                            profileAchievementName(context, hero),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (slots.hasGaps)
                          Text(
                            strings.text('profile.achievements.compactHint'),
                            style: text.bodySmall?.copyWith(
                              color: tokens.colors.textSecondary,
                            ),
                          ),
                        SizedBox(height: tokens.space.sm),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [
                            for (var i = 1; i < _limit; i++) place(i, 56),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(height: tokens.space.sm),
            Text(
              strings.text('profile.achievements.orderHint'),
              style: text.bodySmall?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
