import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_refresh_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../account/account_models.dart';
import 'achievement_sources.dart';
import 'achievement_catalog.dart';
import 'achievement_collection_controller.dart';
import 'achievement_collection_session.dart';
import 'achievement_collection_port.dart';
import 'achievement_detail.dart';
import 'achievement_points.dart';
import 'achievement_hall_scene.dart';
import 'achievement_hall_toolbar.dart';
import 'achievement_order_control.dart';
import 'achievement_hall_view.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import 'swift_leaderboard.dart';
import 'swift_leaderboard_page.dart';
import 'achievement_status_lines.dart';
import '../game_log/game_telemetry_port.dart';
import '../onboarding/connection_mode_port.dart';

class AchievementsPage extends StatefulWidget {
  const AchievementsPage({
    required this.account,
    this.port = const UnavailableAchievementCollection(),
    this.catalog = achievementCatalog,
    this.onSignIn,
    this.mode,
    this.session,
    this.scmSession,
    this.scmPort,
    this.leaderboard,
    this.telemetry,
    super.key,
  });

  final ValueListenable<AccountProjection> account;
  final AchievementCollectionPort port;
  final SwiftLeaderboardController? leaderboard;
  final GameTelemetryPort? telemetry;
  final AchievementCollectionPort? scmPort;
  final AchievementCollectionSession? scmSession;
  final List<AchievementDefinition> catalog;
  final VoidCallback? onSignIn;
  final ConnectionModeControl? mode;
  final AchievementCollectionSession? session;

  @override
  State<AchievementsPage> createState() => _AchievementsPageState();
}

class _AchievementsPageState extends State<AchievementsPage> {
  late AchievementCollectionController _collection;
  late final AppLifecycleListener _lifecycle;
  AchievementCollectionController? _scm;
  AchievementCollection get _state =>
      combineAchievementSources(_collection.value, _scm?.value, _bridgeCatalog);
  // Read only by an open page: the first read of the port's state asks the Host.
  ValueListenable<GameTelemetryState>? _telemetry;
  List<AchievementDefinition> get _bridgeCatalog => availableAchievements(
    widget.catalog,
    _collection.value,
    telemetry: _telemetry?.value.judgesAchievements ?? false,
  );
  List<AchievementDefinition> get _catalog => [
    ..._bridgeCatalog,
    ...?_scm?.value.catalog,
  ];
  Listenable get _sources => Listenable.merge([_collection, ?_scm, ?_telemetry]);
  void _disconnectScm() {
    _scm?.removeListener(_onScmChanged);
    if (widget.scmSession == null) _scm?.dispose();
    _scm = null;
  }

  void _followTelemetry() {
    _telemetry?.removeListener(_dismissMissingDetail);
    _telemetry = widget.telemetry?.state?..addListener(_dismissMissingDetail);
  }

  /// The open card may stop existing: another SCM read, or telemetry off.
  void _dismissMissingDetail() {
    if (_detailSelectedId case final id?) {
      if (!_catalog.any((d) => d.id == id)) _dismissInspector();
    }
  }

  void _onScmChanged() {
    _onCollectionChanged();
    if (mounted) setState(() {});
  }

  // User 12-04: the hall is the only view.
  final _hallScroll = ScrollController(keepScrollOffset: false);
  late int _generation;
  bool _ownsCollection = true;
  int _viewEpoch = 0;
  int _refreshPhase = 0;
  InteractionSource _refreshSource = InteractionSource.programmatic;
  InteractionSource? _admittingRefreshSource;
  final _hallFocusNodes = <String, FocusNode>{};
  String? _hallReach;
  final _ownedRoutes = <StarBridgeDialogRoute<dynamic>>{};
  final _detailRoutes = <StarBridgeDialogRoute<dynamic>>{};
  StarBridgeDialogRoute<void>? _detailRoute;
  String? _detailSelectedId;
  int? _detailGeneration;
  AccountSessionState? _detailSessionState;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => _collection.recover());
    _generation = widget.account.value.generation;
    _followTelemetry();
    _connect();
    widget.account.addListener(_onAccountChanged);
  }

  void _connect() {
    _hallReach = null;
    _refreshPhase++;
    _refreshSource = InteractionSource.programmatic;
    _ownsCollection = widget.session == null;
    _viewEpoch = widget.session?.viewEpoch ?? 0;
    _collection =
        widget.session?.collection ??
        AchievementCollectionController(
          account: widget.account,
          port: widget.port,
          mode: widget.mode,
        );
    _scm =
        widget.scmSession?.collection ??
        (widget.scmPort == null
            ? null
            : AchievementCollectionController(
                account: widget.account,
                port: widget.scmPort!,
                mode: widget.mode,
                permanentMilestones: false,
              ));
    _scm?.addListener(_onScmChanged);
    unawaited(widget.scmSession?.activate());
    _collection.addListener(_onCollectionChanged);
    _collection.attachPage();
    unawaited(widget.session?.activate());
  }

  @override
  void didUpdateWidget(AchievementsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.telemetry != widget.telemetry) _followTelemetry();
    if (oldWidget.account != widget.account ||
        oldWidget.port != widget.port ||
        oldWidget.mode != widget.mode ||
        oldWidget.session != widget.session ||
        oldWidget.scmSession != widget.scmSession ||
        oldWidget.scmPort != widget.scmPort) {
      oldWidget.account.removeListener(_onAccountChanged);
      widget.account.addListener(_onAccountChanged);
      _dismissInspector();
      _scm?.removeListener(_onScmChanged);
      if (oldWidget.scmSession == null) _scm?.dispose();
      _collection.detachPage();
      _collection.removeListener(_onCollectionChanged);
      if (_ownsCollection) _collection.dispose();
      _connect();
      _generation = widget.account.value.generation;
    }
  }

  void _ownRoute<T>(StarBridgeDialogRoute<T> route) {
    _ownedRoutes.add(route);
    _detailRoutes.add(route);
    unawaited(
      route.completed.then((_) {
        _ownedRoutes.remove(route);
        _detailRoutes.remove(route);
      }),
    );
  }

  void _onAccountChanged() {
    final current = widget.account.value.generation;
    if (_generation != current) {
      setState(() {
        _generation = current;
        _hallReach = null;
      });
    }
  }

  void _dismissInspector() {
    _detailRoute = null;
    _detailSelectedId = null;
    for (final route in _detailRoutes.toList(growable: false).reversed) {
      retireStarBridgeDialog(route, includeClosing: true);
    }
  }

  void _onCollectionChanged() {
    if (_state.isRefreshing) {
      _refreshPhase++;
      _refreshSource =
          _admittingRefreshSource ?? InteractionSource.programmatic;
    }
    final epoch = widget.session?.viewEpoch ?? 0;
    if (_viewEpoch != epoch) _hallReach = null;
    _viewEpoch = epoch;
    final state = _state;
    _dismissMissingDetail();
    if (_detailRoutes.isNotEmpty && _collection.hasMaterializedHandoff) {
      _detailGeneration = state.generation;
      _detailSessionState = widget.account.value.sessionState;
      return;
    }
    if (_detailRoutes.isNotEmpty &&
        (state.generation != _detailGeneration ||
            widget.account.value.sessionState != _detailSessionState ||
            state.status == AchievementCollectionStatus.signedOut ||
            state.status == AchievementCollectionStatus.loading ||
            state.status == AchievementCollectionStatus.unavailable)) {
      _dismissInspector();
    }
  }

  void _refresh(InteractionSource source) {
    // Tag only synchronous admission. A queued/background follow-up must not
    // inherit this source from the asynchronous command that just completed.
    final previous = _admittingRefreshSource;
    _admittingRefreshSource = source;
    try {
      unawaited(_collection.refresh(user: true));
      unawaited(_scm?.refresh(user: true));
    } finally {
      _admittingRefreshSource = previous;
    }
  }

  Future<void> _inspect(
    AchievementDefinition definition,
    List<AchievementDefinition> order,
  ) async {
    if (_detailRoute != null) return;
    // Clearing reach reparents its eager rows, so do it while opening details,
    // never while restoring focus to an offscreen card after closing them.
    setState(() => _hallReach = null);
    final collection = _state;
    final selected = ValueNotifier(definition);
    _detailSelectedId = definition.id;
    selected.addListener(() => _detailSelectedId = selected.value.id);
    final scroll = _hallScroll;
    final focusNodes = _hallFocusNodes;
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    final epoch = _viewEpoch;
    final route = StarBridgeDialogRoute<void>(
      data:
          InteractionScope.maybeOf(context) ??
          resolveStarBridgeInteraction(context),
      link: InteractionScope.linkOf(context),
      instant:
          StarBridgeActivationOrigin.sourceOf(context) ==
          InteractionSource.keyboard,
      barrierLabel: AppStrings.of(context).text('achievements.close'),
      autofocusFallback: false,
      requestFocus: true,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: (_) => Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: SafeArea(
          child: ValueListenableBuilder<AchievementDefinition>(
            valueListenable: selected,
            builder: (_, current, _) => ListenableBuilder(
              listenable: _sources,
              builder: (_, _) {
                // Never step to a card that has left the page.
                final present = {for (final d in _catalog) d.id};
                final steps = [
                  for (final d in order)
                    if (present.contains(d.id)) d,
                ];
                final index = steps.indexWhere((d) => d.id == current.id);
                return AchievementDetail(
                  definition:
                      _catalog.where((d) => d.id == current.id).firstOrNull ??
                      current,
                  collection: _state,
                  leaderboard: widget.leaderboard,
                  index: index,
                  total: steps.length,
                  onPrevious: index <= 0
                      ? null
                      : () => selected.value = steps[index - 1],
                  onNext: index < 0 || index >= steps.length - 1
                      ? null
                      : () => selected.value = steps[index + 1],
                );
              },
            ),
          ),
        ),
      ),
    );
    _detailGeneration = collection.generation;
    _detailSessionState = widget.account.value.sessionState;
    _detailRoute = route;
    _ownRoute(route);
    await Navigator.of(context).push(route);
    final lastId = selected.value.id;
    // The popped future may finish before the route detaches its listeners.
    unawaited(route.completed.then((_) => selected.dispose()));
    if (!mounted) return;
    if (identical(_detailRoute, route)) _detailRoute = null;
    if (widget.account.value.generation == collection.generation &&
        _collection.value.generation == collection.generation &&
        epoch == _viewEpoch &&
        _catalog.any((d) => d.id == lastId)) {
      // Cards far out of view are not built; build the one that takes focus.
      if (focusNodes[lastId]?.context == null) {
        setState(() => _hallReach = lastId);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted ||
            widget.account.value.generation != collection.generation ||
            _collection.value.generation != collection.generation ||
            epoch != _viewEpoch) {
          return;
        }
      }
      focusNodes[lastId]?.requestFocus();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            widget.account.value.generation == collection.generation &&
            _collection.value.generation == collection.generation &&
            epoch == _viewEpoch &&
            scroll.hasClients) {
          scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
        }
      });
    }
  }

  @override
  void dispose() {
    for (final route in _ownedRoutes.toList(growable: false).reversed) {
      retireStarBridgeDialog(route, includeClosing: true);
    }
    _ownedRoutes.clear();
    _detailRoutes.clear();
    _detailRoute = null;
    widget.account.removeListener(_onAccountChanged);
    _telemetry?.removeListener(_dismissMissingDetail);
    _disconnectScm();
    _lifecycle.dispose();
    _collection.detachPage();
    _collection.removeListener(_onCollectionChanged);
    if (_ownsCollection) _collection.dispose();
    _hallScroll.dispose();
    for (final node in _hallFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    key: const Key('achievements-page'),
    type: MaterialType.transparency,
    child: ListenableBuilder(
      listenable: Listenable.merge([widget.account, _sources]),
      builder: (context, _) {
        final state = _state;
        return LoadingContentProbe(
          route: '/achievements',
          status: switch (state.status) {
            AchievementCollectionStatus.loading => LoadingContentStatus.waiting,
            AchievementCollectionStatus.ready =>
              state.refreshFailed
                  ? LoadingContentStatus.partial
                  : LoadingContentStatus.data,
            AchievementCollectionStatus.signedOut ||
            AchievementCollectionStatus.unavailable =>
              LoadingContentStatus.unavailable,
          },
          items: state.isReady ? _catalog.length : 0,
          // User 12-04: the star chart runs behind the whole page, toolbar
          // included.
          child: CustomPaint(
            painter: AchievementHallScenePainter(
              AchievementHallPalette(light: !context.tokens.isDark),
              journey: true,
              framed: false,
            ),
            child: SizedBox.expand(
              child: AchievementHallView(
                key: ValueKey(_generation),
                catalog: _catalog,
                collection: state,
                leaderboardEntry: SwiftLeaderboardEntry(
                  controller: widget.leaderboard,
                ),
                scrollController: _hallScroll,
                focusNodes: _hallFocusNodes,
                reachId: _hallReach,
                onViewChanged: () => setState(() => _hallReach = null),
                onInspect: _inspect,
                actions: (shown) => _toolbarActions(context, state, shown),
                notices: buildAchievementStatusLines(
                  context,
                  state,
                  account: widget.account,
                  mode: widget.mode,
                  onSignIn: widget.onSignIn,
                  collection: _collection,
                  scm: _scm,
                  refreshPhase: _refreshPhase,
                  refreshSource: _refreshSource,
                  onRefresh: _refresh,
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  Widget _refreshAction(BuildContext context, AchievementCollection state) {
    final strings = AppStrings.of(context);
    final signedOut =
        widget.mode?.snapshot.state == ConnectionModeState.local ||
        widget.account.value.sessionState == AccountSessionState.signedOut ||
        widget.account.value.sessionState ==
            AccountSessionState.reauthorizationRequired;
    return StarBridgeRefreshAction(
      controlKey: const Key('achievement-refresh'),
      label: strings.text('achievements.refresh'),
      refreshing: state.isRefreshing,
      refreshingLabel: strings.text('achievements.syncing'),
      unavailableReason: _collection.canRefresh
          ? null
          : strings.text(
              signedOut ? 'achievements.signedOut' : 'achievements.unavailable',
            ),
      onRefresh: _refresh,
    );
  }

  String _pointsSummary(
    AppStrings strings,
    AchievementCollection state,
    List<AchievementDefinition> shown,
  ) {
    final total = shown.fold(0, (n, d) => n + achievementTotalPoints(d));
    final known = shown.every((d) => state.isConfirmed(d.id));
    final earned = shown.fold(
      0,
      (n, d) => n + achievementEarnedPoints(d, earned: state.isEarned(d.id)),
    );
    return strings
        .text('achievements.points.group')
        .replaceAll('{earned}', known ? '$earned' : '—')
        .replaceAll('{total}', '$total');
  }

  /// The right end of the toolbar row: totals and refresh.
  AchievementToolbarActions _toolbarActions(
    BuildContext context,
    AchievementCollection state,
    List<AchievementDefinition> shown,
  ) {
    final strings = AppStrings.of(context), tokens = context.tokens;
    final theme = Theme.of(context).textTheme;
    // Only what is shown has to be read; another source may still be out.
    final known = shown.every((d) => state.isConfirmed(d.id));
    final earned = shown.where((d) => state.isEarned(d.id)).length;
    final count = known ? '$earned' : '—';
    final percent = known && shown.isNotEmpty
        ? ' · ${earned * 100 ~/ shown.length}%'
        : '';
    final summary = strings
        .text('achievements.summary')
        .replaceAll('{total}', '${shown.length}$percent')
        .split('{earned}');
    final points = _pointsSummary(strings, state, shown);
    double measure(String text, TextStyle? style) =>
        AchievementOrderControl.textWidth(context, text, style);
    final totals = math.max(
      measure('${summary.first}$count${summary.last}', theme.bodyMedium),
      measure(points, theme.bodySmall),
    );
    return AchievementToolbarActions(
      // Totals, the gap and the 34 px refresh icon.
      width: totals + 12 + 34,
      items: [
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: summary.first),
                  TextSpan(
                    text: count,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: tokens.colors.textPrimary,
                    ),
                  ),
                  TextSpan(text: summary.last),
                ],
              ),
              key: const Key('achievement-summary'),
              style: theme.bodyMedium?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
            Text(
              points,
              key: const Key('achievement-total-points'),
              style: theme.bodySmall?.copyWith(
                color: tokens.colors.textSecondary,
              ),
            ),
          ],
        ),
        _refreshAction(context, state),
      ],
    );
  }
}
