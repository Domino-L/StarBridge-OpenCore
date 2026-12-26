import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/interaction/starbridge_compact_select.dart';
import '../../shared/visible_surface.dart';
import 'member_roster_reader.dart';
import 'member_filters.dart';
import 'member_filter_dialog.dart';
import 'member_batch_bar.dart';
import 'member_batch_controller.dart';
import 'management_member_copy.dart';
import 'management_member_row.dart';
import 'organization_holo.dart';
import 'organization_member_controls.dart';

/// The directory owns the active query and retained selection, never the
/// ordinary workspace's cursor. Page adapters can publish incremental cells.
abstract class ManagementDirectory<T> extends ChangeNotifier {
  MemberFacts Function(T)? describe;
  MemberRosterReader<T>? roster;
  // Keep the selection-time identity separate from updated display rows.
  final originals = <String, T>{};
  void syncSelection(Map<String, T> rows, {required bool complete}) {
    if (complete) {
      selected.retainAll(rows.keys);
      picked.removeWhere((ref, _) => !selected.contains(ref));
      originals.removeWhere((ref, _) => !selected.contains(ref));
    }
    for (final ref in selected) {
      final fresh = rows[ref];
      if (fresh != null) picked[ref] = fresh;
    }
  }

  final picked = <String, T>{};
  final batch = MemberBatchController();
  bool visible = true, needsPage = false;
  int displayVersion = 0;
  MemberFilters filters = MemberFilters();
  String? wholeSort;
  int matches = 0;
  bool get local => roster?.started == true;
  void rosterChanged() {
    if (!visible || closed || !local) return;
    project();
    notifyListeners();
  }

  void project() {
    final facts = describe!;
    final query = search.toLowerCase();
    final rows = roster!.items.values.where((m) {
      final value = facts(m);
      return value.name.toLowerCase().contains(query) && filters.matches(value);
    }).toList();
    if (wholeSort != null) {
      final data = {for (final m in rows) m: facts(m)};
      rows.sort((a, b) => data[a]!.compare(data[b]!, wholeSort!));
    }
    matches = rows.length;
    pages = math.max(1, (matches + size - 1) ~/ size);
    page = math.min(pages, page);
    final next = rows.skip((page - 1) * size).take(size).toList();
    if (!listEquals(members, next)) displayVersion++;
    members = next;
    syncSelection(roster!.items, complete: roster!.complete);
  }

  void startRoster() {
    if (!visible || closed || roster == null || local) return;
    if (loading) {
      generation++;
      reset();
    }
    loading = failed = false;
    page = 1;
    unawaited(roster!.start());
    rosterChanged();
  }

  void apply(MemberFilters value) {
    filters = value;
    page = 1;
    startRoster();
    rosterChanged();
  }

  void visibility(bool value) {
    visible = value;
    roster?.visibility(value);
    if (!value) batch.stop();
  }

  void invalidate() {
    leave();
    batch.clear();
    notifyListeners();
  }

  void leave() {
    visibility(false);
    generation++;
    displayVersion++;
    roster?.clear();
    filters = MemberFilters();
    wholeSort = null;
    originals.clear();
    selected.clear();
    picked.clear();
    members = [];
    reset();
    needsPage = true;
  }

  void deselect() {
    originals.clear();
    selected.clear();
    picked.clear();
    notifyListeners();
  }

  final selected = <String>{};
  List<T> members = [];
  int page = 1, size = 25, pages = 1, generation = 0;
  String search = '';
  bool loading = false, failed = false, closed = false;
  bool get available => true;
  Future<({List<T> members, int pages})> read(int epoch);
  void pageReady() {}
  void reset() {}
  Future<void> load({int? number, int? pageSize, String? query}) async {
    if (closed || !available) return;
    if (!visible) {
      needsPage = true;
      return;
    }

    if (query != null) search = query.trim();
    size = pageSize ?? size;
    page = number ?? (query != null || pageSize != null ? 1 : page);
    if (local) {
      rosterChanged();
      return;
    }
    final epoch = ++generation;
    displayVersion++;
    members = [];
    failed = false;
    loading = true;
    reset();
    notifyListeners();
    try {
      while (epoch == generation) {
        final result = await read(epoch);
        if (epoch != generation) return;
        if (!visible) {
          needsPage = true;
          return;
        }
        pages = math.max(1, result.pages);
        if (page > pages) {
          page = pages;
          continue;
        }
        members = result.members;
        if (describe != null) {
          syncSelection({
            for (final m in members) describe!(m).ref: m,
          }, complete: search.isEmpty && pages == 1);
        }
        pageReady();
        break;
      }
    } on Object {
      if (epoch == generation) {
        if (!visible) {
          needsPage = true;
        } else {
          failed = true;
        }
      }
    } finally {
      if (epoch == generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  void toggle(String ref) {
    if (!selected.remove(ref)) {
      selected.add(ref);
      if (describe != null) {
        originals[ref] = picked[ref] = members.firstWhere(
          (m) => describe!(m).ref == ref,
        );
      }
    } else {
      originals.remove(ref);
      picked.remove(ref);
    }
    notifyListeners();
  }

  @override
  void dispose() {
    leave();
    batch.dispose();
    picked.clear();
    closed = true;
    generation++;
    super.dispose();
  }
}

class ManagementMemberTable<T> extends StatefulWidget {
  const ManagementMemberTable({
    required this.directory,
    required this.namespace,
    required this.row,
    this.fleet = false,
    this.trailing,
    this.batchPlan,
    super.key,
  });
  final ManagementDirectory<T> directory;
  final String namespace;
  final bool fleet;
  final ManagementMember Function(BuildContext, T) row;
  final Widget? trailing;
  final MemberBatchPlan Function(Map<String, T>, bool)? batchPlan;
  @override
  State<ManagementMemberTable<T>> createState() => _TableState<T>();
}

class _TableState<T> extends State<ManagementMemberTable<T>>
    with VisibleSurface<ManagementMemberTable<T>> {
  MemberFilters? draft;
  MemberBatchPlan? plan;
  bool details = false,
      secondary = false,
      showBatch = false,
      selectedTab = true;
  ManagementDirectory<T> get directory => widget.directory;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final selected = TickerMode.valuesOf(context).enabled;
    if (!selected && selectedTab) {
      directory.leave();
      draft = null;
      details = false;
      plan = null;
      showBatch = false;
      sort = null;
    }
    selectedTab = selected;
  }

  void resume() {
    final d = directory;
    if (d.needsPage) {
      d.needsPage = false;
      setState(() => showBatch = d.batch.results.isNotEmpty);
      scheduleMicrotask(() {
        if (mounted && surfaceVisible && d.visible) d.load();
      });
    }
  }

  @override
  void surfaceVisibilityChanged(bool visible, bool initial) {
    final d = directory;
    if (!visible) {
      d.visibility(false);
      return;
    }
    scheduleMicrotask(() {
      if (!mounted || !surfaceVisible || !selectedTab || d.closed) return;
      if (!d.available) return;
      d.visibility(true);
      resume();
      if (d.local) d.rosterChanged();
    });
  }

  void openBatch(bool second) {
    if (!directory.visible || directory.batch.busy) return;
    setState(() {
      directory.batch.clear();
      secondary = second;
      plan = widget.batchPlan!({
        for (final ref in directory.picked.keys)
          ref: directory.originals[ref] ?? directory.picked[ref] as T,
      }, second);
      showBatch = true;
    });
  }

  void closeBatch() {
    final d = directory;
    final finished = d.batch.results.isNotEmpty;
    d.batch.clear();
    if (finished) d.deselect();
    setState(() {
      plan = null;
      showBatch = false;
    });
  }

  Widget controls({
    bool panel = false,
    Widget? actions,
    bool summary = false,
  }) => MemberFilterControls<T>(
    actions: actions,
    summary: summary,
    onSummary: (open) => setState(() => details = open),
    reader: directory.roster!,
    facts: directory.describe!,
    filters: directory.filters,
    fleet: widget.fleet,
    matches: directory.matches,
    draft: panel ? draft : null,
    change: (v) => setState(() => draft = v),
    apply: (v) {
      setState(() {
        draft = null;
        if (v.empty) details = false;
      });
      directory.apply(v);
    },
  );
  late final search = TextEditingController(text: widget.directory.search);
  String? sort;
  @override
  void dispose() {
    if (!directory.closed) directory.leave();
    search.dispose();
    super.dispose();
  }

  int compare(ManagementMember a, ManagementMember b) {
    int time(ManagementMember m) => m.online ? -1 : m.days ?? 31;
    String roles(ManagementMember m) => m.roles.map((e) => e.label).join(',');
    final result = switch (sort) {
      'last' => time(a).compareTo(time(b)),
      'roles' => roles(a).compareTo(roles(b)),
      _ => a.identity.name.toLowerCase().compareTo(
        b.identity.name.toLowerCase(),
      ),
    };
    return result != 0 ? result : a.ref.compareTo(b.ref);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.directory,
    builder: (context, _) {
      final d = widget.directory;
      String t(String key) => managementText(context, key);
      if (!d.available) {
        return StarBridgePageState.empty(title: t('unavailable'));
      }
      final rows = d.members.map((m) => widget.row(context, m)).toList();
      if (sort != null && d.wholeSort == null) rows.sort(compare);
      final ns = widget.namespace;
      final filters = d.roster != null && d.describe != null;
      final selecting = widget.batchPlan != null && d.selected.isNotEmpty;
      final trailing = selecting
          ? MemberBatchBar(
              count: d.selected.length,
              fleet: widget.fleet,
              open: openBatch,
              cancel: d.deselect,
            )
          : widget.trailing;
      return Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: showBatch || draft != null || details,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final narrow = MediaQuery.sizeOf(context).width < 1100;
                    final height = OrganizationHolo.of(context) ? 36.0 : 48.0;
                    // At least [height]: the field is taller at standard
                    // (touch) density and must not overflow a fixed box.
                    final searchBar = ConstrainedBox(
                      constraints: BoxConstraints(minHeight: height),
                      child: OrganizationMemberToolbar(
                        management: true,
                        namespace: ns,
                        outlined: true,
                        searchController: search,
                        searchHint: t('search'),
                        onSearch: (s) => d.load(query: s),
                      ),
                    );
                    final actions = Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 5,
                      children: [
                        if (filters)
                          toolbarButton(t('filter'), () {
                            d.startRoster();
                            setState(() => draft = d.filters.copy());
                          }),
                        if (filters)
                          toolbarButton(
                            t(d.wholeSort == null ? 'whole' : 'sort'),
                            () {
                              setState(() {
                                if (d.wholeSort == null) {
                                  d.wholeSort = sort ??= 'name';
                                  d.startRoster();
                                } else {
                                  d.wholeSort = null;
                                }
                                d.page = 1;
                                d.rosterChanged();
                              });
                            },
                          ),
                        StarBridgeCompactSelect<String>(
                          isDense: true,
                          placeholder: t(
                            d.wholeSort == null ? 'sort' : 'whole',
                          ),
                          style: Theme.of(context).textTheme.labelLarge,
                          identity: '$ns-sort',
                          semanticLabel: t(
                            d.wholeSort == null ? 'sort' : 'whole',
                          ),
                          options: [
                            for (final key in ['name', 'last', 'roles'])
                              StarBridgeSelectOption(value: key, label: t(key)),
                          ],
                          value: sort,
                          onSelected: (v, _) => setState(() {
                            sort = v;
                            if (d.wholeSort != null) {
                              d.wholeSort = v;
                              d.page = 1;
                              d.rosterChanged();
                            }
                          }),
                        ),
                        ?widget.trailing,
                      ],
                    );
                    final tools = selecting
                        ? trailing!
                        : filters
                        ? controls(actions: actions)
                        : actions;
                    if (narrow) {
                      return Column(
                        spacing: 4,
                        children: [
                          searchBar,
                          SizedBox(height: height, child: tools),
                        ],
                      );
                    }
                    return Row(
                      spacing: 6,
                      children: [
                        SizedBox(
                          width: math.min(
                            box.maxWidth,
                            selecting ? math.max(226, box.maxWidth - 246) : 226,
                          ),
                          child: searchBar,
                        ),
                        Expanded(
                          child: SizedBox(height: height, child: tools),
                        ),
                      ],
                    );
                  },
                ),
                Expanded(
                  child: d.loading
                      ? StarBridgePageState.loading(title: t('loading'))
                      : d.failed
                      ? StarBridgePageState.failed(
                          body: t('failed'),
                          actionLabel: t('retry'),
                          onAction: (_) =>
                              d.load(query: d.search, number: d.page),
                        )
                      : rows.isEmpty
                      ? StarBridgePageState.empty(
                          title: t(
                            d.local && !d.roster!.complete
                                ? 'loading'
                                : d.search.isEmpty && d.filters.empty
                                ? 'empty'
                                : 'noMatch',
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, box) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            primary: false,
                            child: SizedBox(
                              width: math.max(
                                box.maxWidth,
                                widget.fleet ? 640 : 520,
                              ),
                              child: Column(
                                children: [
                                  ManagementMemberRow(fleet: widget.fleet),
                                  Expanded(
                                    child: ListView.builder(
                                      primary: false,
                                      key: ValueKey((
                                        d.generation,
                                        d.page,
                                        d.size,
                                        d.search,
                                      )),
                                      itemExtent: 52,
                                      itemCount: rows.length,
                                      itemBuilder: (context, index) {
                                        final m = rows[index];
                                        return ManagementMemberRow(
                                          key: ValueKey(m.ref),
                                          fleet: widget.fleet,
                                          member: m,
                                          selected: d.selected.contains(m.ref),
                                          toggle: () => d.toggle(m.ref),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                ),
                OrganizationMemberPaginationBar(
                  management: true,
                  namespace: ns,
                  enabled: !d.loading && !d.failed,
                  pagination: OrganizationMemberPagination(
                    page: d.page,
                    totalPages: d.pages,
                    pageSize: d.size,
                    pageSizes: const [25, 50, 100],
                    onPageSize: (s) => d.load(pageSize: s),
                    onJump: (p) => d.load(number: p),
                    onNext: d.page < d.pages
                        ? () => d.load(number: d.page + 1)
                        : null,
                    onPrevious: d.page > 1
                        ? () => d.load(number: d.page - 1)
                        : null,
                  ),
                ),
              ],
            ),
          ),
          if (draft != null) controls(panel: true),
          if (details) controls(summary: true),
          if (showBatch)
            MemberBatchPanel(
              batch: d.batch,
              plan: plan,
              secondary: secondary,
              fleet: widget.fleet,
              close: closeBatch,
              active: () =>
                  mounted &&
                  surfaceVisible &&
                  selectedTab &&
                  d.visible &&
                  !d.closed,
            ),
        ],
      );
    },
  );
}
