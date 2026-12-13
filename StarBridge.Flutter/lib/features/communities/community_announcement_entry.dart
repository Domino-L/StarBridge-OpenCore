import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/visible_surface.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_announcement_details.dart';
import 'community_announcements_controller.dart';
import 'community_announcements_copy.dart';
import 'community_announcements_dialog.dart';
import 'community_announcements_port.dart';
import 'community_announcements_refresh.dart';

class CommunityAnnouncementEntry extends StatefulWidget {
  const CommunityAnnouncementEntry({
    required this.port,
    required this.targetRef,
    this.onChanged,
    this.expanded = false,
    this.embedded = false,
    this.controller,
    this.activityBuilder,
    super.key,
  });
  final CommunityAnnouncementsPort port;
  final String targetRef;
  final Future<void> Function()? onChanged;
  final bool expanded;
  final bool embedded;
  final CommunityAnnouncementsController? controller;
  final Widget Function(
    BuildContext,
    CommunityAnnouncementsController,
    VoidCallback?,
    VoidCallback?,
    VoidCallback?,
  )?
  activityBuilder;
  @override
  State<CommunityAnnouncementEntry> createState() =>
      CommunityAnnouncementEntryState();
}

class CommunityAnnouncementEntryState extends State<CommunityAnnouncementEntry>
    with
        VisibleSurface<CommunityAnnouncementEntry>,
        CommunityAnnouncementsRefresh<CommunityAnnouncementEntry> {
  late CommunityAnnouncementsController model;
  StarBridgeDialogRoute<void>? _route;
  void _retireInactiveRoute() {
    if (!model.active) retireStarBridgeDialog(_route);
  }

  final _editorKey = GlobalKey<CommunityAnnouncementsDialogState>();
  Future<bool> confirmLeave() async =>
      await _editorKey.currentState?.confirmLeave() ?? true;
  @override
  CommunityAnnouncementsController get announcementModel => model;
  @override
  void initState() {
    super.initState();
    _start();
  }

  Timer? _deferredEnter;

  /// Each start supersedes the read an earlier start scheduled for this frame.
  int _startSerial = 0;

  void _start() {
    final serial = ++_startSerial;
    model =
        widget.controller ??
        CommunityAnnouncementsController(widget.port, widget.targetRef);
    model.addListener(_retireInactiveRoute);
    _deferredEnter?.cancel();
    _deferredEnter = null;
    // A shared controller that already shows a page is re-entered after the
    // screen switch has played, so the switch never rebuilds the workspace
    // mid-animation (loading line 2026-10-29: 切到上屏卡顿).
    if (widget.controller != null && model.page != null) {
      _deferredEnter = Timer(enterDelay, () {
        _deferredEnter = null;
        if (mounted && identical(model, widget.controller)) {
          unawaited(model.enter());
        }
      });
    } else if (widget.controller != null) {
      // A shared controller may already have other listeners on screen (the
      // activity page and the old summary), so it starts reading after this
      // frame instead of notifying them while they are being built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            serial == _startSerial &&
            identical(model, widget.controller)) {
          unawaited(model.enter());
        }
      });
    } else {
      unawaited(model.enter());
    }
  }

  /// Longer than the screen switch (520 ms).
  static const enterDelay = Duration(milliseconds: 700);

  @override
  void didUpdateWidget(covariant CommunityAnnouncementEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port ||
        oldWidget.targetRef != widget.targetRef ||
        oldWidget.controller != widget.controller) {
      final previous = model;
      previous.removeListener(_retireInactiveRoute);
      retireStarBridgeDialog(_route);
      if (oldWidget.controller == null) scheduleMicrotask(previous.dispose);
      _start();
    }
  }

  @override
  void dispose() {
    _deferredEnter?.cancel();
    final previous = model;
    previous.removeListener(_retireInactiveRoute);
    retireStarBridgeDialog(_route);
    if (widget.controller == null) scheduleMicrotask(previous.dispose);
    super.dispose();
  }

  Future<void> _open({bool create = false, bool detail = false}) async {
    final current = model;
    if (_route != null || !current.active) return;
    StarBridgeDialogRoute<void>? opened;
    await showStarBridgeDialog<void>(
      context,
      barrierDismissible: false,
      builder: (_) => CommunityAnnouncementsDialog(
        model: current,
        startCreating: create,
        initialSelection: detail ? current.page?.current : null,
      ),
      onRouteCreated: (route) => _route = opened = route,
    );
    if (identical(_route, opened)) _route = null;
    if (mounted &&
        current == model &&
        current.active &&
        current.success != null) {
      await widget.onChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: model,
    builder: (context, _) {
      if (widget.embedded) {
        return CommunityAnnouncementsDialog(
          key: _editorKey,
          model: model,
          embedded: true,
        );
      }
      if (widget.activityBuilder case final activity?) {
        return activity(
          context,
          model,
          model.active ? () => _open() : null,
          model.active ? () => _open(detail: true) : null,
          model.active && model.showManagementActions
              ? () => _open(create: true)
              : null,
        );
      }
      if (widget.expanded) {
        String t(String key) => communityAnnouncementText(context, key);
        final current = model.page?.current;
        return Column(
          key: const ValueKey('community-announcement-expanded'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('current'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (model.showManagementActions) ...[
                  StarBridgeActionButton(
                    controlKey: const ValueKey(
                      'community-announcement-create-entry',
                    ),
                    kind: StarBridgeActionKind.primary,
                    onActivate: model.active
                        ? (_) => _open(create: true)
                        : null,
                    child: Text(t('create')),
                  ),
                  const SizedBox(width: 8),
                ],
                StarBridgeActionButton(
                  controlKey: const ValueKey(
                    'community-announcement-history-entry',
                  ),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: model.active ? (_) => _open() : null,
                  child: Text(t('history')),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (model.error != null)
              CommunityAnnouncementReadFeedback(model: model),
            if (current != null)
              CommunityAnnouncementDetails(
                key: ValueKey('inline-announcement:${current.announcementRef}'),
                model: model,
                entry: current,
              )
            else if (model.error == null)
              Text(t(model.showProgress ? 'loading' : 'empty')),
          ],
        );
      }
      final title =
          model.page?.current?.title ??
          communityAnnouncementText(
            context,
            model.showProgress ? 'loading' : model.error ?? 'empty',
          );
      return StarBridgeActionButton(
        controlKey: const ValueKey('community-announcement-entry'),
        onActivate: model.active ? (_) => _open() : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const StandardIcon(StandardIconSemantic.campaign),
            const SizedBox(width: 8),
            Flexible(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${communityAnnouncementText(context, 'current')} · $title',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Shared by the announcement entry and the activity stage.
class CommunityAnnouncementReadFeedback extends StatelessWidget {
  const CommunityAnnouncementReadFeedback({required this.model, super.key});

  final CommunityAnnouncementsController model;

  @override
  Widget build(BuildContext context) {
    String t(String key) => communityAnnouncementText(context, key);
    final error = model.error;
    final style = Theme.of(context).textTheme.titleMedium ?? const TextStyle();
    if (error == null) return Text(t('loading'), style: style);
    return Column(
      key: const Key('activity-announcement-read-error'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          t(error),
          style: style.copyWith(color: context.tokens.colors.warning),
        ),
        if (model.active)
          Align(
            alignment: Alignment.centerLeft,
            child: StarBridgeActionButton(
              controlKey: const Key('announcement-entry-refresh'),
              kind: StarBridgeActionKind.quiet,
              onActivate: model.loading ? null : (_) => model.refresh(),
              child: Text(t('refresh')),
            ),
          ),
      ],
    );
  }
}
