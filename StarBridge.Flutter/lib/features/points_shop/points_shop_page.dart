import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/routing/open_destination_intent.dart';
import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import 'points_chat_bubbles.dart';
import 'points_redeem_success_card.dart';
import 'points_redeem_success_motion.dart';
import 'points_shop_art.dart';
import 'points_shop_filter_bar.dart';
import 'points_shop_mine.dart';
import 'points_shop_controller.dart';
import '../../app/localization/app_strings.dart';
import '../personal_profile/profile_wallpaper_packs.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';
import 'points_shop_rail.dart';
import 'points_shop_shelves.dart';
import 'points_scope.dart';
import 'points_shop_detail.dart';

export 'points_shop_mine.dart' show PointsItemAction;

/// Below this width the rail moves above the shelves as a strip.
const pointsShopWideMinimum = 720.0;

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

class _PointsShopPageState extends State<PointsShopPage>
    implements PointsShopShelfHost {
  PointsItemKind? _tab;
  final _filters = PointsShopFilters();
  final _scroll = ScrollController(keepScrollOffset: false);
  bool _discountSelected = false;
  bool _mine = false;
  PointsShopFocus? _focus;
  final _targetKey = GlobalKey();
  String? _highlighted;
  Timer? _highlightTimer;
  bool _focusScheduled = false;

  PointsShopController get _controller => widget.controller;

  @override
  PointsShopController get controller => _controller;
  @override
  PointsItemKind? get tab => _tab;
  @override
  PointsShopFilters get filters => _filters;
  @override
  ScrollController get scroll => _scroll;
  @override
  bool get discountSelected => _discountSelected;
  @override
  bool get mine => _mine;
  @override
  PointsVisorSwitch? get visors => widget.visors;
  @override
  PointsItemAction get onUse => widget.onUse;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_shopChanged);
    _controller.tabs.addListener(_tabRestored);
    _applyRemembered();
    unawaited(_controller.refresh());
  }

  void _applyRemembered() {
    _highlightTimer?.cancel();
    _highlighted = null;
    _filters.reset();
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

  @override
  bool isOffer(PointsCatalogItem item) =>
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
    if ((_tab == PointsItemKind.small ||
            _tab == PointsItemKind.chatBubble ||
            _tab == PointsItemKind.background ||
            _tab == PointsItemKind.celebration) &&
        _controller.catalog != null &&
        _controller.shelves[_tab]!.isEmpty) {
      _tab = null;
      _filters.reset();
    }
    // Only judge against a loaded catalog: a saved tab may arrive first.
    if (_discountSelected &&
        _controller.catalog != null &&
        !_controller.shelves.values.expand((items) => items).any(isOffer)) {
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
    if (item == null) {
      const walls = PointsItemKind.background;
      final any = _controller.shelves[walls]!.isNotEmpty;
      if (any && id.startsWith('wallpapers.')) select(tab: walls);
      return;
    }
    final still =
        MediaQuery.disableAnimationsOf(context) ||
        context.tokens.motion.surfaceEnter == Duration.zero;
    _highlightTimer?.cancel();
    _toTop();
    setState(() {
      if (!isOffer(item)) _discountSelected = false;
      _tab = _discountSelected ? null : item.kind;
      _filters.reset(
        _tab == PointsItemKind.background
            ? BackgroundSection.of(item)
            : BackgroundSection.all,
      );
      _mine = false;
      _highlighted = id;
      // Opening an item counts as this run's pick; a late saved tab
      // must not move the page away from it.
      _controller.tabs.markPicked();
    });
    _reveal(id, still);
  }

  void _toTop() {
    if (_scroll.hasClients && _scroll.offset != 0) _scroll.jumpTo(0);
  }

  // Row height depends on the artwork ratio and column count. Walk
  // overlapping viewports until layout has mounted the target, then align
  // its actual box. Stop on a new selection, disposal or the end of the list.
  void _reveal(String id, bool still) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _highlighted != id || !_scroll.hasClients) return;
      final target = _targetKey.currentContext;
      if (target == null) {
        final position = _scroll.position;
        if (position.extentAfter > 0 && position.viewportDimension > 0) {
          _scroll.jumpTo(
            position.pixels +
                (position.viewportDimension * .85).clamp(
                  0,
                  position.extentAfter,
                ),
          );
          _reveal(id, still);
        } else {
          setState(() => _highlighted = null);
        }
        return;
      }
      unawaited(
        Scrollable.ensureVisible(
          target,
          alignment: 0.12,
          duration: still ? Duration.zero : const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        ),
      );
      _highlightTimer = Timer(Duration(milliseconds: still ? 2000 : 1200), () {
        if (mounted) setState(() => _highlighted = null);
      });
    });
  }

  /// One tab at a time; remembered while the app runs (D415).
  @override
  void select({
    bool mine = false,
    bool discount = false,
    PointsItemKind? tab,
    BackgroundSection section = BackgroundSection.all,
  }) {
    _toTop();
    _highlightTimer?.cancel();
    setState(() {
      _highlighted = null;
      _filters.reset(section);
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

  @override
  void filtersChanged() {
    _toTop();
    _highlightTimer?.cancel();
    setState(() => _highlighted = null);
  }

  @override
  Widget focusTarget(PointsCatalogItem item, Widget child) => DecoratedBox(
    key: _highlighted == item.id ? _targetKey : ValueKey(item.id),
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
    _scroll.dispose();
    _filters.search.dispose();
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
            ? PointsShopNotice(shopText(context, 'notLive'))
            : _content(context),
      PointsShopPhase.signedOut => StarBridgePageState.signedOut(
        body: shopText(context, 'signedOutBody'),
        onAction: (_) => Actions.invoke(
          context,
          const OpenDestinationIntent('/settings/account'),
        ),
      ),
      PointsShopPhase.unreachable || PointsShopPhase.ready => _content(context),
    },
  );

  Widget _content(BuildContext context) => ColoredBox(
    color: context.tokens.surfaces.ground.fill,
    child: LayoutBuilder(
      builder: (context, box) {
        final horizontal = box.maxWidth < pointsShopWideMinimum;
        final narrow = box.maxWidth < 1100;
        final rail = PointsShopRail(
          controller: _controller,
          tabs: navigation(context, horizontal),
          horizontal: horizontal,
        );
        final main = Expanded(
          child: Padding(
            padding: EdgeInsets.all(
              narrow ? context.tokens.space.lg : context.tokens.space.xl,
            ),
            child: LayoutBuilder(
              builder: (context, area) => buildPointsShopShelves(
                context,
                narrow: narrow,
                width: area.maxWidth,
              ),
            ),
          ),
        );
        return horizontal
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [rail, main],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: narrow ? 176 : 220, child: rail),
                  main,
                ],
              );
      },
    ),
  );

  bool _detailOpen = false;

  @override
  Future<void> openDetail(
    PointsCatalogItem item,
    InteractionSource source,
  ) async {
    if (_detailOpen || _controller.busyItem != null) return;
    final accountRevision = _controller.accountRevision;
    final equipment = ChatBubbleEquipmentScope.maybeOf(context);
    final packs = ProfileWallpaperScope.of(context);
    _detailOpen = true;
    try {
      final result = await showStarBridgeDialog<PointsDetailResult>(
        context,
        source: source,
        autofocusFallback: false,
        builder: (context) => ProfileWallpaperScope(
          port: packs,
          child: PointsShopDetail(
            item: item,
            controller: _controller,
            now: widget.now,
            accountRevision: accountRevision,
            equipment: equipment,
            visors: widget.visors,
            canWear: widget.onWearNow != null || widget.visors != null,
          ),
        ),
      );
      if (result == null ||
          !mounted ||
          accountRevision != _controller.accountRevision) {
        return;
      }
      final product = result.item;
      final look = _controller.lookFor(product, AppStrings.of(context));
      switch (result.outcome) {
        case null:
          if (product.kind == PointsItemKind.chatBubble) {
            if (equipment?.revision == result.equipmentRevision &&
                equipment?.canEquip == true) {
              await equipBubble(product);
            }
          } else if (product.kind == PointsItemKind.visor &&
              widget.onWearNow != null) {
            widget.onWearNow!(context, product, result.source);
          } else if (product.kind == PointsItemKind.visor &&
              widget.visors != null) {
            widget.visors!.wear(product.id);
          } else {
            widget.onUse(context, product, result.source);
          }
        case PointsRedeemed(:final balance):
          if (product.kind == PointsItemKind.background) {
            unawaited(
              ProfileWallpaperRefresh.redeemed(packs, product.wallpapers),
            );
          }
          await _showSuccess(product, look, result.source, balance);
        case final PointsRedeemOutcome failure:
          final missing = _controller.stateFor(product).missing;
          _snack(
            pointsRedeemMessage(
              AppStrings.of(context),
              failure,
              name: look.name,
              missing: missing != null && missing > 0 ? missing : null,
            ),
            tone: failure is PointsRedeemUnreachable
                ? ActionTone.warning
                : ActionTone.info,
          );
      }
    } finally {
      _detailOpen = false;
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
        if (equipRevision == equipment?.revision) await equipBubble(item);
      } else {
        widget.onWearNow!(context, item, source);
      }
    }
    if (choice == 'use' && mounted) widget.onUse(context, item, source);
  }

  Future<void> equipBubble(PointsCatalogItem item) async {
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
