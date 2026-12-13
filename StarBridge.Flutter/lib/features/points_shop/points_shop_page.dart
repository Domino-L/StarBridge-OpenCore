import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/scrolling/starbridge_edge_scroll.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/icons/points_coin_mark.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import 'points_chat_bubbles.dart';
import 'points_redeem_success_card.dart';
import 'points_redeem_success_motion.dart';
import 'points_shop_art.dart';
import 'points_shop_card.dart';
import 'points_shop_grid.dart';
import 'points_shop_deep_space.dart';
import 'points_shop_hero.dart';
import 'points_shop_mine.dart';
import 'points_shop_controller.dart';
import '../../app/localization/app_strings.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';
import 'points_shop_rail.dart';
import 'points_shop_records_dialog.dart';
import 'points_shop_tabs.dart';
import 'points_scope.dart';
import 'points_shop_redeem_dialog.dart';

/// Below this width the rail moves above the shelves as a strip.
const pointsShopWideMinimum = 940.0;

typedef PointsItemAction = void Function(
  BuildContext context,
  PointsCatalogItem item,
  InteractionSource source,
);

/// 兑换商店: a top-level page (same level as 交易大厅 / 社区组织).
class PointsShopPage extends StatefulWidget {
  const PointsShopPage({
    required this.controller,
    required this.onUse,
    this.onWearNow,
    this.visors,
    this.now = DateTime.now,
    super.key,
  });

  final PointsShopController controller;

  @visibleForTesting
  final DateTime Function() now;

  /// Opens where an owned item is used (外观中心 / 个人页 / 成就页).
  final PointsItemAction onUse;

  /// Switches the visor to an item right after redeeming it (verdict).
  final PointsItemAction? onWearNow;

  /// The worn visor and its switch, for 我的 (D415).
  final PointsVisorSwitch? visors;

  @override
  State<PointsShopPage> createState() => _PointsShopPageState();
}

class _PointsShopPageState extends State<PointsShopPage> {
  PointsItemKind? _tab;
  bool _discountSelected = false;
  bool _mine = false;
  var _stripOpen = false;
  PointsShopFocus? _focus;
  final _cardKeys = <String, GlobalKey>{};
  String? _highlighted;
  Timer? _highlightTimer;
  bool _focusScheduled = false;

  PointsShopController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_shopChanged);
    _controller.tabs.addListener(_tabRestored);
    _applyRemembered();
    unawaited(_controller.refresh());
  }

  void _applyRemembered() {
    _mine = false;
    _discountSelected = false;
    _tab = null;
    switch (_controller.lastTab) {
      case 'mine':
        _mine = true;
      case 'discount':
        _discountSelected = true;
      case final name?:
        _tab = PointsItemKind.values.asNameMap()[name];
    }
  }

  /// The saved tab arrived from the Host after the page opened.
  void _tabRestored() {
    if (!mounted) return;
    setState(() {
      _applyRemembered();
      _settleTabs();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.bindBalance(PointsScope.maybeOf(context)?.balance);
    final focus = PointsScope.maybeOf(context)?.focus;
    if (!identical(focus, _focus)) {
      _focus?.removeListener(_scheduleFocus);
      _focus = focus;
      _focus?.addListener(_scheduleFocus);
    }
    _scheduleFocus();
  }

  bool _isOffer(PointsCatalogItem item) =>
      item.isDiscounted && !_controller.owns(item);

  void _shopChanged() {
    _settleTabs();
    if (_controller.phase == PointsShopPhase.loading) {
      unawaited(_controller.refresh());
    }
    _scheduleFocus();
  }

  /// A remembered tab with nothing left to show falls back to 全部.
  void _settleTabs() {
    if (_tab == PointsItemKind.chatBubble &&
        _controller.catalog != null &&
        _controller.shelves[PointsItemKind.chatBubble]!.isEmpty) {
      _tab = null;
    }
    // Only judge against a loaded catalog: a saved tab may arrive first.
    if (_discountSelected &&
        _controller.catalog != null &&
        !_controller.shelves.values.expand((items) => items).any(_isOffer)) {
      _discountSelected = false;
    }
  }

  void _scheduleFocus() {
    if (_focusScheduled || _focus?.value == null) return;
    _focusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusScheduled = false;
      if (mounted) _applyFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _applyFocus() {
    if (_controller.catalog == null) return;
    final id = _focus?.take();
    if (id == null) return;
    final item = _controller.shelves.values
        .expand((items) => items)
        .where((item) => item.id == id)
        .firstOrNull;
    if (item == null) return;
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        context.tokens.motion.surfaceEnter == Duration.zero;
    _highlightTimer?.cancel();
    setState(() {
      if (_tab != null && _tab != item.kind) _tab = null;
      if (!_isOffer(item)) _discountSelected = false;
      _mine = false;
      _highlighted = id;
      // Opening an item counts as this run's pick; a late saved tab
      // must not move the page away from it.
      _controller.tabs.markPicked();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _cardKeys[id]?.currentContext;
      if (!mounted || target == null || _highlighted != id) return;
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.12,
          duration: still ? Duration.zero : const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
    });
    _highlightTimer = Timer(Duration(milliseconds: still ? 2000 : 1200), () {
      if (mounted) setState(() => _highlighted = null);
    });
  }

  /// One tab at a time; remembered while the app runs (D415).
  void _select({
    bool mine = false,
    bool discount = false,
    PointsItemKind? tab,
  }) {
    setState(() {
      _mine = mine;
      _discountSelected = discount;
      _tab = tab;
    });
    _controller.lastTab = mine
        ? 'mine'
        : discount
        ? 'discount'
        : tab?.name;
  }

  Widget _focusTarget(PointsCatalogItem item, Widget child) => DecoratedBox(
    key: _cardKeys.putIfAbsent(item.id, GlobalKey.new),
    position: DecorationPosition.foreground,
    decoration: _highlighted != item.id
        ? const BoxDecoration()
        : BoxDecoration(
            border: Border.all(color: context.tokens.colors.accent, width: 3),
          ),
    child: KeyedSubtree(
      key: _highlighted == item.id
          ? ValueKey('points-highlight-${item.id}')
          : null,
      child: child,
    ),
  );

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _focus?.removeListener(_scheduleFocus);
    _controller.removeListener(_shopChanged);
    _controller.tabs.removeListener(_tabRestored);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) => switch (_controller.phase) {
      PointsShopPhase.loading => const Center(
        child: CircularProgressIndicator(),
      ),
      PointsShopPhase.notLive =>
        _controller.catalog == null
            ? _Notice(shopText(context, 'notLive'))
            : _content(context),
      PointsShopPhase.signedOut => _Notice(shopText(context, 'signedOut')),
      PointsShopPhase.unreachable || PointsShopPhase.ready => _content(context),
    },
  );

  Widget _content(BuildContext context) =>
      PointsDeepSpaceBackdrop(child: _layout(context));

  Color _tierOf(PointsCatalogItem item) => pointsTierColor(
    pointsItemPresentations[item.id]?.tier,
    accent: context.tokens.colors.accent,
    muted: context.tokens.colors.textSecondary,
  );

  Widget _layout(BuildContext context) {
    final tokens = context.tokens;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= pointsShopWideMinimum;
        final main = _shelves(context, wide: wide);
        final padding = EdgeInsets.all(tokens.density.pagePadding);
        if (wide) {
          // The page's end padding moves into the rail's scroll view so its
          // scrollbar sits on the window edge.
          final end = tokens.density.pagePadding;
          return Padding(
            padding: padding.copyWith(right: 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: main),
                SizedBox(width: tokens.space.lg),
                StarBridgeEdgeScroll(
                  end: end,
                  child: Builder(
                    builder: (context) => SizedBox(
                      width: pointsRailWidth + end,
                      child: SingleChildScrollView(
                        padding: StarBridgeEdgeScroll.padding(context),
                        child: PointsShopRail(
                          controller: _controller,
                          onAllRecords: (source) => unawaited(
                            showPointsRecordsDialog(
                              context,
                              _controller,
                              source: source,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _strip(context),
              SizedBox(height: tokens.space.md),
              Expanded(child: main),
            ],
          ),
        );
      },
    );
  }

  Widget _strip(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final summary = _controller.summary;
    final dim = _controller.stale || summary == null;
    return DecoratedBox(
      key: const ValueKey('points-shop-strip'),
      decoration: BoxDecoration(
        color: tokens.colors.textPrimary.withValues(alpha: 0.04),
        border: Border.all(color: tokens.surfaces.chrome.border),
        borderRadius: tokens.shape.medium,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: tokens.space.md,
          vertical: tokens.space.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PointsCoinMark(
                  size: 22,
                  color: dim
                      ? tokens.colors.textSecondary
                      : tokens.colors.accent,
                ),
                SizedBox(width: tokens.space.sm),
                Text(
                  summary == null ? '—' : formatPoints(summary.balance),
                  style: text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: dim ? tokens.colors.textSecondary : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (_controller.stale) ...[
                  SizedBox(width: tokens.space.sm),
                  Text(
                    shopText(context, 'stale'),
                    style: text.bodySmall?.copyWith(
                      color: tokens.colors.warning,
                    ),
                  ),
                ],
                const Spacer(),
                StarBridgeActionButton(
                  controlKey: const ValueKey('points-strip-earn'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: (_) => setState(() => _stripOpen = !_stripOpen),
                  child: Text(shopText(context, 'earnShort')),
                ),
                StarBridgeActionButton(
                  controlKey: const ValueKey('points-strip-records'),
                  kind: StarBridgeActionKind.quiet,
                  onActivate: (source) => unawaited(
                    showPointsRecordsDialog(
                      context,
                      _controller,
                      source: source,
                    ),
                  ),
                  child: Text(shopText(context, 'recordsShort')),
                ),
              ],
            ),
            if (summary?.showBackfillNotice == true)
              Text(
                shopText(context, 'backfill'),
                style: text.bodySmall?.copyWith(color: tokens.colors.info),
              ),
            if (_stripOpen) PointsEarnTable(catalog: _controller.catalog),
          ],
        ),
      ),
    );
  }

  Widget _shelves(BuildContext context, {required bool wide}) {
    final tokens = context.tokens;
    final catalog = _controller.catalog;
    if (catalog == null) {
      return _Notice(
        _controller.phase == PointsShopPhase.unreachable
            ? shopText(context, 'unreachable')
            : shopText(context, 'emptyShelf'),
      );
    }
    final shelves = _controller.shelves;
    final offers = shelves.values
        .expand((items) => items)
        .where(_isOffer)
        .toList();
    final discountSelected = _discountSelected && offers.isNotEmpty;
    final tab = _tab;
    final kinds = discountSelected
        ? const <PointsItemKind>[]
        : tab == null
        ? pointsShelfOrder.where((kind) => kind != PointsItemKind.chatBubble)
        : [if (tab != PointsItemKind.chatBubble) tab];
    final items = discountSelected
        ? offers.where((item) => item.kind != PointsItemKind.chatBubble)
        : kinds.expand((kind) => shelves[kind]!);
    final bubbles = discountSelected
        ? offers.where((item) => item.kind == PointsItemKind.chatBubble)
        : tab == null || tab == PointsItemKind.chatBubble
        ? shelves[PointsItemKind.chatBubble]!
        : const <PointsCatalogItem>[];
    final visors = [
      ...items.where((item) => item.id == 'visor.verdict-v2'),
      ...items.where(
        (item) =>
            item.kind == PointsItemKind.visor && item.id != 'visor.verdict-v2',
      ),
    ];
    final hero = discountSelected
        ? null
        : visors.where((item) => !_controller.owns(item)).firstOrNull ??
              visors.firstOrNull;
    final cards = items.where((item) => item != hero).toList();
    // D489: 小件 stays out of 全部 until it has items; its own tab still
    // says what is coming.
    final empty = [
      for (final kind in kinds)
        if (shelves[kind]!.isEmpty &&
            (kind != PointsItemKind.small || tab == PointsItemKind.small))
          kind,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final gap = tokens.space.lg;
        final two = wide && width >= 700;
        // Layout review: columns follow the item count, no empty cells.
        Widget cardGrid(List<PointsCatalogItem> entries) => PointsShopGrid(
          count: entries.length,
          minWidth: 340,
          maxColumns: 3,
          gap: gap,
          fillLastRow: true,
          itemBuilder: (context, index, cell) {
            final item = entries[index];
            return _focusTarget(
              item,
              PointsDeepCardEdge(
                tier: _tierOf(item),
                child: PointsShopCard(
                  item: item,
                  bundleDiscount: catalog.bundleDiscount,
                  state: _controller.stateFor(item),
                  width: cell,
                  onRedeem: (source) => unawaited(_redeem(item, source)),
                  onUse: (source) => widget.onUse(context, item, source),
                ),
              ),
            );
          },
        );
        return ClipRect(
          clipper: const PointsDeepSideBleed(),
          child: SingleChildScrollView(
            key: const ValueKey('points-shop-shelves'),
            clipBehavior: Clip.none,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: [
                PointsShopTabs(
                  selected: tab,
                  discountSelected: discountSelected,
                  discountCount: offers.length,
                  onSelectDiscount: () => _select(discount: true),
                  mineCount: PointsMineItems(_controller, context).count,
                  mineSelected: _mine,
                  onSelectMine: () => _select(mine: true),
                  counts: {
                    for (final kind in pointsShelfOrder)
                      kind: shelves[kind]!.length,
                  },
                  onSelect: (kind) => _select(tab: kind),
                ),
                if (_mine)
                  PointsMineView(
                    controller: _controller,
                    visors: widget.visors,
                    onUse: widget.onUse,
                    onBrowse: (kind) => _select(
                      tab: _controller.shelves[kind]!.isEmpty ? null : kind,
                    ),
                  )
                else ...[
                  if (hero != null)
                    _focusTarget(
                      hero,
                      PointsDeepHeroGlow(
                        child: PointsShopHero(
                          item: hero,
                          bundleDiscount: catalog.bundleDiscount,
                          state: _controller.stateFor(hero),
                          height: two ? 360 : 260,
                          now: widget.now,
                          onRedeem: (source) =>
                              unawaited(_redeem(hero, source)),
                          onUse: (source) =>
                              widget.onUse(context, hero, source),
                        ),
                      ),
                    ),
                  if (cards.isNotEmpty) cardGrid(cards),
                  if (bubbles.isNotEmpty) ...[
                    PointsDeepSectionTitle(shopText(context, 'chatBubble')),
                    PointsShopGrid(
                      count: bubbles.length,
                      minWidth: 250,
                      maxColumns: 4,
                      gap: gap,
                      fillLastRow: true,
                      itemBuilder: (context, index, cell) {
                        final item = bubbles.elementAt(index);
                        return _focusTarget(
                          item,
                          PointsChatBubbleCard(
                            item: item,
                            state: _controller.stateFor(item),
                            catalog: catalog,
                            width: cell,
                            fill: true,
                            onRedeem: (source) =>
                                unawaited(_redeem(item, source)),
                            onEquip: () => unawaited(_equipBubble(item)),
                          ),
                        );
                      },
                    ),
                  ],
                  if (empty.isNotEmpty) PointsComingSoonStrip(kinds: empty),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _redeem(
    PointsCatalogItem item,
    InteractionSource source, {
    int? previousPrice,
  }) async {
    final accountRevision = _controller.accountRevision;
    if (_controller.busyItem != null) return;
    final state = _controller.stateFor(item);
    if (state.status != PointsCardStatus.redeemable) return;
    final price = state.price;
    final balance = _controller.summary?.balance;
    if (price == null || balance == null) return;
    final confirmed = await showPointsRedeemConfirm(
      context,
      item: item,
      price: price,
      balance: balance,
      slotNumber: item.isSlot ? (state.total ?? 0) + 1 : null,
      previousPrice: previousPrice,
      source: source,
      controller: _controller,
    );
    if (!confirmed ||
        !mounted ||
        !_controller.canRedeem ||
        accountRevision != _controller.accountRevision) {
      return;
    }
    final outcome = await _controller.redeem(item, price);
    if (!mounted || accountRevision != _controller.accountRevision) return;
    final look = PointsItemPresentation.forItem(item, AppStrings.of(context));
    switch (outcome) {
      case PointsRedeemed(:final balance):
        await _showSuccess(item, look, source, balance);
      case PointsRedeemRejected(code: PointsRedeemCode.priceChanged)
          when previousPrice == null:
        await _controller.refresh();
        if (!mounted) return;
        if (accountRevision != _controller.accountRevision) return;
        final updated = _controller.catalog?.items
            .where((candidate) => candidate.id == item.id)
            .firstOrNull;
        if (updated != null &&
            _controller.stateFor(updated).status ==
                PointsCardStatus.redeemable) {
          await _redeem(updated, source, previousPrice: price);
        } else {
          _snack(
            pointsRedeemMessage(
              AppStrings.of(context),
              outcome,
              name: look.name,
            ),
          );
        }
      default:
        final missing = _controller.stateFor(item).missing;
        _snack(
          pointsRedeemMessage(
            AppStrings.of(context),
            outcome,
            name: look.name,
            missing: missing,
          ),
          tone: outcome is PointsRedeemUnreachable
              ? ActionTone.warning
              : ActionTone.info,
        );
    }
  }

  Future<void> _showSuccess(
    PointsCatalogItem item,
    PointsItemPresentation look,
    InteractionSource source,
    int balance,
  ) async {
    final accountRevision = _controller.accountRevision;
    final bubble = item.kind == PointsItemKind.chatBubble;
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    int? equipRevision;
    final effect = switch ((item.kind, item.id)) {
      (PointsItemKind.visor, 'visor.nightshade-v2') =>
        PointsRedeemSuccessEffect.nightshade,
      (PointsItemKind.visor, 'visor.verdict-v2') =>
        PointsRedeemSuccessEffect.verdict,
      (PointsItemKind.visor, 'visor.nightfall-signal') =>
        PointsRedeemSuccessEffect.nightfall,
      _ => null,
    };
    final heroImage = effect == null
        ? null
        : PointsShopArt.resolve('${item.id}.hero');
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    Widget dialog(BuildContext context) {
      final wear = bubble
          ? equipment?.canEquip == true
          : widget.onWearNow != null && item.kind == PointsItemKind.visor;
      final revision = equipment?.revision;
      final showPrimary = !bubble || wear;
      return PointsRedeemSuccessCard(
        key: const ValueKey('points-redeem-success'),
        effect: effect,
        heroImage: heroImage,
        reduceMotion: reduceMotion,
        itemName: look.name,
        successLabel: shopText(context, 'redeemedStatus'),
        balanceLabel: shopText(context, 'successBalance', {
          'value': formatPoints(balance),
        }),
        secondaryLabel: shopText(context, 'later'),
        primaryLabel: showPrimary
            ? (wear ? shopText(context, 'wear') : look.useLabel)
            : null,
        onSecondary: (s) => dismissStarBridgeDialog(context, source: s),
        onPrimary: showPrimary
            ? (s) {
                if (bubble &&
                    (equipment?.canEquip != true ||
                        revision != equipment?.revision)) {
                  return;
                }
                equipRevision = revision;
                dismissStarBridgeDialog(
                  context,
                  source: s,
                  result: wear ? 'wear' : 'use',
                );
              }
            : null,
      );
    }

    final choice = await showStarBridgeDialog<String>(
      context,
      source: source,
      // Esc closes once the effect settles; the card's own full-screen
      // barrier takes outside taps, so they never reach the route barrier.
      useSuiteSurface: false,
      // The card's own focus scope must win so Esc skips while playing.
      autofocusFallback: false,
      builder: (context) => bubble && equipment != null
          ? ListenableBuilder(
              listenable: equipment,
              builder: (context, _) => dialog(context),
            )
          : dialog(context),
    );
    if (!mounted || accountRevision != _controller.accountRevision) return;
    if (choice == 'wear') {
      if (bubble) {
        if (equipRevision == equipment?.revision) await _equipBubble(item);
      } else {
        widget.onWearNow!(context, item, source);
      }
    }
    if (choice == 'use' && mounted) widget.onUse(context, item, source);
  }

  Future<void> _equipBubble(PointsCatalogItem item) async {
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    if (equipment == null) return;
    await equipPointsChatBubble(
      context,
      equipment,
      item.id,
      refreshOwned: _controller.refresh,
    );
  }

  void _snack(String message, {ActionTone? tone}) {
    if (ScaffoldMessenger.maybeOf(context) == null) return;
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(
        content: Text(message),
        duration: const Duration(seconds: 4),
        startOnVisible: true,
        tone: tone,
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      message,
      style: Theme.of(context).textTheme.bodyLarge
          ?.copyWith(color: context.tokens.colors.textSecondary),
    ),
  );
}
