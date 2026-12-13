import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/icons/points_coin_mark.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/surfaces/slanted_border.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'points_balance.dart';
import 'points_intro_store.dart';
import '../../app/localization/app_strings.dart';
import 'points_intro_tip.dart';

/// Title bar entry to the exchange shop (D205): coin mark and the player's
/// own balance, icon only in narrow windows. Gains roll the number and hang
/// a "+N" tag under the capsule (the bar sits on the window's top edge);
/// spending, recovery from a stale read and reduced motion swap at once.
class PointsBalanceCapsule extends StatefulWidget {
  const PointsBalanceCapsule({
    required this.source,
    this.iconOnly = false,
    this.onOpen,
    this.onSignIn,
    this.intro,
    super.key,
  });

  final PointsBalanceSource source;
  final bool iconOnly;
  final VoidCallback? onOpen;

  /// Signed out: the capsule stays, dimmed, and leads here instead.
  final VoidCallback? onSignIn;

  /// Shows the one-time "这是你的公民点数" tip when the store says unseen.
  final PointsIntroStore? intro;

  @override
  State<PointsBalanceCapsule> createState() => _PointsBalanceCapsuleState();
}

class _PointsBalanceCapsuleState extends State<PointsBalanceCapsule>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grant = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  final _link = LayerLink();
  final _gainPortal = OverlayPortalController();
  final _tipPortal = OverlayPortalController();
  late PointsBalanceState _state = widget.source.state.value;
  int? _from;
  var _hover = false;
  var _focused = false;
  var _introChecked = false;

  @override
  void initState() {
    super.initState();
    widget.source.state.addListener(_changed);
    _grant.addStatusListener((status) {
      if (status == AnimationStatus.completed && _gainPortal.isShowing) {
        _gainPortal.hide();
        _from = null;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_maybeIntro()),
    );
  }

  @override
  void didUpdateWidget(PointsBalanceCapsule old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      old.source.state.removeListener(_changed);
      widget.source.state.addListener(_changed);
      _changed();
    }
  }

  @override
  void dispose() {
    widget.source.state.removeListener(_changed);
    _grant.dispose();
    super.dispose();
  }

  void _changed() {
    final previous = _state;
    final next = widget.source.state.value;
    final onScreen = _onScreen(previous);
    setState(() => _state = next);
    if (next is! PointsBalanceKnown && _tipPortal.isShowing) {
      _tipPortal.hide();
    }
    final reduce = resolveStarBridgeInteraction(context).reduceMotion;
    final gain =
        previous is PointsBalanceKnown &&
        !previous.stale &&
        next is PointsBalanceKnown &&
        !next.stale &&
        onScreen != null &&
        next.balance > previous.balance;
    if (!gain || reduce) {
      _grant.value = 1;
      _from = null;
      if (_gainPortal.isShowing) _gainPortal.hide();
    } else {
      // A gain during a roll continues from the number on screen.
      _from = onScreen;
      _gainPortal.show();
      _grant.forward(from: 0);
    }
    unawaited(_maybeIntro());
  }

  /// The number currently drawn for [state], mid-roll included.
  int? _onScreen(PointsBalanceState state) {
    if (state is! PointsBalanceKnown) return null;
    final from = _from;
    if (from == null || !_grant.isAnimating) return state.balance;
    final roll = Curves.easeOutCubic.transform(
      (_grant.value / 0.5).clamp(0.0, 1.0),
    );
    return (from + (state.balance - from) * roll).round();
  }

  Future<void> _maybeIntro() async {
    final intro = widget.intro;
    final state = _state;
    if (_introChecked || intro == null || state is! PointsBalanceKnown) return;
    _introChecked = true;
    if (await intro.seen() || !mounted || _state is! PointsBalanceKnown) return;
    _tipPortal.show();
  }

  void _dismissIntro() {
    if (_tipPortal.isShowing) _tipPortal.hide();
    unawaited(widget.intro?.markSeen());
  }

  VoidCallback? get _action =>
      _state is PointsBalanceSignedOut ? widget.onSignIn : widget.onOpen;

  void _open() {
    if (_tipPortal.isShowing) _dismissIntro();
    _action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state is PointsBalanceHidden) return const SizedBox.shrink();
    final strings = AppStrings.of(context);
    final balance = state is PointsBalanceKnown
        ? formatPointsBalance(state.balance)
        : null;
    final message = switch (state) {
      PointsBalanceSignedOut() => strings.text('points.capsule.signedOut'),
      PointsBalanceKnown(stale: true) =>
        strings.text('points.capsule.stale').replaceAll('{balance}', balance!),
      PointsBalanceKnown() =>
        strings
            .text('points.capsule.tooltip')
            .replaceAll('{balance}', balance!),
      _ => strings.text('points.capsule.unreadable'),
    };
    final label = state is PointsBalanceSignedOut
        ? strings.text('points.capsule.signedOutLabel')
        : balance == null
        ? message
        : strings.text('points.capsule.label').replaceAll('{balance}', balance);
    final action = _action;
    final capsule = AnimatedBuilder(
      animation: _grant,
      builder: (context, _) => _capsule(context, state),
    );
    return OverlayPortal(
      controller: _tipPortal,
      overlayLocation: OverlayChildLocation.rootOverlay,
      overlayChildBuilder: (_) =>
          PointsIntroTip(link: _link, onDismiss: _dismissIntro),
      child: OverlayPortal(
        controller: _gainPortal,
        overlayLocation: OverlayChildLocation.rootOverlay,
        overlayChildBuilder: (_) => _GainTag(
          link: _link,
          animation: _grant,
          amount: state is PointsBalanceKnown && _from != null
              ? state.balance - _from!
              : 0,
        ),
        child: CompositedTransformTarget(
          link: _link,
          child: Tooltip(
            message: message,
            child: Semantics(
              button: action != null,
              label: label,
              excludeSemantics: true,
              onTap: action == null ? null : _open,
              child: MouseRegion(
                cursor: action == null
                    ? MouseCursor.defer
                    : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hover = true),
                onExit: (_) => setState(() => _hover = false),
                child: FocusableActionDetector(
                  enabled: action != null,
                  onShowFocusHighlight: (value) =>
                      setState(() => _focused = value),
                  actions: {
                    ActivateIntent: CallbackAction<ActivateIntent>(
                      onInvoke: (_) {
                        _open();
                        return null;
                      },
                    ),
                  },
                  // Without an action the capsule is only a readout: no
                  // gesture detector, so the top bar keeps dragging over it.
                  child: action == null
                      ? capsule
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _open,
                          child: capsule,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _capsule(BuildContext context, PointsBalanceState state) {
    final tokens = context.tokens;
    final height = tokens.density.controlHeight - tokens.stroke.strong * 2;
    final known = state is PointsBalanceKnown ? state : null;
    final dim = known == null || known.stale;
    final t = _grant.value;
    final rolling = _from != null && _grant.isAnimating && known != null;
    final shown = _onScreen(state);
    final glow = rolling ? math.sin(math.pi * (t / 0.7).clamp(0.0, 1.0)) : 0.0;
    final accent = tokens.colors.accent;
    final ink = dim ? tokens.colors.textSecondary : accent;
    final fill = _hover && _action != null
        ? tokens.surfaces.selected.fill
        : Color.lerp(
            tokens.colors.textPrimary.withValues(alpha: 0.055),
            accent.withValues(alpha: 0.16),
            glow,
          )!;
    final mark = PointsCoinMark(
      size: tokens.icons.medium * (widget.iconOnly ? 1 : 0.82),
      color: ink,
      glow: glow,
    );
    return Container(
      key: const Key('top-points-capsule'),
      height: height,
      constraints: BoxConstraints(minWidth: height),
      padding: EdgeInsets.symmetric(
        horizontal: widget.iconOnly ? 0 : tokens.space.sm + 2,
      ),
      decoration: ShapeDecoration(
        color: fill,
        shape: SlantedBorder(
          side: BorderSide(
            color: _focused
                ? tokens.colors.focusRing
                : Color.lerp(
                    tokens.colors.textPrimary.withValues(alpha: 0.10),
                    accent.withValues(alpha: 0.85),
                    glow,
                  )!,
            width: _focused ? tokens.stroke.focusWidth : tokens.stroke.hairline,
          ),
        ),
      ),
      alignment: Alignment.center,
      child: widget.iconOnly
          ? mark
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                mark,
                SizedBox(width: tokens.space.xs),
                Text(
                  shown != null
                      ? formatPointsBalance(shown)
                      : state is PointsBalanceSignedOut
                      ? AppStrings.of(context)
                            .text('points.capsule.signedOutShort')
                      : '—',
                  key: const Key('top-points-balance'),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: dim
                        ? tokens.colors.textSecondary
                        : _hover && _action != null
                        ? accent
                        : tokens.colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  ),
                ),
              ],
            ),
    );
  }
}

/// "+N" hanging just under the capsule: drops in, holds, then fades.
class _GainTag extends StatelessWidget {
  const _GainTag({
    required this.link,
    required this.animation,
    required this.amount,
  });

  final LayerLink link;
  final Animation<double> animation;
  final int amount;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // The overlay hands down full-screen constraints; size to the text.
    return UnconstrainedBox(
      alignment: Alignment.topLeft,
      child: CompositedTransformFollower(
        link: link,
        targetAnchor: Alignment.bottomCenter,
        followerAnchor: Alignment.topCenter,
        showWhenUnlinked: false,
        child: IgnorePointer(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final t = animation.value;
              final opacity = t < 0.15
                  ? t / 0.15
                  : t > 0.75
                  ? (1 - t) / 0.25
                  : 1.0;
              final drop = Curves.easeOutCubic.transform(
                (t / 0.3).clamp(0.0, 1.0),
              );
              return Opacity(
                opacity: opacity.clamp(0.0, 1.0),
                child: Transform.translate(
                  offset: Offset(0, 2 + 6 * drop),
                  child: child,
                ),
              );
            },
            child: Container(
              key: const Key('top-points-gain'),
              padding: EdgeInsets.symmetric(
                horizontal: tokens.space.xs + 2,
                vertical: 2,
              ),
              decoration: ShapeDecoration(
                color: tokens.surfaces.chrome.fill,
                shape: SlantedBorder(
                  side: BorderSide(
                    color: tokens.colors.accent.withValues(alpha: 0.6),
                    width: tokens.stroke.hairline,
                  ),
                ),
              ),
              child: Text(
                '+${formatPointsBalance(amount)}',
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: tokens.colors.accent,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
