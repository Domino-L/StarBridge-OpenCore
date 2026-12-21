import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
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
import 'achievement_idea_form.dart';
import 'achievement_ideas_port.dart';
import 'achievement_status_lines.dart';
import '../onboarding/connection_mode_port.dart';

class AchievementsPage extends StatefulWidget {
  const AchievementsPage({
    required this.account,
    this.port = const UnavailableAchievementCollection(),
    this.catalog = achievementCatalog,
    this.onSignIn,
    this.ideas = const UnavailableAchievementIdeas(),
    this.mode,
    this.session,
    this.scmSession,
    this.scmPort,
    this.leaderboard,
    super.key,
  });

  final ValueListenable<AccountProjection> account;
  final AchievementCollectionPort port;
  final SwiftLeaderboardController? leaderboard;
  final AchievementCollectionPort? scmPort;
  final AchievementCollectionSession? scmSession;
  final List<AchievementDefinition> catalog;
  final VoidCallback? onSignIn;
  final AchievementIdeasPort ideas;
  final ConnectionModeControl? mode;
  final AchievementCollectionSession? session;

  @override
  State<AchievementsPage> createState() => _AchievementsPageState();
}

class _AchievementsPageState extends State<AchievementsPage> {
  late AchievementCollectionController _collection;
  AchievementCollectionController? _scm;
  AchievementCollection get _state =>
      combineAchievementSources(_collection.value, _scm?.value, widget.catalog);
  List<AchievementDefinition> get _catalog => [
    ...widget.catalog,
    ...?_scm?.value.catalog,
  ];
  Listenable get _sources => Listenable.merge([_collection, ?_scm]);
  void _disconnectScm() {
    _scm?.removeListener(_onScmChanged);
    if (widget.scmSession == null) _scm?.dispose();
    _scm = null;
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
  final _ideaRoutes = <StarBridgeDialogRoute<dynamic>>{};
  final _detailRoutes = <StarBridgeDialogRoute<dynamic>>{};
  StarBridgeDialogRoute<void>? _detailRoute;
  String? _detailSelectedId;
  int? _detailGeneration;
  AccountSessionState? _detailSessionState;
  StarBridgeDialogRoute<void>? _ideaRoute;
  int? _ideaGeneration;

  @override
  void initState() {
    super.initState();
    _generation = widget.account.value.generation;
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
    unawaited(widget.session?.activate());
  }

  @override
  void didUpdateWidget(AchievementsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.account != widget.account ||
        oldWidget.port != widget.port ||
        oldWidget.mode != widget.mode ||
        oldWidget.session != widget.session ||
        oldWidget.scmSession != widget.scmSession ||
        oldWidget.scmPort != widget.scmPort) {
      oldWidget.account.removeListener(_onAccountChanged);
      widget.account.addListener(_onAccountChanged);
      _dismissIdea();
      _dismissInspector();
      _scm?.removeListener(_onScmChanged);
      if (oldWidget.scmSession == null) _scm?.dispose();
      _collection.removeListener(_onCollectionChanged);
      if (_ownsCollection) _collection.dispose();
      _connect();
      _generation = widget.account.value.generation;
    }
  }

  void _dismissIdea() {
    _ideaRoute = null;
    // A reversing child can delay disposal of a removed parent. Retire the
    // exact owned children first, not whichever route happens to be on top.
    for (final route in _ideaRoutes.toList(growable: false).reversed) {
      retireStarBridgeDialog(route, includeClosing: true);
    }
  }

  void _ownRoute<T>(StarBridgeDialogRoute<T> route, {bool idea = false}) {
    _ownedRoutes.add(route);
    if (idea) {
      _ideaRoutes.add(route);
    } else {
      _detailRoutes.add(route);
    }
    unawaited(
      route.completed.then((_) {
        _ownedRoutes.remove(route);
        _ideaRoutes.remove(route);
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
    if (_ideaRoutes.isNotEmpty &&
        (widget.account.value.generation != _ideaGeneration ||
            widget.account.value.sessionState !=
                AccountSessionState.signedIn)) {
      _dismissIdea();
    }
  }

  Future<void> _contribute() async {
    if (widget.mode != null && !widget.mode!.allowsOnlineTraffic) return;
    if (_ideaRoute != null) return;
    if (widget.account.value.sessionState != AccountSessionState.signedIn) {
      widget.onSignIn?.call();
      return;
    }
    final generation = widget.account.value.generation;
    _ideaGeneration = generation;
    final route = StarBridgeDialogRoute<void>(
      data:
          InteractionScope.maybeOf(context) ??
          resolveStarBridgeInteraction(context),
      link: InteractionScope.linkOf(context),
      instant:
          StarBridgeActivationOrigin.sourceOf(context) ==
          InteractionSource.keyboard,
      dismissible: false,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      requestFocus: true,
      traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
      builder: (_) => Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: SafeArea(
          child: AchievementIdeaForm(
            port: widget.ideas,
            generation: generation,
            onConfirmationCreated: (route) => _ownRoute(route, idea: true),
          ),
        ),
      ),
    );
    _ideaRoute = route;
    _ownRoute(route, idea: true);
    await Navigator.of(context).push(route);
    if (identical(_ideaRoute, route)) _ideaRoute = null;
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
    if (widget.mode != null && !widget.mode!.allowsOnlineTraffic) {
      _dismissIdea();
    }
    final state = _state;
    if (_detailSelectedId case final id?) {
      if (id.startsWith('scm-') && !_catalog.any((d) => d.id == id)) {
        _dismissInspector();
      }
    }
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
                final index = order.indexWhere((d) => d.id == current.id);
                return AchievementDetail(
                  definition:
                      _catalog.where((d) => d.id == current.id).firstOrNull ??
                      current,
                  collection: _state,
                  leaderboard: widget.leaderboard,
                  index: index,
                  total: order.length,
                  onPrevious: index <= 0
                      ? null
                      : () => selected.value = order[index - 1],
                  onNext: index < 0 || index >= order.length - 1
                      ? null
                      : () => selected.value = order[index + 1],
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
        epoch == _viewEpoch) {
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
    _ideaRoutes.clear();
    _detailRoutes.clear();
    _ideaRoute = null;
    _detailRoute = null;
    widget.account.removeListener(_onAccountChanged);
    _disconnectScm();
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
      listenable: Listenable.merge([widget.account, _collection, ?_scm]),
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

  /// The right end of the toolbar row: totals, refresh, idea button.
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
    final idea = strings.text('achievements.idea.title');
    double measure(String text, TextStyle? style) =>
        AchievementOrderControl.textWidth(context, text, style);
    final totals = math.max(
      measure('${summary.first}$count${summary.last}', theme.bodyMedium),
      measure(points, theme.bodySmall),
    );
    return AchievementToolbarActions(
      // Totals, the 34 px refresh icon, the button with its padding.
      width: totals + 34 + measure(idea, theme.labelLarge) + 40 + 2 * 12,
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
        StarBridgeActionButton(
          controlKey: const Key('achievement-contribute'),
          onActivate:
              (widget.mode == null || widget.mode!.allowsOnlineTraffic) &&
                  (widget.account.value.sessionState ==
                          AccountSessionState.signedIn ||
                      widget.onSignIn != null)
              ? (_) => _contribute()
              : null,
          child: Text(idea),
        ),
      ],
    );
  }
}
