import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_search_field.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../direct_messages/chat_avatar.dart';
import 'player_activity_copy.dart';
import 'player_activity_targets.dart';

class PlayerActivityPicker extends StatefulWidget {
  const PlayerActivityPicker({
    required this.organizations,
    required this.choices,
    required this.added,
    required this.add,
    super.key,
  });
  final bool organizations;
  final List<ActivityChoice> choices;
  final Set<String> added;
  final Future<bool> Function(String id) add;

  @override
  State<PlayerActivityPicker> createState() => _ActivityPickerState();
}

class _ActivityPickerState extends State<PlayerActivityPicker> {
  static const size = 8;
  String query = '';
  int page = 0;
  bool busy = false;
  late final added = {...widget.added};

  Future<void> add(String id, InteractionSource source) async {
    if (busy || added.contains(id)) return;
    setState(() => busy = true);
    final saved = await widget.add(id);
    if (!mounted) return;
    if (!saved) {
      // The connected panel owns the error and explicit reload.
      if (ModalRoute.of(context)?.isCurrent == true) {
        dismissStarBridgeDialog<void>(context, source: source);
      }
      return;
    }
    setState(() {
      added.add(id);
      busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = PlayerActivityCopy(Localizations.localeOf(context));
    final t = context.tokens;
    final text = Theme.of(context).textTheme;
    final org = widget.organizations;
    final count = widget.choices.length;
    final matches = widget.choices
        .where(
          (choice) =>
              choice.name.toLowerCase().contains(query) ||
              (choice.code?.toLowerCase().contains(query) ?? false),
        )
        .toList();
    final total = matches.length;
    final pages = total == 0 ? 1 : (total + size - 1) ~/ size;
    final first = page * size;
    final end = (first + size).clamp(0, total);
    Widget button(String label, ValueChanged<InteractionSource>? activate) =>
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          onActivate: activate,
          child: Text(label),
        );

    Widget item(ActivityChoice choice) {
      final selected = added.contains(choice.id);
      final hint = [
        if (org && choice.memberCount != null) c.members(choice.memberCount!),
        if (!org) c.friend,
        if (selected) c('已添加', '已新增', 'Added'),
      ].join(' · ');
      return Container(
        key: ValueKey(choice.id),
        padding: EdgeInsets.symmetric(vertical: t.space.sm),
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: t.surfaces.raised.border,
              width: t.stroke.hairline,
            ),
          ),
        ),
        child: Opacity(
          opacity: selected ? 0.55 : 1,
          child: Row(
            children: [
              ChatAvatar(label: choice.name, size: 32),
              SizedBox(width: t.space.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      choice.name,
                      style: text.bodyLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      hint,
                      style: text.bodySmall?.copyWith(
                        color: t.colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!selected)
                button(
                  c('添加', '新增', 'Add'),
                  busy ? null : (source) => add(choice.id, source),
                ),
            ],
          ),
        ),
      );
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(
        width: 560,
        child: StarBridgeSurface(
          role: SurfaceRole.raised,
          padding: EdgeInsets.all(t.space.xl),
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(org ? c.org : c.person, style: text.titleLarge),
                SizedBox(height: t.space.xxs),
                Text(
                  org
                      ? c(
                          '你加入了 $count 个组织，添加后可单独设置提醒。',
                          '你加入了 $count 個組織，新增後可單獨設定提醒。',
                          'You belong to $count ${count == 1 ? "organization" : "organizations"}. Add one to set its notifications on its own.',
                        )
                      : c(
                          '你有 $count 个好友，添加后可单独设置提醒。',
                          '你有 $count 個好友，新增後可單獨設定提醒。',
                          'You have $count ${count == 1 ? "friend" : "friends"}. Add one to set their notifications on their own.',
                        ),
                  style: text.bodyMedium?.copyWith(
                    color: t.colors.textSecondary,
                  ),
                ),
                SizedBox(height: t.space.lg),
                StarBridgeSearchField(
                  hint: org
                      ? c(
                          '搜索组织名称或代号',
                          '搜尋組織名稱或代號',
                          'Search by organization name or code',
                        )
                      : c('搜索好友名称', '搜尋好友名稱', 'Search friends by name'),
                  clearLabel: c('清除搜索', '清除搜尋', 'Clear search'),
                  onChanged: (value) => setState(() {
                    query = value.trim().toLowerCase();
                    page = 0;
                  }),
                ),
                SizedBox(height: t.space.md),
                Text(
                  total == 0
                      ? c('没有符合条件的结果', '沒有符合條件的結果', 'No matches')
                      : c(
                          '第 ${first + 1}–$end 个，共 $total 个',
                          '第 ${first + 1}–$end 個，共 $total 個',
                          '${first + 1}–$end of $total',
                        ),
                  style: text.labelMedium?.copyWith(
                    color: t.colors.textSecondary,
                  ),
                ),
                SizedBox(height: t.space.xs),
                for (final choice in matches.skip(first).take(size))
                  item(choice),
                SizedBox(height: t.space.md),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: t.space.sm,
                  spacing: t.space.sm,
                  children: [
                    Wrap(
                      spacing: t.space.sm,
                      runSpacing: t.space.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        button(
                          c('上一页', '上一頁', 'Previous'),
                          page == 0 ? null : (_) => setState(() => page--),
                        ),
                        Text('${page + 1} / $pages', style: text.bodyMedium),
                        button(
                          c('下一页', '下一頁', 'Next'),
                          page + 1 >= pages
                              ? null
                              : (_) => setState(() => page++),
                        ),
                      ],
                    ),
                    button(
                      c('完成', '完成', 'Done'),
                      (source) => dismissStarBridgeDialog<void>(
                        context,
                        source: source,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
