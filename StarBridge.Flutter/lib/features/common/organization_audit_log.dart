import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_search_field.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/interaction/starbridge_removable_chip_group.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'management_member_copy.dart';
import 'organization_holo_choice.dart';

class OrganizationAuditEntry {
  const OrganizationAuditEntry({
    required this.at,
    required this.action,
    this.actor = '',
    this.target = '',
    this.detail = '',
    this.interval,
    this.repeat,
    this.trailing,
    this.key,
  });
  final DateTime? at;
  final String action, actor, target, detail;
  final String? interval, repeat;
  final Widget? trailing;
  final Key? key;
}

String auditText(BuildContext context, String key) {
  const copy = {
    'today': ('今天', '今天', 'Today'),
    'yesterday': ('昨天', '昨天', 'Yesterday'),
    'unknown': ('时间未知', '時間未知', 'Time unknown'),
    'submit': ('搜索', '搜尋', 'Search'),
    'search': ('搜索操作记录', '搜尋操作記錄', 'Search activity'),
    'loaded': (
      '已读到的 # 条中，符合 @ 条',
      '已讀到的 # 條中，符合 @ 條',
      '@ matches among # loaded entries',
    ),
    'more': ('加载更多', '載入更多', 'Load more'),
    'none': ('没有符合条件的操作记录', '沒有符合條件的操作記錄', 'No matching activity'),
    'empty': ('暂无操作记录', '暫無操作記錄', 'No activity recorded yet'),
  };
  final value = copy[key];
  if (value == null) return managementText(context, key);
  final locale = AppStrings.of(context).locale;
  return locale.languageCode == 'en'
      ? value.$3
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? value.$2
      : value.$1;
}

/// The owner applies the filters locally or via the existing server query.
class OrganizationAuditLog extends StatelessWidget {
  const OrganizationAuditLog({
    super.key,
    required this.entries,
    required this.types,
    required this.type,
    required this.query,
    required this.search,
    required this.onFilter,
    required this.loading,
    this.onMore,
    this.onRetry,
    this.error,
    this.count,
    this.now,
    this.bounded = false,
    this.padding = EdgeInsets.zero,
  });
  final List<OrganizationAuditEntry> entries;
  final Map<String, String> types;
  final String type, query;
  final TextEditingController search;
  final void Function(String, String) onFilter;
  final bool loading, bounded;
  final VoidCallback? onMore, onRetry;
  final String? error, count;
  final DateTime? now;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    String t(String key) => auditText(context, key);
    void applySearch(String selectedType) {
      final text = search.text.characters.take(128).toString();
      if (text != search.text) search.text = text;
      onFilter(selectedType, text);
    }

    void remove(String id) {
      if (loading) return;
      if (id != 'type') {
        search.clear();
      } else {
        search.text = query;
      }
      onFilter(id == 'query' ? type : 'All', id == 'type' ? query : '');
    }

    final labels = {
      if (type != 'All' && types.containsKey(type)) 'type': types[type]!,
      if (query.isNotEmpty) 'query': query,
    };
    final rows = _rows(context);
    if (onMore != null) {
      rows.add(
        () => Center(
          child: StarBridgeActionButton(
            controlKey: const Key('log-next'),
            kind: StarBridgeActionKind.secondary,
            onActivate: loading ? null : (_) => onMore!(),
            child: Text(t('more')),
          ),
        ),
      );
    }
    final list = ListView.builder(
      key: const Key('audit-list'),
      padding: padding,
      primary: false,
      shrinkWrap: !bounded,
      physics: bounded ? null : const NeverScrollableScrollPhysics(),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i](),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (types.isNotEmpty)
          Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  runSpacing: 4,
                  spacing: 8,
                  children: [
                    for (final item in types.entries)
                      OrganizationHoloChoice(
                        controlKey: ValueKey('log-filter-${item.key}'),
                        label: item.value,
                        selected: type == item.key,
                        inGroup: true,
                        onSelected: loading
                            ? null
                            : (_) => applySearch(item.key),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                StarBridgeSearchField(
                  fieldKey: const Key('log-search'),
                  controller: search,
                  hint: t('search'),
                  clearLabel: AppStrings.of(context)
                      .text('settings.search.clear'),
                  enabled: !loading,
                  onSubmitted: (_) => runStarBridgeActivation<void>(
                    InteractionSource.keyboard,
                    () async {
                      applySearch(type);
                    },
                  ),
                  onCleared: () => onFilter(type, ''),
                ),
                SizedBox(
                  height: 48,
                  child: Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          primary: false,
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: 8,
                            children: [
                              if (count != null)
                                Text(
                                  count!,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              if (labels.isNotEmpty)
                                IgnorePointer(
                                  ignoring: loading,
                                  child: StarBridgeRemovableChipGroup(
                                    chips: [
                                      for (final label in labels.entries)
                                        SuiteChipData(
                                          id: label.key,
                                          label: label.value,
                                          removable: true,
                                          removeLabel:
                                              '${t("removeChip")} ${label.value}',
                                        ),
                                    ],
                                    onRemove: (id, _) => remove(id),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (labels.isNotEmpty)
                        StarBridgeActionButton(
                          controlKey: const Key('audit-clear'),
                          kind: StarBridgeActionKind.secondary,
                          onActivate: loading ? null : (_) => remove('all'),
                          child: Text(t('clear')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (bounded) Expanded(child: list) else list,
      ],
    );
  }

  List<Widget Function()> _rows(BuildContext context) {
    String t(String key) => auditText(context, key);
    final rows = <Widget Function()>[];
    if (error != null) {
      rows.add(
        () => StarBridgePageState.failed(
          size: StarBridgePageStateSize.inline,
          title: '',
          body: error!,
          actionLabel: t('retry'),
          onAction: onRetry == null ? null : (_) => onRetry!(),
        ),
      );
    } else if (!loading && entries.isEmpty) {
      rows.add(
        () => StarBridgePageState.empty(
          size: StarBridgePageStateSize.inline,
          title: t(type == 'All' && query.isEmpty ? 'empty' : 'none'),
        ),
      );
    }
    final today = DateUtils.dateOnly((now ?? DateTime.now()).toLocal());
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    final ordered = entries.indexed.toList()
      ..sort((a, b) {
        final x = a.$2.at, y = b.$2.at;
        final cmp = x == null
            ? (y == null ? 0 : 1)
            : y == null
            ? -1
            : y.compareTo(x);
        return cmp == 0 ? a.$1.compareTo(b.$1) : cmp;
      });
    DateTime? previous;
    var first = true;
    for (final (_, entry) in ordered) {
      final local = entry.at?.toLocal();
      final day = local == null ? null : DateUtils.dateOnly(local);
      if (first || previous != day) {
        final title = day == null
            ? t('unknown')
            : day == today
            ? t('today')
            : day == yesterday
            ? t('yesterday')
            : MaterialLocalizations.of(context).formatShortDate(day);
        rows.add(
          () => Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              spacing: 10,
              children: [
                Text(title, style: Theme.of(context).textTheme.labelLarge),
                const Expanded(child: Divider(height: 1)),
              ],
            ),
          ),
        );
      }
      first = false;
      previous = day;
      rows.add(() => _entry(context, entry, local));
    }
    return rows;
  }

  Widget _entry(
    BuildContext context,
    OrganizationAuditEntry entry,
    DateTime? local,
  ) {
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(
      color: context.tokens.colors.textSecondary,
    );
    final time =
        entry.interval ??
        (local == null
            ? null
            : MaterialLocalizations.of(context).formatTimeOfDay(
                TimeOfDay.fromDateTime(local),
                alwaysUse24HourFormat: true,
              ));
    return Padding(
      key: entry.key,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (entry.actor.isNotEmpty) ...[
            SizedBox.square(
              dimension: 32,
              child: ColoredBox(
                color: context.tokens.surfaces.selected.fill,
                child: Center(
                  child: Text(entry.actor.characters.first.toUpperCase()),
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (entry.actor.isNotEmpty)
                      Text(entry.actor, style: text.titleSmall),
                    Text(entry.action, style: text.titleMedium),
                    if (entry.target.isNotEmpty)
                      Text(entry.target, style: text.titleSmall),
                    if (entry.repeat != null)
                      Text(entry.repeat!, style: text.labelLarge),
                    if (time != null) Text(time, style: muted),
                  ],
                ),
                if (entry.detail.isNotEmpty)
                  SelectableText(
                    entry.detail,
                    style: muted,
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
              ],
            ),
          ),
          if (entry.trailing != null) ...[
            const SizedBox(width: 8),
            entry.trailing!,
          ],
        ],
      ),
    );
  }
}
