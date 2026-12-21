import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';

import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'party_rooms_module.dart';
import 'room_tag_catalog.dart';
import 'room_tag_colors.dart';
import 'room_selected_tags.dart';

String tagCopy(BuildContext context, String key) {
  final locale = Localizations.localeOf(context);
  final entry = _copy[key]!;
  return locale.languageCode != 'zh'
      ? entry.$3
      : locale.countryCode == 'TW'
      ? entry.$2
      : entry.$1;
}

const _copy = <String, (String, String, String)>{
  'title': ('选择房间标签', '選擇房間標籤', 'Choose room tags'),
  'searchTags': ('搜索标签或分类', '搜尋標籤或分類', 'Search tags or categories'),
  'choose': ('选择标签', '選擇標籤', 'Choose tags'),
  'gameplay': ('玩法路径', '玩法路徑', 'Gameplay paths'),
  'context': ('附加标签', '附加標籤', 'Additional tags'),
  'pace': ('队伍节奏', '隊伍節奏', 'Pace'),
  'experience': ('经验氛围', '經驗氛圍', 'Experience'),
  'need': ('当前缺口', '目前缺口', 'Roles needed'),
  'other': ('其他', '其他', 'Other'),
  'browse': (
    '点名称即选中，再点一次取消；点 › 只展开下一级。',
    '點名稱即選取，再點一次取消；點 › 只展開下一層。',
    'Click a name to choose it, click again to remove it; › only opens the next level.',
  ),
  'open': ('展开下一级', '展開下一層', 'Open next level'),
  'inside': ('已选下级', '已選下層', 'Picked inside'),
  // The filter panel's "this whole level" choice.
  'add': ('选择当前层级', '選擇目前層級', 'Choose this level'),
  'required': (
    '至少选择一条玩法路径。',
    '至少選擇一條玩法路徑。',
    'Choose at least one gameplay path.',
  ),
  'gameplayLimit': (
    '玩法路径最多选择 3 条。',
    '玩法路徑最多選擇 3 條。',
    'Choose up to 3 gameplay paths.',
  ),
  'contextLimit': (
    '附加标签最多选择 3 个。',
    '附加標籤最多選擇 3 個。',
    'Choose up to 3 additional tags.',
  ),
  'totalLimit': ('最多选择 5 个标签。', '最多選擇 5 個標籤。', 'Choose up to 5 tags in total.'),
  'unknown': (
    '标签目录已变化，请重新选择。',
    '標籤目錄已變更，請重新選擇。',
    'The catalog changed. Choose tags again.',
  ),
  'branch': ('同一分支仅保留一个层级。', '同一分支僅保留一個層級。', 'Choose one level per branch.'),
  'cancel': ('取消', '取消', 'Cancel'),
  'confirm': ('确认标签', '確認標籤', 'Confirm tags'),
  'filter': ('筛选标签', '篩選標籤', 'Filter tags'),
  'clear': ('清除筛选', '清除篩選', 'Clear filters'),
  'search': ('搜索房间或玩法', '搜尋房間或玩法', 'Search rooms or gameplay'),
  'noMatches': (
    '没有符合筛选条件的房间。',
    '沒有符合篩選條件的房間。',
    'No rooms match these filters.',
  ),
};

Future<Set<String>?> showRoomTagPicker(
  BuildContext context, {
  required List<RoomTag> options,
  required Set<String> selected,
  bool filter = false,
  InteractionSource? source,
  ValueChanged<InteractionSource>? onConfirmed,
}) => showStarBridgeDialog<Set<String>>(
  context,
  source: source,
  useRootNavigator: false,
  builder: (_) => _TagPicker(
    options: options,
    selected: selected,
    filter: filter,
    onConfirmed: onConfirmed,
  ),
);

class _TagPicker extends StatefulWidget {
  const _TagPicker({
    required this.options,
    required this.selected,
    required this.filter,
    this.onConfirmed,
  });
  final List<RoomTag> options;
  final Set<String> selected;
  final bool filter;
  final ValueChanged<InteractionSource>? onConfirmed;
  @override
  State<_TagPicker> createState() => _TagPickerState();
}

class _TagPickerState extends State<_TagPicker> {
  late final catalog = RoomTagCatalog(widget.options);
  late Set<String> selected = catalog.normalizeSelection(widget.selected);
  List<String> path = [];
  String query = '';
  String? error;
  final _searchFocus = FocusNode(debugLabel: 'room-tag-search');
  InteractionSource _tagSource = InteractionSource.programmatic;

  @override
  void dispose() {
    _searchFocus.dispose();
    super.dispose();
  }

  void add(String id) {
    final next = catalog.adding(selected, id);
    final failure = widget.filter
        ? null
        : catalog.invalid(next, requireGameplay: false);
    setState(() {
      _tagSource = StarBridgeActivationOrigin.sourceOf(context);
      error = failure;
      if (failure == null) selected = next;
    });
  }

  /// User 12-13: a click on a name chooses it (and opens its next level);
  /// a second click removes it. Categories that are not tags only open.
  void pick(int level, String id) {
    final open = [...path.take(level), id];
    if (!catalog.options.containsKey(id)) {
      setState(() {
        path = open;
        error = null;
      });
      return;
    }
    final key = RoomTagCatalog.normalize(id);
    if (selected.contains(key)) {
      setState(() {
        _tagSource = StarBridgeActivationOrigin.sourceOf(context);
        selected.remove(key);
        error = null;
        path = open;
      });
      return;
    }
    add(id);
    setState(() => path = open);
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => tagCopy(context, key);
    final levels = <List<String>>[catalog.children(null)];
    for (final id in path.take(2)) {
      final children = catalog.children(id);
      if (children.isNotEmpty) levels.add(children);
    }
    return AlertDialog(
      title: Text(t(widget.filter ? 'filter' : 'title')),
      // The count and the chosen chips stay above the scrolling part, so
      // they are never cut off (user 12-13), and the body fits the window.
      content: SizedBox(
        width: 850,
        height: (MediaQuery.sizeOf(context).height * .62).clamp(360.0, 600.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${t('gameplay')} · ${selected.length}${widget.filter ? '' : ' / 5'}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            // One chip row is always reserved, so choosing several main
            // tags never shifts the rows under the pointer (D964).
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: RoomSelectedTags(
                changeSource: _tagSource,
                fallbackFocus: _searchFocus,
                tags: catalog.options.values.where(
                  (tag) => selected.contains(RoomTagCatalog.normalize(tag.id)),
                ),
                onRemove: (id, source) => setState(() {
                  _tagSource = source;
                  selected.remove(RoomTagCatalog.normalize(id));
                }),
              ),
            ),
            const Divider(height: 20),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      path.isEmpty
                          ? t('browse')
                          : path
                                .map(
                                  (id) => catalog.label(
                                    id,
                                    strings: AppStrings.of(context),
                                  ),
                                )
                                .join(' / '),
                    ),
                    const SizedBox(height: 8),
                    StarBridgeFieldFrame(
                      focusNode: _searchFocus,
                      builder: (_, focus) => TextField(
                        focusNode: focus,
                        key: const Key('tag-catalog-search'),
                        decoration: InputDecoration(labelText: t('searchTags')),
                        onChanged: (value) =>
                            setState(() => query = value.trim().toLowerCase()),
                        contextMenuBuilder: starBridgeTextContextMenu,
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (query.isNotEmpty)
                      SizedBox(
                        height: 220,
                        child: Material(
                          color: Colors.transparent,
                          child: ListView(
                            children: [
                              for (final tag in catalog.options.values.where(
                                (tag) =>
                                    RoomTagCatalog.fullText(tag)
                                        .toLowerCase()
                                        .contains(query),
                              ))
                                StarBridgeActionRow(
                                  controlKey: ValueKey('search-tag-${tag.id}'),
                                  semanticLabel: RoomTagCatalog.fullText(
                                    tag,
                                    strings: AppStrings.of(context),
                                  ),
                                  semanticSelected: selected.contains(tag.id),
                                  onActivate: (_, _) => add(tag.id),
                                  child: ExcludeSemantics(
                                    child: ListTile(
                                      title: Text(
                                        RoomTagCatalog.fullText(
                                          tag,
                                          strings: AppStrings.of(context),
                                        ),
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              color: roomTagColors(
                                                context,
                                                tag.id,
                                              ).foreground,
                                            ),
                                      ),
                                      selected: selected.contains(tag.id),
                                      selectedTileColor: roomTagColors(
                                        context,
                                        tag.id,
                                      ).soft,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      )
                    else
                      LayoutBuilder(
                        builder: (context, bounds) {
                          final wide = bounds.maxWidth >= 620;
                          final columns = <Widget>[
                            for (var level = 0; level < levels.length; level++)
                              SizedBox(
                                width: wide
                                    ? (bounds.maxWidth - 16) / 3
                                    : bounds.maxWidth,
                                height: wide ? 220 : 150,
                                child: Card.outlined(
                                  margin: const EdgeInsets.all(2),
                                  child: ListView(
                                    children: [
                                      for (final id in levels[level])
                                        _BrowseRow(
                                          id: id,
                                          label: catalog.label(
                                            id,
                                            strings: AppStrings.of(context),
                                          ),
                                          choosable: catalog.options
                                              .containsKey(id),
                                          chosen: selected.contains(
                                            RoomTagCatalog.normalize(id),
                                          ),
                                          open: path.contains(id),
                                          inside: selected
                                              .where(
                                                (s) =>
                                                    s != id &&
                                                    RoomTagCatalog.descendant(
                                                      s,
                                                      id,
                                                    ),
                                              )
                                              .length,
                                          insideLabel: t('inside'),
                                          hasChildren: catalog
                                              .children(id)
                                              .isNotEmpty,
                                          openLabel: t('open'),
                                          onPick: () => pick(level, id),
                                          onOpen: () => setState(() {
                                            path = [...path.take(level), id];
                                            error = null;
                                          }),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                          ];
                          return wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: columns,
                                )
                              : Column(children: columns);
                        },
                      ),
                    const Divider(height: 24),
                    Text(
                      t('context'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    for (final group in ['need', 'pace', 'experience', 'other'])
                      if (catalog.options.values.any(
                        (tag) =>
                            !tag.isGameplay &&
                            RoomTagCatalog.group(tag.id) == group,
                      )) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 12, bottom: 6),
                          child: Text(t(group)),
                        ),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final tag in catalog.options.values.where(
                              (tag) =>
                                  !tag.isGameplay &&
                                  RoomTagCatalog.group(tag.id) == group,
                            ))
                              StarBridgeChoiceChip.filter(
                                controlKey: ValueKey('context-tag-${tag.id}'),
                                label: RoomTagCatalog.fullText(
                                  tag,
                                  strings: AppStrings.of(context),
                                ),
                                selected: selected.contains(tag.id),
                                selectedColor: roomTagColors(
                                  context,
                                  tag.id,
                                ).soft,
                                foregroundColor: roomTagColors(
                                  context,
                                  tag.id,
                                ).foreground,
                                onSelected: (value) => value
                                    ? add(tag.id)
                                    : setState(() {
                                        _tagSource =
                                            StarBridgeActivationOrigin.sourceOf(
                                              context,
                                            );
                                        selected.remove(tag.id);
                                      }),
                              ),
                          ],
                        ),
                      ],
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(
                          t(error!),
                          style: TextStyle(
                            color: context.tokens.colors.warning,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        StarBridgeActionButton(
          controlKey: const Key('room-tags-cancel'),
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source),
          child: Text(t('cancel')),
        ),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.primary,
          controlKey: const Key('room-tags-confirm'),
          onActivate: (source) {
            final failure = widget.filter ? null : catalog.invalid(selected);
            if (failure != null) {
              setState(() => error = failure);
              return;
            }
            widget.onConfirmed?.call(source);
            dismissStarBridgeDialog(context, source: source, result: selected);
          },
          child: Text(t('confirm')),
        ),
      ],
    );
  }
}

/// One row of the gameplay columns: the name chooses (tick + tag colour),
/// the › on the right only opens the next level.
class _BrowseRow extends StatelessWidget {
  const _BrowseRow({
    required this.id,
    required this.label,
    required this.choosable,
    required this.chosen,
    required this.open,
    required this.inside,
    required this.insideLabel,
    required this.hasChildren,
    required this.openLabel,
    required this.onPick,
    required this.onOpen,
  });

  final String id, label, openLabel, insideLabel;
  final bool choosable, chosen, open, hasChildren;
  final int inside;
  final VoidCallback onPick, onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = roomTagColors(context, id);
    final tokens = context.tokens;
    return Container(
      color: chosen
          ? colors.soft
          : open
          ? tokens.colors.textSecondary.withValues(alpha: .10)
          : null,
      child: Row(
        children: [
          Expanded(
            child: StarBridgeActionRow(
              controlKey: ValueKey('browse-tag-$id'),
              semanticLabel: !chosen && inside > 0
                  ? '$label · $insideLabel $inside'
                  : label,
              semanticSelected: chosen,
              onActivate: (_, _) => onPick(),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    if (choosable) ...[
                      StandardIcon(
                        chosen
                            ? StandardIconSemantic.checkCircle
                            : StandardIconSemantic.radioButtonUnchecked,
                        size: 16,
                        color: chosen
                            ? colors.foreground
                            : tokens.colors.textSecondary,
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.foreground,
                          fontWeight: chosen || open ? FontWeight.w700 : null,
                        ),
                      ),
                    ),
                    if (!chosen && inside > 0)
                      Container(
                        key: ValueKey('browse-inside-$id'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.soft,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '$insideLabel $inside',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: colors.foreground),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          if (hasChildren)
            StarBridgeTooltip(
              message: openLabel,
              child: StarBridgeActionRow(
                controlKey: ValueKey('browse-open-$id'),
                semanticLabel: '$label · $openLabel',
                onActivate: (_, _) => onOpen(),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  child: StandardIcon(
                    StandardIconSemantic.chevronRight,
                    size: 16,
                    color: open
                        ? colors.foreground
                        : tokens.colors.textSecondary,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
