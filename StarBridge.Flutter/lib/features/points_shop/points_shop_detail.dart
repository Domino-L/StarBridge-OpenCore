import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/appearance/appearance_scope.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../chat_bubble_appearance/chat_bubble_equipment.dart';
import 'points_shop_band_card.dart';
import 'points_shop_buy.dart';
import 'points_shop_card.dart';
import 'points_shop_controller.dart';
import 'points_shop_gallery.dart';
import 'points_shop_mine.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

/// Null outcome means the user chose an already owned item.
typedef PointsDetailResult = ({
  PointsCatalogItem item,
  InteractionSource source,
  PointsRedeemOutcome? outcome,
  int? equipmentRevision,
});

class PointsShopDetail extends StatefulWidget {
  const PointsShopDetail({
    required this.item,
    required this.controller,
    required this.accountRevision,
    required this.now,
    required this.equipment,
    required this.visors,
    required this.canWear,
    super.key,
  });
  final PointsCatalogItem item;
  final PointsShopController controller;
  final int accountRevision;
  final DateTime Function() now;
  final ChatBubbleEquipment? equipment;
  final PointsVisorSwitch? visors;
  final bool canWear;
  @override
  State<PointsShopDetail> createState() => _PointsShopDetailState();
}

class _PointsShopDetailState extends State<PointsShopDetail> {
  PointsShopController get shop => widget.controller;
  int? previous;
  PointsCardState? pending;
  Timer? _readingTimer;
  bool _readingStuck = false;

  void _trackReading(bool reading) {
    if (!reading) {
      _readingTimer?.cancel();
      _readingTimer = null;
      _readingStuck = false;
    } else {
      // Keep the elapsed timer until pending clears, even across retries.
      _readingTimer ??= Timer(const Duration(seconds: 10), () {
        if (mounted) setState(() => _readingStuck = true);
      });
    }
  }

  @override
  void dispose() {
    _readingTimer?.cancel();
    super.dispose();
  }

  bool get current =>
      widget.accountRevision == shop.accountRevision &&
      shop.phase != PointsShopPhase.signedOut;
  PointsCatalogItem? get latest => shop.catalog?.items
      .where((e) => e.id == widget.item.id && e.kind == widget.item.kind)
      .firstOrNull;

  String? _blocked(PointsCatalogItem item) {
    if (item.kind == PointsItemKind.chatBubble) {
      final equipment = widget.equipment;
      if (equipment == null || !equipment.canEquip) return 'bubbleUnavailable';
      if (equipment.busy) return 'mineBubbleBusy';
      if (equipment.selection.itemId == item.id) return 'bubbleEquipped';
    }
    if (item.kind == PointsItemKind.visor) {
      if (widget.visors?.worn == item.id) return 'mineWorn';
      return widget.visors?.blockedReason(item.id);
    }
    return null;
  }

  Future<void> _activate(
    PointsCatalogItem item,
    PointsCardState shown,
    InteractionSource source,
  ) async {
    if (!mounted ||
        pending != null ||
        !current ||
        shop.busyItem != null ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    final updated = latest;
    if (updated == null) return;
    final state = shop.stateFor(updated);
    if (state.status != shown.status ||
        state.price != shown.price ||
        (previous != null && state.price == previous) ||
        state.total != shown.total) {
      setState(() {
        if (state.price != shown.price) previous = shown.price;
      });
      return;
    }
    if (pointsOwnedLike(state.status) ||
        state.status == PointsCardStatus.atLimit) {
      if (_blocked(item) != null) return;
      dismissStarBridgeDialog<PointsDetailResult>(
        context,
        source: source,
        result: (
          item: item,
          source: source,
          outcome: null,
          equipmentRevision: widget.equipment?.revision,
        ),
      );
      return;
    }
    final price = state.price;
    if (state.status != PointsCardStatus.redeemable ||
        !shop.canRedeem ||
        price == null ||
        shop.summary == null) {
      return;
    }
    setState(() => pending = state);
    final outcome = await shop.redeem(updated, price);
    if (!mounted || !current || ModalRoute.isCurrentOf(context) != true) return;
    if (outcome case PointsRedeemRejected(
      code: PointsRedeemCode.priceChanged,
    )) {
      // Do not offer the rejected price again if the catalog read failed.
      setState(() {
        previous = price;
        pending = null;
      });
      return;
    }
    dismissStarBridgeDialog<PointsDetailResult>(
      context,
      source: source,
      result: (
        item: updated,
        source: source,
        outcome: outcome,
        equipmentRevision: null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([shop, widget.equipment, widget.visors]),
    builder: (context, _) {
      if (!current) {
        _trackReading(false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.isCurrentOf(context) == true) {
            dismissStarBridgeDialog(context);
          }
        });
        return const SizedBox.shrink();
      }
      final updated = latest;
      final item = updated ?? widget.item;
      final state =
          pending ??
          (updated == null
              ? const PointsCardState(PointsCardStatus.unavailable)
              : shop.stateFor(item));
      final size = MediaQuery.sizeOf(context);
      final background = item.kind == PointsItemKind.background;
      final width = (size.width - 48).clamp(
        600.0,
        background ? 1480.0 : 1120.0,
      );
      final height = (size.height - 120).clamp(
        480.0,
        background ? 920.0 : 720.0,
      );
      final tokens = context.tokens;
      final gallery = PointsShopGallery(item: item, state: state);
      final info = _info(context, item, state);
      return PopScope<PointsDetailResult>(
        canPop: pending == null,
        child: Center(
          child: Material(
            color: tokens.surfaces.raised.fill,
            borderRadius: tokens.shape.medium,
            clipBehavior: Clip.antiAlias,
            elevation: 12,
            child: SizedBox(
              key: const ValueKey('points-shop-detail'),
              width: width,
              height: height,
              child: LayoutBuilder(
                builder: (context, box) {
                  if (box.maxWidth < 600) {
                    return Column(
                      children: [
                        Expanded(flex: 2, child: gallery),
                        Expanded(
                          flex: 3,
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: tokens.space.lg,
                            ),
                            child: info,
                          ),
                        ),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(child: gallery),
                      Container(
                        width: width < 1000 ? 290 : 340,
                        padding: const EdgeInsets.fromLTRB(4, 28, 24, 24),
                        child: info,
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _info(
    BuildContext context,
    PointsCatalogItem item,
    PointsCardState state,
  ) {
    final tokens = context.tokens;
    final look = shop.lookFor(item, AppStrings.of(context));
    final category = pointsShelfTitle(context, item.kind);
    final use =
        pointsOwnedLike(state.status) ||
        state.status == PointsCardStatus.atLimit;
    final busy = pending != null || shop.busyItem != null;
    final price = state.price;
    final balance = shop.summary?.balance;
    final short = state.status == PointsCardStatus.short;
    final blocked = use ? _blocked(item) : null;
    _trackReading(blocked == 'mineVisorReading');
    final awaitingPrice =
        previous != null && !use && (price == null || previous == price);
    final enabled =
        !busy &&
        !awaitingPrice &&
        (use
            ? blocked == null
            : state.status == PointsCardStatus.redeemable && balance != null);
    final muted = TextStyle(color: tokens.colors.textSecondary);
    final warning = TextStyle(
      color: tokens.colors.warning,
      fontWeight: FontWeight.w700,
    );
    // 使用中 / 已装备 / 正在读取… is a state and labels the button; any other block
    // keeps the action label greyed and gives its reason once below.
    final stateLabel = switch (blocked) {
      'mineWorn' || 'bubbleEquipped' => blocked,
      'mineVisorReading' when !_readingStuck => blocked,
      _ => null,
    };
    final reason = stateLabel == null && !_readingStuck ? blocked : null;
    final action = switch (state.status) {
      _ when busy => shopText(context, 'busy'),
      _ when awaitingPrice => shopText(context, 'retryLater'),
      _ when stateLabel != null => shopText(context, stateLabel),
      _ when use =>
        item.kind == PointsItemKind.chatBubble ||
                item.kind == PointsItemKind.visor && widget.canWear
            ? shopText(context, 'wear')
            : look.useLabel,
      PointsCardStatus.short => shopText(context, 'missing', {
        'value': formatPoints(state.missing!),
      }),
      PointsCardStatus.retryLater => shopText(
        context,
        item.isSlot ? 'backfillSlot' : 'retryLater',
      ),
      PointsCardStatus.redeemable when price != null && balance != null =>
        shopText(context, 'redeemPoints', {'value': formatPoints(price)}),
      _ => shopText(context, state.notLive ? 'notLive' : 'unavailable'),
    };
    Widget row(String label, int value, {bool strong = false}) => Row(
      children: [
        Expanded(child: Text(shopText(context, label), style: muted)),
        Text(
          formatPoints(value),
          style: TextStyle(
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
    final slots = state.total == null
        ? null
        : shopText(context, 'slots', {
            'total': state.total,
            'max': item.max ?? 5,
          });
    final hint = item.kind == PointsItemKind.background && !use
        ? pointsBackgroundHint(context, item)
        : null;
    final catalog = shop.catalog;
    final bundle = catalog?.bundleFor(item.id);
    final matchingVisors = {
      if (item.kind == PointsItemKind.chatBubble && bundle != null)
        for (final id in catalog!.bundles[bundle] ?? const <String>[])
          if (id.startsWith('visor.'))
            if (pointsItemPresentations[id.replaceFirst('-legacy', '-v2')]
                case final visor?)
              shopText(context, visor.name),
    };
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Text(category, style: muted),
        Text(
          look.name,
          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800),
        ),
        if (item.kind == PointsItemKind.background)
          Text(
            shopText(context, 'imageCount', {'n': item.wallpapers.length}),
            style: muted,
          ),
        if (slots != null)
          Text(
            price == null
                ? slots
                : shopText(context, 'nextSlot', {
                    'slots': slots,
                    'next': state.total! + 1,
                  }),
            style: muted,
          ),
        if (look.blurb.isNotEmpty && look.blurb != category)
          Text(look.blurb, style: muted.copyWith(height: 1.5)),
        if (matchingVisors.isNotEmpty)
          Text(
            shopText(context, 'bundleVisor', {
              'name': matchingVisors.join(' / '),
            }),
            style: muted,
          ),
        if (item.isBundleOffer && state.showsDiscount(item))
          Text(
            pointsDiscountBadge(
              context,
              item,
              bundleDiscount: catalog?.bundleDiscount,
            ),
            style: muted,
          ),
        if (hint != null) Text(hint, style: muted),
      ],
    );
    final purchase = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        if (awaitingPrice)
          Text(shopText(context, 'priceChanged'), style: warning)
        else if (previous != null && price != null && !use) ...[
          Text(shopText(context, 'changedQuestion'), style: warning),
          Text(
            shopText(context, 'changedDetail', {
              'name': look.name,
              'old': formatPoints(previous!),
              'value': formatPoints(price),
            }),
            style: TextStyle(color: tokens.colors.warning),
          ),
        ],
        if (!awaitingPrice)
          Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: PointsPriceLine(item, state),
            ),
          ),
        if (!awaitingPrice &&
            state.showsDiscount(item) &&
            (item.discountEndsAt != null ||
                item.pricePeriod != null ||
                item.discountLabelKey != null))
          PointsOfferTiming(
            period: pointsDiscountPeriod(context, item),
            end: item.discountEndsAt,
            now: widget.now,
            style: muted,
          ),
        if (!awaitingPrice &&
            !use &&
            balance != null &&
            price != null &&
            !state.notLive) ...[
          const Divider(),
          row('currentBalance', balance),
          if (short)
            Text(action, style: warning)
          else if (balance >= price)
            row('remainingBalance', balance - price, strong: true),
          Text(
            shopText(
              context,
              item.isDiscounted && price == 0
                  ? 'limitedZeroConfirm'
                  : 'nonrefundable',
            ),
            style: muted.copyWith(fontSize: 13),
          ),
        ],
        // A blocked action keeps its own label on the grey button and gives
        // its reason once, here.
        // Still reading after 10 s: same reason slot, with a retry beside it.
        if (_readingStuck)
          Row(
            spacing: tokens.space.md,
            children: [
              Expanded(
                child: Text(
                  shopText(context, 'mineVisorReadFailed'),
                  style: muted,
                ),
              ),
              StarBridgeActionButton(
                controlKey: const ValueKey('points-visor-retry'),
                kind: StarBridgeActionKind.secondary,
                onActivate: (_) => shop.refreshOwned(),
                child: Text(shopText(context, 'mineBubbleRetry')),
              ),
            ],
          )
        else if (reason != null)
          Text(shopText(context, reason), style: muted)
        else if (!awaitingPrice &&
            !_readingStuck &&
            !enabled &&
            !short &&
            !busy &&
            price != null &&
            !state.notLive &&
            stateLabel == null)
          Text(action, style: muted),
      ],
    );
    final confirm = StarBridgeActionButton(
      controlKey: const ValueKey('points-redeem-confirm-action'),
      kind: StarBridgeActionKind.primary,
      onActivate: enabled ? (source) => _activate(item, state, source) : null,
      child: Text(
        action,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              primary: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 16,
                  children: [description, purchase],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
        Row(
          spacing: 10,
          children: [
            StarBridgeActionButton(
              controlKey: const ValueKey('points-redeem-cancel'),
              autofocus: true,
              onActivate: pending != null
                  ? null
                  : (s) => dismissStarBridgeDialog(context, source: s),
              child: Text(shopText(context, 'close')),
            ),
            Expanded(
              // 兑换与变价再确认用固定色，已拥有的使用操作仍跟节日。
              child: !use ? HolidayColorExempt(child: confirm) : confirm,
            ),
          ],
        ),
      ],
    );
  }
}

/// Words shown after a redemption attempt (snack bar / inline notice).
String pointsRedeemMessage(
  AppStrings strings,
  PointsRedeemOutcome outcome, {
  required String name,
  int? missing,
}) => switch (outcome) {
  PointsRedeemed() => pointsText(strings, 'redeemed', {'name': name}),
  PointsRedeemUnreachable(:final notLive) => pointsText(
    strings,
    notLive ? 'notLive' : 'unconfirmed',
  ),
  PointsRedeemRejected(:final code) => switch (code) {
    PointsRedeemCode.insufficient =>
      missing == null
          ? pointsText(strings, 'insufficient')
          : pointsText(strings, 'missing', {'value': formatPoints(missing)}),
    PointsRedeemCode.priceChanged => pointsText(strings, 'priceChanged'),
    PointsRedeemCode.alreadyOwned => pointsText(strings, 'alreadyOwned', {
      'name': name,
    }),
    PointsRedeemCode.limitReached => pointsText(strings, 'limitReached'),
    PointsRedeemCode.backfillPending ||
    PointsRedeemCode.giftUnavailable => pointsText(strings, 'retryLater'),
  },
};
