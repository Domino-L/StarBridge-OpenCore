import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_checklist_data.dart';
import 'achievement_presentation.dart';

/// 详情里的清单：「全部 N 个」类成就列出每一项，到过的点亮、没到的灰。
/// 超过 [foldAbove] 项默认收起，只留计数和展开按钮。
class AchievementChecklist extends StatefulWidget {
  const AchievementChecklist({
    required this.presentation,
    this.initiallyExpanded = false,
    super.key,
  });

  static const foldAbove = 8;

  final AchievementPresentation presentation;
  final bool initiallyExpanded;

  @override
  State<AchievementChecklist> createState() => _AchievementChecklistState();
}

class _AchievementChecklistState extends State<AchievementChecklist> {
  late bool _expanded = widget.initiallyExpanded;

  String _name(ChecklistName name) {
    final locale = widget.presentation.strings.locale;
    if (locale.languageCode != 'zh') return name.$3;
    return locale.countryCode == 'TW' ? name.$2 : name.$1;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.presentation;
    final groups = achievementChecklists[p.definition.id]!;
    final tokens = context.tokens;
    final s = AppStrings.of(context);
    final secondary = TextStyle(
      fontSize: 12,
      color: tokens.colors.textSecondary,
    );
    // Earned means every item was reached, even without the single records.
    bool reached(String id) =>
        p.earned ||
        (id.startsWith('journey-station-')
            ? p.collection.earnedAt.containsKey(id)
            : p.collection.isEarned(id));
    final all = [for (final group in groups) ...group.items];
    final known = p.collection.isConfirmed(p.definition.id);
    final count = all.where((item) => reached(item.$1)).length;
    final foldable = all.length > AchievementChecklist.foldAbove;
    final open = !foldable || _expanded;
    final header = known
        ? s
              .text('achievements.checklist.count')
              .replaceAll('{done}', '$count')
              .replaceAll('{total}', '${all.length}')
        : s.text('achievements.progressPending');

    return Column(
      key: const Key('achievement-checklist'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(header, style: secondary),
            if (foldable)
              StarBridgeActionButton(
                controlKey: const Key('achievement-checklist-toggle'),
                onActivate: (_) => setState(() => _expanded = !_expanded),
                child: Text(
                  s.text(
                    _expanded
                        ? 'achievements.checklist.fold'
                        : 'achievements.checklist.unfold',
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        LinearProgressIndicator(
          value: all.isEmpty || !known ? 0 : count / all.length,
          minHeight: 3,
          borderRadius: BorderRadius.circular(2),
        ),
        if (open)
          LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              final columns = constraints.maxWidth >= 420 * scale ? 2 : 1;
              final width =
                  (constraints.maxWidth - (columns - 1) * 16) / columns;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final group in groups) ...[
                    const SizedBox(height: 12),
                    if (group.title case final title?) ...[
                      Text(
                        '${_name(title)} · '
                        '${group.items.where((i) => reached(i.$1)).length}'
                        ' / ${group.items.length}',
                        style: secondary.copyWith(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Wrap(
                      spacing: 16,
                      runSpacing: 6,
                      children: [
                        for (final (id, name) in group.items)
                          SizedBox(
                            width: width,
                            child: _ChecklistRow(
                              key: Key('achievement-checklist-$id'),
                              name: _name(name),
                              done: reached(id),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
      ],
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow({required this.name, required this.done, super.key});

  final String name;
  final bool done;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final s = AppStrings.of(context);
    return Semantics(
      label:
          '$name · ${s.text(done ? 'achievements.checklist.done' : 'achievements.checklist.notYet')}',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done ? tokens.colors.accent : null,
                border: Border.all(
                  color: done
                      ? tokens.colors.accent
                      : tokens.colors.textSecondary.withValues(alpha: .45),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              name,
              style: TextStyle(
                fontSize: 13,
                color: done
                    ? null
                    : tokens.colors.textSecondary.withValues(alpha: .7),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
