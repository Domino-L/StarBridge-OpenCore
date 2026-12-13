import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/points_coin_mark.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/points_shop_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_shop_controller.dart';
import 'points_shop_models.dart';
import 'points_shop_presentation.dart';

class PointsDiscountBadge extends StatelessWidget {
  const PointsDiscountBadge({
    required this.item,
    this.bundleDiscount,
    super.key,
  });

  final PointsCatalogItem item;
  final int? bundleDiscount;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const ShapeDecoration(
      color: PointsShopPalette.offerRed,
      shape: StadiumBorder(),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Text(
        pointsDiscountBadge(context, item, bundleDiscount: bundleDiscount),
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: Colors.black, fontWeight: FontWeight.w800),
      ),
    ),
  );
}

/// Aligns the price and primary action along the trailing edge.
class PointsPurchaseActions extends StatelessWidget {
  const PointsPurchaseActions({
    required this.item,
    required this.state,
    required this.button,
    this.inline = false,
    this.showOfferTiming = false,
    this.now = DateTime.now,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final Widget button;
  final bool inline;
  final bool showOfferTiming;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final secondary = text.bodySmall?.copyWith(
      color: Colors.white.withValues(alpha: 0.65),
    );
    final discounted = state.showsDiscount(item);
    final price = switch (state.status) {
      PointsCardStatus.redeemable ||
      PointsCardStatus.busy ||
      PointsCardStatus.short ||
      PointsCardStatus.unavailable => state.price,
      _ => null,
    };
    final priceMark = price == null
        ? null
        : FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: tokens.space.sm,
              children: [
                if (discounted)
                  _CrossedOutPrice(
                    price: item.regularPrice!,
                    style: text.headlineMedium?.copyWith(
                      fontSize: 22,
                      color: inline
                          ? tokens.colors.textSecondary
                          : secondary?.color,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                PointsCoinMark(
                  size: inline ? 22 : 26,
                  color: tokens.colors.accent,
                ),
                Text(
                  formatPoints(price),
                  style: text.headlineMedium?.copyWith(
                    fontSize: 28,
                    color: inline ? tokens.colors.textPrimary : Colors.white,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: tokens.space.sm,
      children: [
        if (priceMark != null) Flexible(child: priceMark),
        button,
      ],
    );
    if (inline) return actions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      spacing: tokens.space.xs,
      children: [
        if (showOfferTiming && discounted)
          _PointsOfferTiming(
            period: pointsDiscountPeriod(context, item),
            end: item.discountEndsAt,
            now: now,
            style: secondary,
          ),
        actions,
      ],
    );
  }
}

class _CrossedOutPrice extends StatelessWidget {
  const _CrossedOutPrice({required this.price, this.style});

  final int price;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      Text(formatPoints(price), style: style),
      const Positioned(
        left: 0,
        right: 0,
        child: ColoredBox(
          key: ValueKey('points-offer-strike'),
          color: PointsShopPalette.offerRed,
          child: SizedBox(height: 2.5),
        ),
      ),
    ],
  );
}

class PointsPurchaseStatus extends StatelessWidget {
  const PointsPurchaseStatus({
    required this.item,
    required this.state,
    this.onArt = true,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final bool onArt;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.bodySmall;
    final slot = item.isSlot && state.total != null
        ? shopText(context, 'slots', {'total': state.total, 'max': item.max})
        : null;
    final (label, warning) = switch (state.status) {
      PointsCardStatus.redeemable || PointsCardStatus.busy => (
        slot == null
            ? null
            : shopText(context, 'nextSlot', {
                'slots': slot,
                'next': state.total! + 1,
              }),
        false,
      ),
      PointsCardStatus.short => (
        shopText(context, 'missing', {'value': formatPoints(state.missing!)}),
        true,
      ),
      PointsCardStatus.unavailable => (
        shopText(context, state.notLive ? 'notLive' : 'unavailable'),
        false,
      ),
      PointsCardStatus.retryLater => (
        shopText(context, item.isSlot ? 'backfillSlot' : 'retryLater'),
        true,
      ),
      PointsCardStatus.atLimit => (slot ?? shopText(context, 'atLimit'), false),
      PointsCardStatus.owned => (shopText(context, 'owned'), false),
      PointsCardStatus.ownedByDefault => (
        shopText(context, 'defaultOwned'),
        false,
      ),
    };
    if (label == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(top: context.tokens.space.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.status == PointsCardStatus.retryLater && slot != null)
            Text(slot, maxLines: 1, overflow: TextOverflow.ellipsis),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: warning
                ? text?.copyWith(
                    color: context.tokens.colors.warning,
                    fontWeight: FontWeight.w600,
                  )
                : text?.copyWith(
                    color: onArt
                        ? Colors.white70
                        : context.tokens.colors.textSecondary,
                  ),
          ),
        ],
      ),
    );
  }
}

class _PointsOfferTiming extends StatefulWidget {
  const _PointsOfferTiming({
    required this.period,
    required this.end,
    required this.now,
    this.style,
  });

  final String period;
  final DateTime? end;
  final DateTime Function() now;
  final TextStyle? style;

  @override
  State<_PointsOfferTiming> createState() => _PointsOfferTimingState();
}

class _PointsOfferTimingState extends State<_PointsOfferTiming> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _PointsOfferTiming oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.end != oldWidget.end || widget.now != oldWidget.now) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final remaining = widget.end?.difference(widget.now()) ?? Duration.zero;
    if (remaining <= Duration.zero) return;
    const minute = Duration(minutes: 1);
    _timer = Timer(remaining < minute ? remaining : minute, () {
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String? _countdown(BuildContext context) {
    final remaining = widget.end?.difference(widget.now()) ?? Duration.zero;
    if (remaining <= Duration.zero) return null;
    final (key, values) = switch (remaining) {
      _ when remaining.inDays > 0 => (
        'discountDaysHours',
        {'days': remaining.inDays, 'hours': remaining.inHours % 24},
      ),
      _ when remaining.inHours > 0 => (
        'discountHoursMinutes',
        {'hours': remaining.inHours, 'minutes': remaining.inMinutes % 60},
      ),
      _ => ('discountMinutes', {'minutes': math.max(1, remaining.inMinutes)}),
    };
    return shopText(context, key, values);
  }

  @override
  Widget build(BuildContext context) {
    final countdown = _countdown(context);
    return Text(
      [widget.period, ?countdown].join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: widget.style,
    );
  }
}

/// The square action at the bottom-right corner, its bottom-left corner cut
/// at 45° like the client's primary buttons. Redeem shows the coin; owned
/// items show an arrow to where they are used.
class PointsBuyButton extends StatefulWidget {
  const PointsBuyButton({
    required this.item,
    required this.state,
    required this.useLabel,
    required this.onRedeem,
    required this.onUse,
    this.size = 52,
    super.key,
  });

  final PointsCatalogItem item;
  final PointsCardState state;
  final String useLabel;
  final ValueChanged<InteractionSource> onRedeem;
  final ValueChanged<InteractionSource> onUse;
  final double size;

  @override
  State<PointsBuyButton> createState() => _PointsBuyButtonState();
}

class _PointsBuyButtonState extends State<PointsBuyButton> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final PointsBuyButton(:item, :state, :useLabel, :onRedeem, :onUse, :size) =
        widget;
    final tokens = context.tokens;
    final status = state.status;
    final redeem =
        status == PointsCardStatus.redeemable ||
        status == PointsCardStatus.busy ||
        status == PointsCardStatus.short ||
        status == PointsCardStatus.unavailable;
    final use =
        status == PointsCardStatus.owned ||
        status == PointsCardStatus.ownedByDefault ||
        status == PointsCardStatus.atLimit;
    if (!redeem && !use) return SizedBox.square(dimension: size);
    final enabled = status == PointsCardStatus.redeemable || use;
    final fill = !enabled
        ? tokens.colors.textPrimary.withValues(alpha: 0.10)
        : redeem
        ? tokens.colors.accent
        : tokens.colors.textPrimary.withValues(alpha: 0.12);
    final ink = !enabled
        ? tokens.colors.textDisabled
        : redeem
        ? tokens.colors.onAccent
        : Colors.white;
    final label = switch (status) {
      PointsCardStatus.busy => shopText(context, 'busy'),
      PointsCardStatus.unavailable => shopText(
        context,
        state.notLive ? 'notLive' : 'unavailable',
      ),
      PointsCardStatus.short => shopText(context, 'missing', {
        'value': formatPoints(state.missing ?? 0),
      }),
      _ when use => useLabel,
      _ => shopText(context, 'redeemPoints', {
        'value': formatPoints(state.price ?? 0),
      }),
    };
    final key = ValueKey(
      '${redeem ? 'points-redeem' : 'points-use'}-${item.id}',
    );
    final shape = _CutCornerBorder(cut: size * 0.28);
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: ListenableBuilder(
          listenable: _focus,
          builder: (_, button) => DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: shape.copyWith(
                side: enabled && _focus.hasFocus
                    ? BorderSide(color: ink, width: 2)
                    : BorderSide.none,
              ),
            ),
            child: button,
          ),
          child: ClipPath(
            clipper: ShapeBorderClipper(shape: shape),
            child: StarBridgeActionButton(
              controlKey: key,
              focusNode: _focus,
              semanticLabel: label,
              onActivate: enabled ? (redeem ? onRedeem : onUse) : null,
              padding: EdgeInsets.zero,
              minHeight: size,
              nativeStyle: ButtonStyle(
                padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                backgroundColor: WidgetStatePropertyAll(fill),
                foregroundColor: WidgetStatePropertyAll(ink),
                shape: WidgetStatePropertyAll(shape),
              ),
              child: status == PointsCardStatus.busy
                  ? SizedBox.square(
                      dimension: size * 0.36,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: ink,
                      ),
                    )
                  : redeem
                  ? PointsCoinMark(size: size * 0.5, color: ink)
                  : StarBridgeIcon(
                      StarBridgeIconSemantic.forward,
                      size: size * 0.42,
                      color: ink,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rounded square with the bottom-left corner cut at 45°.
class _CutCornerBorder extends OutlinedBorder {
  const _CutCornerBorder({required this.cut, super.side});

  final double cut;

  Path _path(Rect r) {
    const radius = 4.0;
    final c = math.min(cut, math.min(r.width, r.height) / 2);
    return Path()
      ..moveTo(r.left + radius, r.top)
      ..lineTo(r.right - radius, r.top)
      ..quadraticBezierTo(r.right, r.top, r.right, r.top + radius)
      ..lineTo(r.right, r.bottom - radius)
      ..quadraticBezierTo(r.right, r.bottom, r.right - radius, r.bottom)
      ..lineTo(r.left + c, r.bottom)
      ..lineTo(r.left, r.bottom - c)
      ..lineTo(r.left, r.top + radius)
      ..quadraticBezierTo(r.left, r.top, r.left + radius, r.top)
      ..close();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.width));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width == 0) return;
    canvas.drawPath(_path(rect), side.toPaint());
  }

  @override
  _CutCornerBorder copyWith({BorderSide? side}) =>
      _CutCornerBorder(cut: cut, side: side ?? this.side);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  ShapeBorder scale(double t) =>
      _CutCornerBorder(cut: cut * t, side: side.scale(t));
}
