import '../../shared/relay_services.dart';
import '../../shared/visible_surface.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../shared/navigation_open_width.dart';
import '../../app/localization/app_strings.dart';
import '../../shared/diagnostics/loading_read_scope.dart';
import 'community_activity_port.dart';
import 'community_recent_opens.dart';
import 'community_workspace_port.dart';
import 'community_workspace_reads.dart';
import 'community_shortcut_menu.dart';
import 'community_shortcut_row.dart';
import 'community_shortcuts_all_row.dart';
import 'community_sidebar_status.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';

import '../common/social_read_activity.dart';
import 'communities_module.dart';

import 'community_visible_refresh.dart';

/// Number of ranked organizations shown before the active-row exception.
const communityShortcutsShown = 5;

class CommunityShortcuts extends StatefulWidget {
  const CommunityShortcuts({
    required this.module,
    required this.iconOnly,
    required this.selected,
    required this.activate,
    this.showPresence = true,
    this.notificationSettings = false,
    super.key,
  });
  final CommunitiesModule module;
  final bool iconOnly, selected, showPresence;

  /// Whether the organization settings here include a notifications page
  /// (the main window with notification sources; never the game menu).
  final bool notificationSettings;
  final Future<bool> Function() activate;
  @override
  State<CommunityShortcuts> createState() => _CommunityShortcutsState();
}

/// Fallback reconciliation for missed organization chat activity events.
abstract final class CommunityShortcutsReconcile {
  /// A failed read is retried at this pace, as WPF's chat list was.
  static const interval = Duration(seconds: 10);

  /// Each read of each joined organization reaches the partner about six times
  /// (CX-COUNT-WAIT 2026-10-31), which at 10 s was most of an idle client's load.
  /// A send already pushes an activity hint, so the full pass only catches a
  /// missed one: every this many ticks, once a minute.
  static const fullPassTicks = 6;
}

class _CommunityShortcutsState extends State<CommunityShortcuts>
    with
        VisibleSurface<CommunityShortcuts>,
        CommunityVisibleRefresh<CommunityShortcuts> {
  @override
  Duration get communityRefreshInterval => CommunityShortcutsReconcile.interval;
  // Presence transport health does not certify delivery of chat changes.
  // Keep a shell reconciliation even after successful reads; activity events
  // still refresh immediately via chatAttention.
  int _ticks = 0;
  @override
  Future<void> refreshVisibleCommunity() async {
    if (RelayService.organizations.blocked) return;
    if (!widget.module.joinedLoaded ||
        widget.module.joinedError == 'readTransient') {
      await widget.module.refreshJoined();
    }
    final attention = widget.module.chatAttention;
    if (++_ticks >= CommunityShortcutsReconcile.fullPassTicks) {
      _ticks = 0;
      attention.refresh(reconcile: true);
    } else if (attention.needsReconciliation) {
      attention.refresh(retryOnly: true, reconcile: true);
    }
    _presenceRound();
  }

  // 11-27 (user: counts only moved after opening the organization): the
  // sidebar listens to the same organization activity push as the workspace
  // and overlay (one shared server wait, data-free hints). A hint lets the next
  // presence round start sooner; without hints the fallback round is slow.
  // R1: a hint only marks the next presence round as hinted. It does not go
  // through the refresh mixin, so the 10 s chat reconcile ticks are unchanged
  // and the round runs on the next tick. A sequence number keeps a hint that
  // arrives during a round for the round after it.
  int _hintSeq = 0, _hintSeen = 0;
  Stream<void>? _hintSource;
  StreamSubscription<void>? _hints;

  void _listenToHints() {
    final port = widget.module.port;
    final source = widget.showPresence && port is CommunityActivityPort
        ? (port as CommunityActivityPort).workspaceChanges
        : null;
    // `stream` getters return equal, not identical, wrappers.
    if (source == _hintSource) return;
    unawaited(_hints?.cancel());
    _hintSource = source;
    _hints = source?.listen((_) => _hintSeq++);
  }

  /// Fills the sidebar's online counts without entering each organization.
  /// Runs only while this sidebar is visible in a foreground window (not
  /// while the game is in front); the reads object paces the rounds.
  void _presenceRound() {
    final model = widget.module;
    final port = model.port is CommunityWorkspacePort
        ? model.port as CommunityWorkspacePort
        : null;
    if (!widget.showPresence ||
        port == null ||
        !model.joinedLoaded ||
        !isCommunityVisible) {
      return;
    }
    final hint = _hintSeq;
    final targets = [
      for (final row in model.joined)
        if (!row.displayOnly &&
            const {'owner', 'member'}.contains(row.relationship))
          row.targetRef,
    ];
    unawaited(
      backgroundLoadingRead(
        () => model.workspaceSession.reads
            .presenceRound(
              port,
              targets,
              () => mounted && widget.showPresence && isCommunityVisible,
              minInterval: hint != _hintSeen
                  ? CommunityWorkspaceReads.presenceRoundHintInterval
                  : CommunityWorkspaceReads.presenceRoundInterval,
            )
            .then((started) {
              if (started) _hintSeen = hint;
            }),
      ),
    );
  }

  int revision = 0;
  late SocialReadActivityBinding _readActivity;
  CommunityRecentOpens? _recentOpens;
  CommunityRecentOpens? _fallbackRecentOpens;

  void _bindReadActivity() {
    final owner = widget.module;
    _readActivity = SocialReadActivityBinding(
      owner,
      () => owner.joinedBusy,
      initialRead: !owner.joinedLoaded,
    );
  }

  @override
  void initState() {
    super.initState();
    _bindReadActivity();
    revision = widget.module.accountRevision;
    relayServices.addListener(_changed);
    widget.module.addListener(_changed);
    widget.module.chatAttention.addListener(_changed);
    widget.module.sidebarMuted?.addListener(_changed);
    _listenToHints();
    scheduleMicrotask(() {
      if (mounted) unawaited(widget.module.refreshJoined());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final opens =
        context
            .dependOnInheritedWidgetOfExactType<CommunityRecentOpensScope>()
            ?.opens ??
        (_fallbackRecentOpens ??= CommunityRecentOpens(null));
    if (identical(_recentOpens, opens)) return;
    _recentOpens?.removeListener(_recentOpensChanged);
    _recentOpens = opens..addListener(_recentOpensChanged);
  }

  void _recentOpensChanged() => setState(() {});

  int _activation = 0;

  bool _canOpen(CommunitiesModule model, CommunityCard row) =>
      !model.writing && !row.displayOnly;

  /// A sidebar opening (left click or the right-click menu); [settings]
  /// also asks the workspace for that settings page.
  Future<void> _open(
    CommunitiesModule model,
    CommunityCard row, {
    String? settings,
  }) async {
    final activation = ++_activation;
    bool current() => mounted && activation == _activation;
    if (settings != null) {
      await model.openJoinedSettings(
        row,
        settings,
        activate: widget.activate,
        current: current,
      );
      return;
    }
    final accountRevision = model.accountRevision;
    final opened = await model.openJoinedEntry(
      row,
      activate: widget.activate,
      current: current,
    );
    if (opened &&
        current() &&
        widget.module == model &&
        model.accountRevision == accountRevision &&
        model.selected?.key == row.key &&
        model.joined.any((joined) => joined.key == row.key)) {
      _recentOpens?.markOpened(row.key);
    }
  }

  void _changed() {
    _listenToHints();
    // The first round starts as soon as the joined list is known.
    scheduleMicrotask(() {
      if (mounted) _presenceRound();
    });
    if (revision != widget.module.accountRevision) {
      revision = widget.module.accountRevision;
      scheduleMicrotask(() {
        if (mounted) unawaited(widget.module.refreshJoined());
      });
    }
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant CommunityShortcuts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected && !widget.selected) _activation++;
    _listenToHints();
    if (oldWidget.module != widget.module) {
      oldWidget.module.removeListener(_changed);
      oldWidget.module.chatAttention.removeListener(_changed);
      oldWidget.module.sidebarMuted?.removeListener(_changed);
      _readActivity.dispose();
      _bindReadActivity();
      revision = widget.module.accountRevision;
      widget.module.addListener(_changed);
      widget.module.chatAttention.addListener(_changed);
      widget.module.sidebarMuted?.addListener(_changed);
      scheduleMicrotask(() {
        if (mounted) unawaited(widget.module.refreshJoined());
      });
    }
  }

  @override
  void dispose() {
    unawaited(_hints?.cancel());
    _readActivity.dispose();
    relayServices.removeListener(_changed);
    widget.module.removeListener(_changed);
    widget.module.chatAttention.removeListener(_changed);
    widget.module.sidebarMuted?.removeListener(_changed);
    _recentOpens?.removeListener(_recentOpensChanged);
    _fallbackRecentOpens?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.module;
    final ranked = rankCommunityShortcuts(
      model.joined,
      keyOf: (row) => row.key,
      hasUnread: (row) => model.chatAttention.count(row.targetRef) > 0,
      lastOpened: _recentOpens!.lastOpened,
    );
    final shown = ranked.take(communityShortcutsShown).toList();
    final selectedKey = widget.selected ? model.selected?.key : null;
    if (selectedKey != null && !shown.any((row) => row.key == selectedKey)) {
      for (final row in model.joined) {
        if (row.key == selectedKey) {
          shown.add(row);
          break;
        }
      }
    }
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('communities.$key');
    final cachedAt = model.joinedCachedAtUtc?.toLocal();
    final cacheCaption = cachedAt == null
        ? null
        : t(
            model.joinedCacheComplete
                ? 'shortcutsCached'
                : 'shortcutsCachedPartial',
          ).replaceAll(
            '{time}',
            '${MaterialLocalizations.of(context).formatMediumDate(cachedAt)} ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(cachedAt))}',
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(),
          // 12-05 用户定：收起时标题和说明保留原高度（只是不显示），组织
          // 头像在展开、收起两种状态停在同一个位置。
          _KeepHeight(
            visible: !widget.iconOnly,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Text(
                t(cachedAt == null ? 'joinedShortcuts' : 'cachedOrganizations'),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ),
          ),
          if (cacheCaption != null)
            _KeepHeight(
              visible: !widget.iconOnly,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Text(
                  cacheCaption,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          if (!widget.iconOnly && model.joinedError == 'readTransient')
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(t('readTransient')),
                StarBridgeActionButton(
                  controlKey: const Key('community-shortcuts-retry'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate:
                      RelayService.organizations.blocked || model.joinedBusy
                      ? null
                      : (source) => unawaited(
                          runStarBridgeActivation(source, model.refreshJoined),
                        ),
                  child: Text(t('retry')),
                ),
              ],
            ),
          if (model.joinedBusy && model.joined.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: SocialReadActivity(
                key: ValueKey((model, _readActivity.revision)),
                source: _readActivity.source,
                opening: _readActivity.opening,
                label: t('loading'),
                height: ProgressIndicatorTheme.of(context).linearMinHeight ?? 4,
              ),
            ),
          if (shown.isNotEmpty)
            SizedBox(
              height: shown.length * CommunityShortcutRow.height,
              child: ListView.builder(
                primary: false,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: shown.length,
                itemExtent: CommunityShortcutRow.height,
                findChildIndexCallback: (key) {
                  final index = shown.indexWhere(
                    (row) => ValueKey(row.key) == key,
                  );
                  return index < 0 ? null : index;
                },
                itemBuilder: (context, index) {
                  final row = shown[index];
                  return ListenableBuilder(
                    key: ValueKey(row.key),
                    listenable: model.workspaceSession.reads.sidebarPresence,
                    builder: (context, _) => CommunityShortcutMenu(
                      community: row,
                      onOpen: _canOpen(model, row)
                          ? communityShortcutMenuRun(() => _open(model, row))
                          : null,
                      onNotifications:
                          widget.notificationSettings &&
                              _canOpen(model, row) &&
                              const {
                                'owner',
                                'member',
                              }.contains(row.relationship)
                          ? communityShortcutMenuRun(
                              () =>
                                  _open(model, row, settings: 'notifications'),
                            )
                          : null,
                      row: (focus) => CommunityShortcutRow(
                        focusNode: focus,
                        community: row,
                        iconOnly: widget.iconOnly,
                        selected: selectedKey == row.key,
                        unread: model.chatAttention.count(row.targetRef),
                        muted: model.sidebarRowMuted(row),
                        presence:
                            !widget.showPresence ||
                                row.displayOnly ||
                                !const {
                                  'owner',
                                  'member',
                                }.contains(row.relationship)
                            ? null
                            : model.workspaceSession.reads.sidebarPresence
                                  .count(row.targetRef),
                        presenceStaleSince: model
                            .workspaceSession
                            .reads
                            .sidebarPresence
                            .staleSince(row.targetRef),
                        cacheDetails: row.displayOnly && cacheCaption != null
                            ? '$cacheCaption${model.joinedError == 'readTransient' ? '\n${t('readTransient')}' : ''}'
                            : null,
                        onActivate: _canOpen(model, row)
                            ? (_, source) => unawaited(
                                runStarBridgeActivation<void>(
                                  source,
                                  () => _open(model, row),
                                ),
                              )
                            : null,
                      ),
                    ),
                  );
                },
              ),
            ),
          if (model.joined.length > communityShortcutsShown)
            CommunityShortcutsAllRow(
              count: model.joined.length,
              iconOnly: widget.iconOnly,
              onActivate: (_, source) => unawaited(
                runStarBridgeActivation<void>(source, () async {
                  if (await widget.activate()) {
                    await model.openJoinedDirectory();
                  }
                }),
              ),
            ),
          if (!widget.iconOnly && !model.joinedBusy && model.joined.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                t(
                  model.joinedLoaded
                      ? cachedAt == null
                            ? 'noJoinedShortcuts'
                            : 'shortcutsCachedEmpty'
                      : model.joinedError == 'offlineCacheUnavailable'
                      ? 'shortcutsCacheUnavailable'
                      : model.joinedError == 'onlinePaused'
                      ? 'shortcutsOnlinePaused'
                      : model.joinedError == 'identityUnavailable'
                      ? 'shortcutsUnavailable'
                      : 'shortcutsLoadFailed',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (model.joinedNext != null)
            StarBridgeActionButton(
              controlKey: const Key('community-shortcuts-more'),
              kind: StarBridgeActionKind.quiet,
              onActivate: RelayService.organizations.blocked || model.joinedBusy
                  ? null
                  : (source) => unawaited(
                      runStarBridgeActivation(
                        source,
                        () => model.refreshJoined(next: true),
                      ),
                    ),
              child: Text(t('more')),
            ),
        ],
      ),
    );
  }
}

/// Takes the room [child] takes when shown, and paints it only when [visible].
/// Collapsed, the sidebar is too narrow for the text: it is laid out at the
/// sidebar's open width (so its line count and height stay the same) and
/// clipped.
class _KeepHeight extends StatelessWidget {
  const _KeepHeight({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (visible) return child;
    // The panel pads 8 px on each side inside the sidebar.
    final open = (NavigationOpenWidth.maybeOf(context) ?? _fallbackWidth) - 16;
    return ExcludeSemantics(
      child: UnconstrainedBox(
        constrainedAxis: Axis.vertical,
        alignment: AlignmentDirectional.topStart,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: open,
          child: Opacity(opacity: 0, child: child),
        ),
      ),
    );
  }

  /// The wide sidebar, when no sidebar says how wide it opens.
  static const double _fallbackWidth = 224;
}
