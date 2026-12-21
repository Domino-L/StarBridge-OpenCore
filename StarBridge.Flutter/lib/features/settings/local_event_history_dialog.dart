import 'package:flutter/material.dart' hide LocalHistoryEntry;
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_pagination_bar.dart';
import '../common/organization_member_copy.dart';
import '../game_log/contract_records.dart';
import '../notifications/notification_time.dart';
import 'local_event_presentation.dart';
import 'bridge_local_event_history.dart';
import 'local_event_history.dart';
import 'local_event_history_copy.dart';
import 'local_event_export.dart';
import 'local_event_export_action.dart';
import 'local_event_clear.dart';
import 'local_event_clear_action.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';

Future<void> showLocalEventHistory(
  BuildContext context, {
  BridgeClientSession? session,
  bool available = false,
  bool exportAvailable = false,
  bool clearAvailable = false,
}) async {
  final controller = LocalHistoryController(
    session == null || !available
        ? const LocalHistoryUnavailable()
        : BridgeLocalEventHistory(session),
  );
  final export = session != null && available && exportAvailable
      ? BridgeLocalEventExport(session)
      : null;
  final clear = session != null && available && clearAvailable
      ? BridgeLocalEventClear(session)
      : null;
  try {
    await showStarBridgeDialog<void>(
      context,
      builder: (_) => LocalEventHistoryDialog(
        controller: controller,
        exportPort: export,
        clearPort: clear,
      ),
    );
  } finally {
    controller.dispose();
    export?.cancel();
    clear?.cancel();
  }
}

class LocalEventHistoryDialog extends StatefulWidget {
  const LocalEventHistoryDialog({
    required this.controller,
    this.exportPort,
    this.clearPort,
    this.embedded = false,
    this.inGroup = false,
    this.contractRecords = const [],
    super.key,
  }) : assert(!inGroup || embedded);
  final LocalHistoryController controller;
  final LocalEventExportPort? exportPort;
  final LocalEventClearPort? clearPort;
  final bool embedded;
  final bool inGroup;
  final List<ContractLogRecord> contractRecords;
  @override
  State<LocalEventHistoryDialog> createState() =>
      _LocalEventHistoryDialogState();
}

class _LocalEventHistoryDialogState extends State<LocalEventHistoryDialog> {
  int _lease = 0, _completed = 0;
  bool _reading = false;
  InteractionSource _source = InteractionSource.programmatic;

  void _attach() {
    _reading = widget.controller.value.busy;
    widget.controller.addListener(_changed);
    widget.controller.refresh();
    if (widget.embedded) widget.controller.startWatching();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      final busy = widget.controller.value.busy;
      if (_reading && !busy) _completed++;
      _reading = busy;
    });
  }

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(LocalEventHistoryDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      _lease++;
      _completed = 0;
      _source = InteractionSource.programmatic;
      _attach();
    } else if (!oldWidget.embedded && widget.embedded) {
      widget.controller.startWatching();
    }
  }

  @override
  void dispose() {
    _lease++;
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  Future<void> _operate(
    InteractionSource source,
    LocalHistoryController owner,
    int lease,
    Future<void> Function() command,
  ) async {
    if (!mounted ||
        lease != _lease ||
        !identical(owner, widget.controller) ||
        owner.value.busy) {
      return;
    }
    setState(() => _source = source);
    await runStarBridgeActivation(source, command);
  }

  @override
  Widget build(BuildContext context) => StarBridgeInteractionRegion(
    child: Builder(
      builder: (context) => ValueListenableBuilder<LocalHistoryView>(
        valueListenable: widget.controller,
        builder: (context, value, _) {
          String t(String key) => localHistoryText(context, key);
          final tokens = context.tokens, page = value.page;
          final c = widget.controller, lease = _lease;
          final data = InteractionScope.of(context);
          final effective = data.copyWith(
            reduceMotion:
                data.reduceMotion ||
                resolveStarBridgeInitialReadSource(context, _source) ==
                    InteractionSource.keyboard,
          );
          final rows = page?.entries ?? const <LocalHistoryEntry>[];
          final grouped = collapseEventRows(rows);
          // The end padding moves into the list so its scrollbar sits on the
          // surface edge; everything else keeps it.
          final inset = widget.inGroup ? 0.0 : tokens.density.panelPadding;
          final actions = <Widget>[
            if (widget.exportPort case final port?)
              LocalEventExportAction(
                port: port,
                enabled:
                    !value.busy &&
                    value.failure == null &&
                    page != null &&
                    page.state != 'unavailable' &&
                    page.totalCount > 0,
              )
            else
              StarBridgeTooltip(
                message: t('notAvailable'),
                consumeEscape: false,
                child: StarBridgeActionButton(
                  controlKey: const Key('history-export'),
                  onActivate: null,
                  child: Text(t('export')),
                ),
              ),
            if (widget.clearPort case final port?)
              LocalEventClearAction(
                port: port,
                refresh: c.refresh,
                enabled:
                    !value.busy &&
                    page != null &&
                    page.state != 'unavailable' &&
                    page.totalCount > 0,
              )
            else
              StarBridgeTooltip(
                message: t('notAvailable'),
                consumeEscape: false,
                child: StarBridgeActionButton(
                  controlKey: const Key('history-clear'),
                  kind: StarBridgeActionKind.secondary,
                  tone: ActionTone.danger,
                  onActivate: null,
                  child: Text(t('clear')),
                ),
              ),
          ];
          final footer = Wrap(
            alignment: widget.inGroup
                ? WrapAlignment.spaceBetween
                : WrapAlignment.end,
            runSpacing: tokens.space.sm,
            spacing: tokens.space.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.inGroup)
                Wrap(
                  spacing: tokens.space.sm,
                  runSpacing: tokens.space.sm,
                  children: actions,
                ),
              Wrap(
                spacing: tokens.space.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (page != null &&
                      page.state != 'unavailable' &&
                      page.filteredCount > 0)
                    Text(
                      '${page.offset + 1}–${page.offset + rows.length} / ${page.filteredCount}',
                      key: const Key('history-range'),
                    ),
                  StarBridgePaginationBar(
                    namespace: 'history',
                    labels: StarBridgePaginationLabels(
                      first: memberBoardText(context, 'first'),
                      previous: memberBoardText(context, 'previous'),
                      next: memberBoardText(context, 'next'),
                      page: memberBoardText(context, 'page'),
                      pageOf: memberBoardText(context, 'pages'),
                      pageNumber: memberBoardText(context, 'pageNumber'),
                      jump: memberBoardText(context, 'jump'),
                      pageSize: memberBoardText(context, 'pageSize'),
                    ),
                    page: page == null
                        ? null
                        : page.offset ~/ page.pageSize + 1,
                    totalPages: page == null
                        ? null
                        : (page.filteredCount / page.pageSize).ceil().clamp(
                            1,
                            3000,
                          ),
                    enabled: !value.busy && page != null,
                    onPrevious: page == null || page.offset == 0
                        ? null
                        : () => _operate(
                            StarBridgeActivationOrigin.sourceOf(context),
                            c,
                            lease,
                            c.previous,
                          ),
                    onNext: page == null || !page.hasMore
                        ? null
                        : () => _operate(
                            StarBridgeActivationOrigin.sourceOf(context),
                            c,
                            lease,
                            c.next,
                          ),
                  ),
                ],
              ),
              if (!widget.embedded)
                StarBridgeActionButton(
                  controlKey: const Key('history-close'),
                  kind: StarBridgeActionKind.secondary,
                  onActivate: (source) {
                    if (!mounted ||
                        lease != _lease ||
                        !identical(c, widget.controller) ||
                        ModalRoute.of(context)?.isCurrent != true) {
                      return;
                    }
                    dismissStarBridgeDialog(context, source: source);
                  },
                  child: Text(t('close')),
                ),
            ],
          );
          final body = SizedBox(
            width: 920 + inset,
            // Embedded in the settings page, which scrolls itself: show
            // every row of the page instead of a nested scroll box (D798
            // review: no half-cut row at the bottom).
            height: widget.embedded ? null : 690,
            child: StarBridgeEdgeScroll(
              end: inset,
              child: Stack(
                children: [
                  Column(
                    mainAxisSize: widget.embedded
                        ? MainAxisSize.min
                        : MainAxisSize.max,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...StarBridgeEdgeScroll.insetChildren([
                        if (!widget.inGroup) ...[
                          Text(
                            t('title'),
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          Text(
                            t('scope'),
                            style: TextStyle(
                              color: tokens.colors.textSecondary,
                            ),
                          ),
                          SizedBox(height: tokens.space.md),
                        ] else if (currentContractSummary(
                              rows,
                              widget.contractRecords,
                            )
                            case final title?)
                          Padding(
                            padding: EdgeInsets.only(bottom: tokens.space.sm),
                            child: Text(
                              t('pendingContract').replaceFirst(
                                '{title}',
                                eventDisplayText(
                                  title,
                                  Localizations.localeOf(context),
                                ),
                              ),
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                          ),
                        LayoutBuilder(
                          builder: (context, constraints) => Wrap(
                            spacing: tokens.space.sm,
                            runSpacing: tokens.space.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (widget.inGroup &&
                                  Localizations.localeOf(context)
                                          .languageCode ==
                                      'zh' &&
                                  MediaQuery.textScalerOf(context).scale(14) <=
                                      14 &&
                                  constraints.maxWidth >= 680)
                                StarBridgeSegmentedControl<String>(
                                  key: const Key('history-category'),
                                  controlKey: const Key(
                                    'history-category-control',
                                  ),
                                  segments: [
                                    for (final category in localEventCategories)
                                      StarBridgeSegment(
                                        value: category,
                                        label: t(category),
                                      ),
                                  ],
                                  value: value.category,
                                  onActivate: value.busy
                                      ? null
                                      : (category, source) => _operate(
                                          source,
                                          c,
                                          lease,
                                          () => c.select(category),
                                        ),
                                )
                              else
                                SizedBox(
                                  width: 180,
                                  child: StarBridgeSelectFormField<String>(
                                    identity: ('history-category', c, lease),
                                    controlKey: const Key(
                                      'history-category-control',
                                    ),
                                    key: const Key('history-category'),
                                    initialValue: value.category,
                                    isExpanded: true,
                                    decoration: InputDecoration(
                                      labelText: t('category'),
                                    ),
                                    items: [
                                      for (final category
                                          in localEventCategories)
                                        DropdownMenuItem(
                                          value: category,
                                          child: Text(t(category)),
                                        ),
                                    ],
                                    onChanged: value.busy
                                        ? null
                                        : (category) {
                                            if (category != null &&
                                                category != c.value.category) {
                                              _operate(
                                                StarBridgeActivationOrigin.sourceOf(
                                                  context,
                                                ),
                                                c,
                                                lease,
                                                () => c.select(category),
                                              );
                                            }
                                          },
                                  ),
                                ),
                              StarBridgeActionButton(
                                controlKey: const Key('history-refresh'),
                                onActivate: value.busy
                                    ? null
                                    : (source) =>
                                          _operate(source, c, lease, c.refresh),
                                child: Text(t('refresh')),
                              ),
                              if (!widget.inGroup) ...actions,
                            ],
                          ),
                        ),
                        SizedBox(height: tokens.space.sm),
                        if (page != null && page.unavailableSources.isNotEmpty)
                          Text(
                            t(
                              page.unavailableSources.length == 2
                                  ? 'allSourcesUnavailable'
                                  : '${page.unavailableSources.single}Unavailable',
                            ),
                            key: const Key('history-unavailable-sources'),
                            style: TextStyle(color: tokens.colors.warning),
                          ),
                        if (page?.state == 'recovered')
                          Text(
                            t('recovered'),
                            key: const Key('history-backup'),
                            style: TextStyle(color: tokens.colors.warning),
                          ),
                        if (value.changed)
                          Text(t('changed'), key: const Key('history-changed')),
                        if (value.hasUpdates)
                          StarBridgeActionButton(
                            controlKey: const Key('history-new-events'),
                            kind: StarBridgeActionKind.secondary,
                            onActivate: value.busy
                                ? null
                                : (source) =>
                                      _operate(source, c, lease, c.refresh),
                            child: Text(t('newEvents')),
                          ),
                        if (page != null && value.busy)
                          InteractionScope(
                            data: effective,
                            child: SuiteBusyLabel(t('loading')),
                          ),
                        if (page != null && value.failure != null)
                          Text(
                            t('stale'),
                            style: TextStyle(color: tokens.colors.warning),
                          ),
                        _listArea(
                          embedded: widget.embedded,
                          child: value.busy && page == null
                              ? Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      InteractionScope(
                                        data: effective,
                                        child: SuiteBusyLabel(t('loading')),
                                      ),
                                    ],
                                  ),
                                )
                              : (value.failure != null && page == null) ||
                                    page?.state == 'unavailable'
                              ? Center(
                                  child: Text(
                                    t(
                                      page?.state == 'unavailable'
                                          ? 'unavailable'
                                          : 'readFailed',
                                    ),
                                    key: const Key('history-failure'),
                                  ),
                                )
                              : rows.isEmpty
                              ? Center(
                                  child: Text(
                                    t(
                                      page != null && page.totalCount == 0
                                          ? page.unavailableSources.isNotEmpty
                                                ? 'unavailableEmpty'
                                                : 'empty'
                                          : 'filteredEmpty',
                                    ),
                                    key: const Key('history-empty'),
                                  ),
                                )
                              : Builder(
                                  builder: (context) => ListView.separated(
                                    key: ValueKey(
                                      'history-list-${value.category}-${page?.offset}',
                                    ),
                                    padding: widget.embedded
                                        ? EdgeInsets.zero
                                        : StarBridgeEdgeScroll.padding(context),
                                    shrinkWrap: widget.embedded,
                                    physics: widget.embedded
                                        ? const NeverScrollableScrollPhysics()
                                        : null,
                                    itemCount: grouped.length,
                                    separatorBuilder: (_, _) =>
                                        const Divider(height: 1),
                                    itemBuilder: (context, index) =>
                                        _HistoryRow(
                                          entry: grouped[index].$1,
                                          count: grouped[index].$2,
                                          records: widget.contractRecords,
                                        ),
                                  ),
                                ),
                        ),
                        if (widget.inGroup) SizedBox(height: tokens.space.sm),
                      ]),
                      // Keep the action state mounted as status lines appear
                      // and disappear during a refresh or confirmed clear.
                      KeyedSubtree(
                        key: const Key('history-footer'),
                        child: StarBridgeEdgeScroll.inset(child: footer),
                      ),
                    ],
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ExcludeSemantics(
                        child: InteractionScope(
                          data: effective,
                          child: SuiteBusyFrame(
                            key: ValueKey(lease),
                            busy: value.busy,
                            doneToken: _completed,
                            doneOutcome:
                                value.failure != null ||
                                    page?.state == 'unavailable'
                                ? TaskOutcome.failure
                                : TaskOutcome.success,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
          if (widget.inGroup) return body;
          final content = StarBridgeSurface(
            role: widget.embedded ? SurfaceRole.panel : SurfaceRole.floating,
            padding: EdgeInsetsDirectional.fromSTEB(inset, inset, 0, inset),
            child: body,
          );
          return widget.embedded
              ? content
              : Dialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 24,
                  ),
                  child: content,
                );
        },
      ),
    ),
  );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.entry,
    required this.count,
    required this.records,
  });
  final LocalHistoryEntry entry;
  final int count;
  final List<ContractLogRecord> records;
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final color = localEventCategoryColor(tokens, entry.category);
    final locale = Localizations.localeOf(context);
    final time = eventTimeText(locale, entry.at, DateTime.now());
    final title = eventDisplayText(entry.title, locale);
    final extra = contractEventDetail(entry, records, AppStrings.of(context));
    final detail = eventDisplayText(
      [entry.detail, extra].where((s) => s.isNotEmpty).join(' · '),
      locale,
    );
    final tooltip = [
      entry.title,
      entry.detail,
      extra,
    ].where((s) => s.isNotEmpty).join('\n');
    return Container(
      key: ValueKey('history-entry-${entry.id}'),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
        color: color.withValues(alpha: .035),
      ),
      padding: EdgeInsets.all(tokens.space.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: tokens.space.md,
            children: [
              Text(time, style: TextStyle(color: tokens.colors.textSecondary)),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: tokens.space.sm,
                  vertical: tokens.space.xxs,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: .12),
                  borderRadius: tokens.shape.small,
                ),
                child: Text(
                  localHistoryText(context, entry.category),
                  style: Theme.of(context).textTheme.labelSmall
                      ?.copyWith(color: color),
                ),
              ),
            ],
          ),
          StarBridgeTooltip(
            message: tooltip,
            child: SelectableText(
              count > 1 ? '$title ×$count' : title,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: tokens.colors.textPrimary,
              ),
              contextMenuBuilder: starBridgeTextContextMenu,
            ),
          ),
          if (detail.isNotEmpty)
            StarBridgeTooltip(
              message: tooltip,
              child: SelectableText(
                detail,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.colors.textSecondary),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
        ],
      ),
    );
  }
}

/// The dialog keeps a fixed-height scrolling list; embedded, the list takes
/// its natural height and the host page scrolls.
Widget _listArea({required bool embedded, required Widget child}) => embedded
    ? Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 120),
          child: child,
        ),
      )
    : Expanded(child: child);
