import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../shared/visible_surface.dart';

import 'dart:async';

import 'community_visible_refresh.dart';

import 'package:flutter/material.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';

import '../party_rooms/room_display.dart' show roomDate;
import '../common/social_read_activity.dart';
import '../common/organization_audit_log.dart';
import 'community_logs_controller.dart';
import 'community_logs_copy.dart';
import 'community_logs_port.dart';
import 'community_editor_surface.dart';

class CommunityLogsDialog extends StatefulWidget {
  const CommunityLogsDialog({
    super.key,
    required this.port,
    required this.targetRef,
    this.contextInvalidations,
    this.embedded = false,
  });
  final CommunityLogsPort port;
  final String targetRef;
  final Stream<void>? contextInvalidations;
  final bool embedded;
  @override
  State<CommunityLogsDialog> createState() => CommunityLogsDialogState();
}

class CommunityLogsDialogState extends State<CommunityLogsDialog>
    with
        VisibleSurface<CommunityLogsDialog>,
        CommunityVisibleRefresh<CommunityLogsDialog> {
  StarBridgeActionKind get _secondaryKind => StarBridgeActionKind.secondary;
  bool _opened = false;
  // A deferred initial or post-delete read already covers this resume.
  @override
  bool get communityCatchUpOnShow => !model.loading;

  @override
  void communityVisibilityChanged(bool visible, bool initial) {
    if (visible && (!_opened || model.refreshPending)) {
      _opened = true;
      unawaited(model.load());
    }
  }

  @override
  Future<void> refreshVisibleCommunity() => model.snapshot == null
      ? Future<void>.value()
      : model.load(offset: model.snapshot!.offset, quiet: true);
  Future<bool> confirmLeave() async => !model.submitting;
  late final model = CommunityLogsController(widget.port, widget.targetRef);
  final search = TextEditingController();
  StreamSubscription<void>? _contextSubscription;
  late final SocialReadActivityBinding _reading, _deleting;
  String t(String key) => communityLogsText(context, key);
  @override
  void initState() {
    super.initState();
    _reading = SocialReadActivityBinding(
      model,
      () => model.loading && model.snapshot == null,
      initialRead: true,
      phaseIdentity: () => model.readEpoch,
    );
    _deleting = SocialReadActivityBinding(
      model,
      () => model.submitting,
      initialRead: false,
    );
    model.addListener(_changed);
    _contextSubscription = widget.contextInvalidations?.listen(
      (_) => model.invalidate(),
    );
    model.isVisible = () => surfaceVisible;
  }

  void _changed() {
    if (model.invalidated) search.clear();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _reading.dispose();
    _deleting.dispose();
    unawaited(_contextSubscription?.cancel());
    model.removeListener(_changed);
    model.dispose();
    search.dispose();
    super.dispose();
  }

  String _time(CommunityLogEntry row) {
    final start = row.timestamp, end = row.endTimestamp;
    if (start == null && end == null) return t('unknownTime');
    if (start == null) {
      return '${t('unknownTime')} – ${roomDate(context, end!)}';
    }
    if (end == null || start.isAtSameMomentAs(end)) {
      return roomDate(context, start);
    }
    return '${roomDate(context, start)} – ${roomDate(context, end)}';
  }

  OrganizationAuditEntry _record(CommunityLogEntry row) =>
      OrganizationAuditEntry(
        key: ValueKey('log-${row.logRef}'),
        at: row.timestamp,
        action: row.title,
        detail: row.detail,
        interval: row.endTimestamp != null && row.endTimestamp != row.timestamp
            ? _time(row)
            : null,
        repeat: row.occurrenceCount > 1
            ? t('repeated').replaceAll('{count}', '${row.occurrenceCount}')
            : null,
        trailing: model.canDelete
            ? StarBridgeActionButton(
                controlKey: ValueKey('log-delete-${row.logRef}'),
                kind: _secondaryKind,
                tone: ActionTone.danger,
                onActivate: (_) => model.selectForDeletion(row),
                child: Text(t('delete')),
              )
            : null,
      );

  Widget _confirmation(CommunityLogEntry row) => Container(
    key: ValueKey('log-${row.logRef}'),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: context.tokens.surfaces.raised.fill,
      border: Border.all(color: context.tokens.colors.danger),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              _time(row),
              style: TextStyle(color: context.tokens.colors.textSecondary),
            ),
            if (row.occurrenceCount > 1)
              Text(
                t('repeated').replaceAll('{count}', '${row.occurrenceCount}'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(row.title, style: Theme.of(context).textTheme.titleMedium),
        if (row.detail.isNotEmpty) ...[
          const SizedBox(height: 6),
          SelectableText(
            row.detail,
            contextMenuBuilder: starBridgeTextContextMenu,
          ),
        ],
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final page = model.snapshot, selected = model.pendingDeletion;
    final activity = model.submitting ? _deleting : _reading;
    return PopScope(
      canPop: !model.submitting,
      child: CommunityEditorAlertSurface(
        embedded: widget.embedded,
        edgeScroll: true,
        title: widget.embedded && selected == null
            ? null
            : Text(t(selected == null ? 'title' : 'confirm')),
        content: SizedBox(
          // 820 of text plus the end padding the lists now carry.
          width: widget.embedded ? null : 820 + StarBridgeEdgeScroll.dialogEnd,
          height: widget.embedded
              ? null
              : (MediaQuery.sizeOf(context).height * .68).clamp(240, 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: StarBridgeEdgeScroll.insetChildren([
              if ((model.loading && model.snapshot == null) || model.submitting)
                KeyedSubtree(
                  key: ValueKey((model.submitting, activity.revision)),
                  child: SocialReadActivity(
                    key: ValueKey(
                      model.submitting
                          ? 'logs-delete-activity'
                          : 'logs-read-activity',
                    ),
                    source: activity.source,
                    opening: activity.opening,
                    label: t(
                      model.submitting ? 'activityDeleting' : 'activityReading',
                    ),
                    height: 4,
                  ),
                )
              else
                const SizedBox(height: 4),
              if (selected != null) ...[
                Expanded(
                  child: Builder(
                    builder: (context) => SingleChildScrollView(
                      padding: StarBridgeEdgeScroll.padding(context),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _confirmation(selected),
                          const SizedBox(height: 16),
                          Text(t('consequence')),
                        ],
                      ),
                    ),
                  ),
                ),
              ] else ...[
                if (!widget.embedded && !model.invalidated)
                  Text(
                    page?.name ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                if (model.lastOutcome == 'accepted')
                  Text(
                    t('deleted'),
                    style: TextStyle(color: context.tokens.colors.success),
                  ),
                Expanded(
                  child: Builder(
                    builder: (context) => OrganizationAuditLog(
                      bounded: true,
                      padding: StarBridgeEdgeScroll.padding(context),
                      entries: model.visibleEntries.map(_record).toList(),
                      types: {
                        if (!model.invalidated)
                          for (final type in communityLogFilters) type: t(type),
                      },
                      type: model.type,
                      query: model.query,
                      search: search,
                      loading: model.loading,
                      onFilter: (type, query) =>
                          unawaited(model.load(filter: type, search: query)),
                      count: page == null || page.matchedCount == 0
                          ? null
                          : t('page')
                                .replaceAll('{start}', '1')
                                .replaceAll(
                                  '{end}',
                                  '${model.visibleEntries.length}',
                                )
                                .replaceAll('{total}', '${page.matchedCount}'),
                      error: model.error == null ? null : t(model.error!),
                      onRetry: model.invalidated ? null : () => model.load(),
                      onMore: page?.next == null
                          ? null
                          : () => model.load(offset: page!.next!, append: true),
                    ),
                  ),
                ),
              ],
            ]),
          ),
        ),
        actions: [
          if (selected != null) ...[
            StarBridgeActionButton(
              controlKey: const Key('log-keep'),
              kind: StarBridgeActionKind.secondary,
              onActivate: model.submitting
                  ? null
                  : (_) => model.cancelDeletion(),
              child: Text(t('keep')),
            ),
            StarBridgeActionButton(
              controlKey: const Key('log-confirm-delete'),
              kind: StarBridgeActionKind.primary,
              tone: ActionTone.danger,
              onActivate: model.submitting
                  ? null
                  : (_) => model.confirmDeletion(),
              child: Text(t('delete')),
            ),
          ] else ...[
            if (!model.invalidated)
              StarBridgeActionButton(
                controlKey: const Key('log-reload'),
                kind: _secondaryKind,
                onActivate: model.loading ? null : (_) => model.load(),
                child: Text(t('reload')),
              ),
            if (!widget.embedded)
              StarBridgeActionButton(
                controlKey: const Key('log-close'),
                kind: StarBridgeActionKind.secondary,
                onActivate: (source) =>
                    dismissStarBridgeDialog(context, source: source),
                child: Text(t('close')),
              ),
          ],
        ],
      ),
    );
  }
}
