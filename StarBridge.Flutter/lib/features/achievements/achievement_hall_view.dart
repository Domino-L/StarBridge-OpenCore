import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'achievement_art.dart';
import 'achievement_catalog.dart';
import 'achievement_collection_port.dart';
import 'achievement_hall_completion.dart';
import 'achievement_hall_object.dart';
import 'achievement_hall_locked_item.dart';
import 'achievement_hall_points_row.dart';
import 'achievement_hall_scene_card.dart';
import 'achievement_hall_rows.dart';
import 'achievement_hall_density.dart';
import 'achievement_hall_tab.dart';
import 'achievement_hall_sidebar.dart';
import 'achievement_hall_toolbar.dart';
import 'achievement_entry.dart' show achievementPointsText;
import 'achievement_points.dart';
import 'achievement_presentation.dart';

// User 11-28: a hall with every achievement, shown first.
const _all = 'all';

class AchievementHallView extends StatefulWidget {
  const AchievementHallView({
    required this.catalog,
    required this.collection,
    required this.scrollController,
    required this.focusNodes,
    required this.onInspect,
    this.reachId,
    this.onViewChanged,
    this.actions,
    this.leaderboardEntry,
    this.notices = const [],
    super.key,
  });

  /// The page's part of the toolbar row, for the achievements of the shown
  /// category (user 12-04), and its sync notices under it. The
  /// toolbar stays above both columns when wide and scrolls away when narrow.
  final AchievementToolbarActions Function(List<AchievementDefinition> shown)?
  actions;
  final List<Widget> notices;
  final Widget? leaderboardEntry;

  /// A card that must exist even far off screen (focus returns to it).
  final String? reachId;
  final VoidCallback? onViewChanged;

  final List<AchievementDefinition> catalog;
  final AchievementCollection collection;
  final ScrollController scrollController;
  final Map<String, FocusNode> focusNodes;

  final void Function(AchievementDefinition, List<AchievementDefinition>)
  onInspect;

  @override
  State<AchievementHallView> createState() => _AchievementHallViewState();
}

class _AchievementHallViewState extends State<AchievementHallView> {
  final _tabKeys = <String, GlobalKey>{};
  final _categoryFocusNodes = <String, FocusNode>{};
  final _chipFocusNodes = <String, FocusNode>{};
  String? _selected;
  bool? _sidebarLayout;
  String? _lastRevealedTab;
  final _toolbarKey = GlobalKey(); // keeps focus across the two layouts
  final _search = TextEditingController();
  String _filter = 'all';
  AchievementHallOrder _order = AchievementHallOrder.recent;
  String get _query => _search.text.trim().toLowerCase();

  int? _columns;

  /// A new column count moves cards to other rows; the focused one stays so.
  void _keepCardFocus(int columns) {
    final changed = _columns != null && _columns != columns;
    _columns = columns;
    if (!changed) return;
    for (final node in widget.focusNodes.values.where((n) => n.hasFocus)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && node.context != null) node.requestFocus();
      });
      break;
    }
  }

  void _change(VoidCallback update) {
    widget.onViewChanged?.call();
    setState(update);
  }

  @override
  void dispose() {
    _search.dispose();
    for (final node in [
      ..._categoryFocusNodes.values,
      ..._chipFocusNodes.values,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _toolbar(
    BuildContext context,
    int total,
    List<AchievementDefinition> shown,
  ) {
    final side = context.tokens.density.pagePadding;
    return Padding(
      padding: EdgeInsets.fromLTRB(side, side, side, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AchievementHallToolbar(
            key: _toolbarKey,
            search: _search,
            onSearch: () => _change(() {}),
            total: total,
            filter: _filter,
            onFilter: (filter) => _change(() => _filter = filter),
            order: _order,
            onOrder: (order) => _change(() => _order = order),
            actions: widget.actions?.call(shown),
          ),
          ...widget.notices,
        ],
      ),
    );
  }

  /// Rarest first: lowest share of players; unknown rarity goes last.
  int _byRarity(AchievementPresentation a, AchievementPresentation b) {
    final x = a.percentageFor(), y = b.percentageFor();
    if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
    return x.compareTo(y);
  }

  FocusNode _focusFor(String id) => widget.focusNodes.putIfAbsent(
    id,
    () => FocusNode(debugLabel: 'achievement-$id'),
  );

  void _revealSelectedTab(String id) {
    if (_lastRevealedTab == id) return;
    _lastRevealedTab = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _lastRevealedTab != id) return;
      final tab = _tabKeys[id]?.currentContext;
      final target = tab?.findRenderObject();
      if (tab == null || target == null) return;
      // Adjust only the horizontal strip, and only when the tab is clipped.
      final position = Scrollable.of(tab, axis: Axis.horizontal).position;
      position.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
      position.ensureVisible(
        target,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  // The side list and the top chips live in different subtrees; keep keyboard
  // focus on the selected category when the width crosses the breakpoint.
  void _carryCategoryFocus(bool sidebar, String selected) {
    final previous = _sidebarLayout;
    _sidebarLayout = sidebar;
    if (previous == null || previous == sidebar) return;
    final previousNodes = previous ? _categoryFocusNodes : _chipFocusNodes;
    if (!previousNodes.values.any((node) => node.hasFocus)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final nodes = sidebar ? _categoryFocusNodes : _chipFocusNodes;
      final node = nodes[selected];
      node?.requestFocus();
      // A late category may sit below the sidebar viewport after widening.
      final target = node?.context;
      if (sidebar && target != null) {
        Scrollable.ensureVisible(
          target,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      }
    });
  }

  void _select(String id) {
    // A search shows every hall; picking a category ends it (D562 R1 P2).
    _change(() {
      _selected = id;
      _search.clear();
    });
    final scroll = widget.scrollController;
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget _categoryList(
    Map<String, List<AchievementPresentation>> groups,
    String selected,
  ) {
    final ids = groups.keys.toList();
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final step = switch (event.logicalKey) {
          LogicalKeyboardKey.arrowUp => -1,
          LogicalKeyboardKey.arrowDown => 1,
          _ => 0,
        };
        if (step == 0) return KeyEventResult.ignored;
        final focused = ids.indexWhere(
          (id) => _categoryFocusNodes[id]?.hasPrimaryFocus ?? false,
        );
        final index = focused < 0 ? ids.indexOf(selected) : focused;
        final next = ids[(index + step).clamp(0, ids.length - 1)];
        final node = _categoryFocusNodes[next]!;
        _select(next);
        node.requestFocus();
        if (node.context case final target?) {
          Scrollable.ensureVisible(
            target,
            alignmentPolicy: step < 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
                : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          );
        }
        return KeyEventResult.handled;
      },
      child: AchievementHallSidebar(
        entry: widget.leaderboardEntry,
        cards: [
          for (final group in groups.entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Semantics(
                selected: group.key == selected,
                child: AchievementHallSceneCard(
                  entries: group.value,
                  title: group.key == _all
                      ? AppStrings.of(context).text('achievements.hallAll')
                      : null,
                  journeyComplete:
                      group.key == achievementJourneyHall &&
                      journeyHallComplete(group.value),
                  selected: group.key == selected,
                  buttonKey: Key('achievement-hall-group-${group.key}'),
                  focus: _categoryFocusNodes.putIfAbsent(
                    group.key,
                    () => FocusNode(debugLabel: 'hall-category-${group.key}'),
                  ),
                  onPressed: () => _select(group.key),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;

    final groups = <String, List<AchievementPresentation>>{_all: []};
    for (final definition in widget.catalog) {
      final id = '${definition.source.name}:${definition.groupId}';
      final item = AchievementPresentation(
        definition,
        widget.collection,
        strings,
      );
      groups[_all]!.add(item);
      (groups[id] ??= []).add(item);
    }
    if (groups[_all]!.isEmpty) {
      return Align(
        alignment: Alignment.topCenter,
        child: _toolbar(context, 0, const []),
      );
    }
    String groupTitle(String id) => id == _all
        ? strings.text('achievements.hallAll')
        : strings.text(groups[id]!.first.definition.groupNameKey);

    // A search looks through every hall, so "全部" is shown while it runs.
    final query = _query;
    final selected = query.isNotEmpty
        ? _all
        : groups.containsKey(_selected)
        ? _selected!
        : groups.keys.first;
    final journey = selected == achievementJourneyHall;
    final entries = groups[selected]!;
    final journeyComplete = journey && journeyHallComplete(entries);
    bool found(AchievementPresentation item) =>
        query.isEmpty || item.matchesSearch(query);
    final earnedAll = [
      for (final item in entries)
        if (item.earned) item.definition,
    ];
    final earnedShown = [
      for (final item in entries)
        if (item.earned && found(item)) item,
    ];
    final earned = _filter == 'locked' || _filter == 'progress'
        ? <AchievementDefinition>[]
        : switch (_order) {
            AchievementHallOrder.recent => recentAchievements([
              for (final item in earnedShown) item.definition,
            ], widget.collection),
            AchievementHallOrder.catalog => [
              for (final item in earnedShown) item.definition,
            ],
            // Ties keep catalogue order (List.sort is not stable).
            AchievementHallOrder.rarity => [
              for (final (_, item)
                  in [...earnedShown.indexed]..sort((a, b) {
                    final rarity = _byRarity(a.$2, b.$2);
                    return rarity != 0 ? rarity : a.$1.compareTo(b.$1);
                  }))
                item.definition,
            ],
          };

    final complete = entries.every(
      (entry) => widget.collection.isConfirmed(entry.definition.id),
    );

    final palette = AchievementHallPalette(light: !tokens.isDark);
    // Text colours of the star-chart scene, now used by every hall (12-02).
    final primary = tokens.colors.textPrimary;
    final secondary = tokens.colors.textSecondary;
    final title = groupTitle(selected);
    final locked =
        [
          for (final (index, item) in entries.indexed)
            if (!item.earned &&
                widget.collection.isConfirmed(item.definition.id) &&
                _filter != 'earned' &&
                (_filter != 'progress' || item.inProgress) &&
                found(item))
              (index, item),
        ]..sort((a, b) {
          final order = switch (_order) {
            // Closest to done first, as before.
            AchievementHallOrder.recent => (b.$2.fraction ?? -1).compareTo(
              a.$2.fraction ?? -1,
            ),
            AchievementHallOrder.catalog => 0,
            AchievementHallOrder.rarity => _byRarity(a.$2, b.$2),
          };
          return order != 0 ? order : a.$1.compareTo(b.$1);
        });
    final lockedDefinitions = [for (final (_, item) in locked) item.definition];
    // User 12-02: every hall uses the star-chart scene, so objects follow its light/dark.
    final lightBackground = palette.light;
    final objectPalette = AchievementHallPalette(light: lightBackground);
    return LayoutBuilder(
      builder: (context, viewport) {
        final sidebar = viewport.maxWidth >= 900;
        _carryCategoryFocus(sidebar, selected);
        final density = AchievementHallDensity.forWidth(viewport.maxWidth);
        final sidebarWidth = density.rail;
        const sidebarGap = 16.0;
        final sceneWidth = sidebar
            ? viewport.maxWidth -
                  sidebarWidth -
                  sidebarGap -
                  tokens.density.pagePadding
            : viewport.maxWidth;
        if (!sidebar) {
          _revealSelectedTab(selected);
        } else {
          _lastRevealedTab = null;
        }
        // User 11-28 / 12-02: the grid fills the width; cards stay min..maxItem.
        final side = tokens.density.pagePadding;
        // The side rail already leaves a gap before the grid.
        final start = sidebar ? 0.0 : side;
        final gap = density.gap;
        final minItem = density.minItem, maxItem = density.maxItem;
        final available = math.max(0.0, sceneWidth - start - side);
        var columns = math.max(1, ((available + gap) / (maxItem + gap)).ceil());
        if (columns > 1 &&
            (available - gap * (columns - 1)) / columns < minItem) {
          columns = math.max(1, ((available + gap) / (minItem + gap)).floor());
        }
        _keepCardFocus(columns);
        final itemWidth = math.max(
          0.0,
          (available - gap * (columns - 1)) / columns - .5,
        );
        final objectWidth = (itemWidth - 16).clamp(0.0, maxItem - 16);
        Widget lockedTile(BuildContext context, int index) {
          final item = locked[index].$2;
          return AchievementHallLockedItem(
            key: ValueKey(item.definition.id),
            item: item,
            objectWidth: objectWidth,
            primary: primary,
            secondary: secondary,
            palette: objectPalette,
            focus: _focusFor(item.definition.id),
            onInspect: () =>
                widget.onInspect(item.definition, lockedDefinitions),
          );
        }

        Widget earnedTile(BuildContext context, int index) {
          final definition = earned[index];
          return _HallItem(
            key: ValueKey(definition.id),
            item: AchievementPresentation(
              definition,
              widget.collection,
              strings,
            ),
            objectWidth: objectWidth,
            primary: primary,
            secondary: secondary,
            lightBackground: lightBackground,
            focus: _focusFor(definition.id),
            onInspect: () => widget.onInspect(definition, earned),
          );
        }

        // User 12-04 (performance): only the rows in view are built.
        Widget rows(
          String section,
          List<AchievementDefinition> list,
          IndexedWidgetBuilder tile,
        ) => AchievementHallRows(
          key: ValueKey((selected, query, _filter, _order, section)),
          count: list.length,
          columns: columns,
          gap: gap,
          reach: list.indexWhere((d) => d.id == widget.reachId),
          tile: tile,
        );
        final lockedHeading = Row(
          key: const Key('achievement-hall-locked-heading'),
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: math.max(0.0, available - 24),
              ),
              child: Text(
                strings
                    .text('achievements.hallUncollected')
                    .replaceAll('{count}', '${locked.length}'),
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: secondary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Divider(height: 1, color: palette.lockedDivider)),
          ],
        );
        final toolbar = _toolbar(context, groups[_all]!.length, [
          for (final item in entries) item.definition,
        ]);
        final completion = AchievementHallCompletion(
          key: ValueKey(widget.collection.generation),
          title: title,
          earned: earnedAll.length,
          total: entries.length,
          complete: journeyComplete,
          showReward: journey,
          wide: available >= 720,
          primary: primary,
          secondary: secondary,
        );
        final scene = CustomScrollView(
          controller: widget.scrollController,
          slivers: [
            if (!sidebar) SliverToBoxAdapter(child: toolbar),
            if (!sidebar && widget.leaderboardEntry != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(side, 16, side, 0),
                  child: widget.leaderboardEntry,
                ),
              ),
            if (!sidebar)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(side, 16, side, 0),
                sliver: SliverToBoxAdapter(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context).copyWith(
                      dragDevices: {
                        ...ScrollConfiguration.of(context).dragDevices,
                        PointerDeviceKind.mouse,
                      },
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final group in groups.entries)
                            Padding(
                              key: _tabKeys.putIfAbsent(
                                group.key,
                                GlobalKey.new,
                              ),
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: AchievementHallTab(
                                buttonKey: Key(
                                  'achievement-hall-group-${group.key}',
                                ),
                                focus: _chipFocusNodes.putIfAbsent(
                                  group.key,
                                  () => FocusNode(
                                    debugLabel: 'hall-chip-${group.key}',
                                  ),
                                ),
                                selected: group.key == selected,
                                label:
                                    '${groupTitle(group.key)} '
                                    '${group.value.where((item) => item.earned).length}'
                                    '/${group.value.length}',
                                onSelected: () => _select(group.key),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            // User 12-04: no panel behind the cards; they sit on the backdrop.
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                start,
                16,
                // The scrollbar lane is part of the end padding.
                math.max(0.0, side - StarBridgeEdgeScroll.laneOf(context)),
                // Each row of cards already ends with one gap.
                math.max(0.0, tokens.density.pagePadding - gap),
              ),
              sliver: SliverMainAxisGroup(
                key: const Key('achievement-hall-panel'),
                slivers: [
                  // User 12-02: one compact header — title, progress with its
                  // count, and the set reward where there is one. A finished
                  // set frames that header.
                  SliverPadding(
                    padding: const EdgeInsets.only(bottom: 18),
                    sliver: SliverToBoxAdapter(
                      child: AchievementHallCompletionFrame(
                        complete: journeyComplete,
                        child: !journeyComplete
                            ? completion
                            : DecoratedBox(
                                decoration: BoxDecoration(
                                  color: palette.sky.withValues(alpha: .82),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: completion,
                                ),
                              ),
                      ),
                    ),
                  ),
                  if (earned.isEmpty && locked.isEmpty)
                    SliverToBoxAdapter(
                      // A search or filter with no match says so (review P2),
                      // not "nothing collected".
                      child: Text(
                        strings.text(
                          query.isNotEmpty || _filter != 'all'
                              ? 'achievements.noResults'
                              : complete
                              ? 'achievements.emptyEarned'
                              : 'achievements.unknownEarned',
                        ),
                        style: TextStyle(color: secondary),
                      ),
                    ),
                  if (earned.isNotEmpty) rows('earned', earned, earnedTile),
                  if (locked.isNotEmpty) ...[
                    SliverPadding(
                      padding: EdgeInsets.only(bottom: gap),
                      sliver: SliverToBoxAdapter(child: lockedHeading),
                    ),
                    rows('locked', lockedDefinitions, lockedTile),
                  ],
                ],
              ),
            ),
          ],
        );
        if (!sidebar) {
          return AchievementHallDensityScope(density: density, child: scene);
        }
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            toolbar,
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: sidebarWidth + tokens.density.pagePadding,
                    child: Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: tokens.density.pagePadding,
                        top: 16,
                      ),
                      child: _categoryList(groups, selected),
                    ),
                  ),
                  const SizedBox(width: sidebarGap),
                  Expanded(child: scene),
                ],
              ),
            ),
          ],
        );
        return AchievementHallDensityScope(density: density, child: body);
      },
    );
  }
}

class _HallItem extends StatefulWidget {
  const _HallItem({
    required this.item,
    required this.objectWidth,
    required this.primary,
    required this.secondary,
    required this.lightBackground,

    required this.focus,
    required this.onInspect,
    super.key,
  });

  final AchievementPresentation item;
  final double objectWidth;
  final Color primary;
  final Color secondary;
  final bool lightBackground;

  final FocusNode focus;
  final VoidCallback onInspect;

  @override
  State<_HallItem> createState() => _HallItemState();
}

class _HallItemState extends State<_HallItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final definition = item.definition;
    final quality = achievementQuality(definition);
    final points = achievementEarnedPoints(definition, earned: item.earned);
    final date = item.collection.dateFor(definition.id);

    final density = AchievementHallDensity.of(context);
    final name = Text(
      item.name,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: widget.primary,
        fontSize: density.name,
        fontWeight: FontWeight.w600,
      ),
    );
    final dateLabel = Text(
      date == null ? '—' : achievementDate(context, date),
      textAlign: TextAlign.center,
      style: TextStyle(color: widget.secondary, fontSize: density.meta),
    );
    final reduceMotion = resolveStarBridgeInteraction(context).reduceMotion;
    final rarity =
        item.rarityTextFor() ??
        item.rarityStatusText ??
        item.strings.text('achievements.hallRarityUnavailable');

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TweenAnimationBuilder<double>(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        tween: Tween(end: _hovered ? 1.0 : 0.0),
        builder: (context, progress, child) => Transform.translate(
          offset: Offset(0, reduceMotion ? 0 : -2 * progress),
          transformHitTests: false,
          child: child,
        ),
        // D572: the shared row target (keyboard-only focus face), not a
        // Material TextButton; the object draws its own hover.
        child: StarBridgeActionRow(
          controlKey: Key('achievement-hall-item-${definition.id}'),
          focusNode: widget.focus,
          onActivate: (_, _) => widget.onInspect(),
          hoverFace: false,
          inheritContentStyle: true,
          // The frame colour and the bare number, in words.
          semanticLabel: [
            item.name,
            item.strings.text('achievements.earned'),
            achievementPointsText(item),
            ?dateLabel.data,
            rarity,
          ].join('. '),
          child: ExcludeSemantics(
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 4,
                vertical: density.tilePadding,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: widget.objectWidth,
                    child: AchievementHallPoints(points: points).overFrame(
                      AchievementHallObject(
                        highlighted: _hovered,
                        quality: quality,
                        lightBackground: widget.lightBackground,
                        art: AchievementArt.of(
                          item,
                          cornerRadius: 0,
                          size: math.max(
                            0.0,
                            widget.objectWidth -
                                2 * AchievementHallObject.borderWidth,
                          ),
                        ),
                      ),
                      AchievementHallPalette(light: widget.lightBackground),
                    ),
                  ),
                  const SizedBox(height: 6),
                  name,
                  SizedBox(height: density.oneLineMeta ? 1 : 4),
                  if (density.oneLineMeta)
                    // The rarity placeholder stays in the detail view.
                    Text(
                      [?dateLabel.data, ?item.rarityTextFor()].join(' · '),
                      textAlign: TextAlign.center,
                      style: dateLabel.style,
                    )
                  else ...[
                    SizedBox(width: widget.objectWidth, child: dateLabel),
                    Text(
                      rarity,
                      textAlign: TextAlign.center,
                      style: dateLabel.style,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
