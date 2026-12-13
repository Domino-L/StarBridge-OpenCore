import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/styles/points_redeem_success_palette.dart';
import 'points_redeem_success_art.dart';
import 'points_redeem_success_effect.dart';

/// A modal success surface. Place it in a full-size overlay in the client.
/// Closing the overlay and equipping the item are owned by its caller.
class PointsRedeemSuccessCard extends StatefulWidget {
  const PointsRedeemSuccessCard({
    super.key,
    this.effect,
    required this.itemName,
    required this.successLabel,
    required this.balanceLabel,
    this.primaryLabel,
    required this.secondaryLabel,
    this.onPrimary,
    required this.onSecondary,
    this.heroImage,
    this.reduceMotion = false,
  });

  static const effectDuration = Duration(
    milliseconds: PointsRedeemSuccessMotion.durationMs,
  );

  final PointsRedeemSuccessEffect? effect;
  final bool reduceMotion;
  final String itemName;
  final String successLabel;
  final String balanceLabel;
  final String? primaryLabel;
  final String secondaryLabel;
  final ValueChanged<InteractionSource>? onPrimary;
  final ValueChanged<InteractionSource> onSecondary;
  final ImageProvider? heroImage;

  @override
  State<PointsRedeemSuccessCard> createState() =>
      _PointsRedeemSuccessCardState();
}

class _PointsRedeemSuccessCardState extends State<PointsRedeemSuccessCard>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: PointsRedeemSuccessCard.effectDuration,
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPlayback();
  }

  @override
  void didUpdateWidget(PointsRedeemSuccessCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effect != widget.effect ||
        oldWidget.reduceMotion != widget.reduceMotion) {
      _syncPlayback(restart: true);
    }
  }

  void _syncPlayback({bool restart = false}) {
    final reduceMotion =
        widget.reduceMotion ||
        MediaQuery.disableAnimationsOf(context) ||
        InteractionScope.of(context).reduceMotion;
    if (widget.effect == null || reduceMotion) {
      if (!_controller.isCompleted) _finish();
    } else if (restart || _controller.isDismissed) {
      _controller.forward(from: 0);
    }
  }

  void _finish() => _controller.value = 1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
    autofocus: true,
    onKeyEvent: (_, event) {
      // Esc skips a playing effect; once settled a fresh press falls through
      // so the dialog route closes the card. Repeats from a held key are
      // swallowed, so holding the skip press never also closes the card.
      if (event.logicalKey != LogicalKeyboardKey.escape) {
        return KeyEventResult.ignored;
      }
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (event is KeyDownEvent && _controller.value < 1) {
        _finish();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    },
    child: AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final playing = _controller.value < 1;
        final motion = PointsRedeemSuccessMotion(
          widget.effect,
          _controller.value,
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            ModalBarrier(dismissible: false, color: motion.scrim),
            SafeArea(
              minimum: const EdgeInsets.all(16),
              child: Center(
                child: SingleChildScrollView(
                  clipBehavior: playing ? Clip.none : Clip.hardEdge,
                  child: Semantics(
                    scopesRoute: true,
                    namesRoute: true,
                    explicitChildNodes: true,
                    label: '${widget.successLabel} ${widget.itemName}',
                    child: Transform(
                      key: const ValueKey('redeem-success-motion'),
                      alignment: Alignment.center,
                      transform: Matrix4.diagonal3Values(
                        motion.scale,
                        motion.scale,
                        1,
                      )..setEntry(1, 3, motion.drop),
                      child: _buildSurface(context, playing, motion),
                    ),
                  ),
                ),
              ),
            ),
            if (playing)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _finish,
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _buildSurface(
    BuildContext context,
    bool playing,
    PointsRedeemSuccessMotion motion,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final effect = motion.effect;
    return SizedBox(
      width:
          (effect == null ? 560 : 1050) + 2 * PointsRedeemSuccessPainter.margin,
      child: CustomPaint(
        painter: PointsRedeemSuccessPainter(
          effect: effect,
          progress: motion.progress,
          scheme: scheme,
        ),
        child: Padding(
          padding: const EdgeInsets.all(PointsRedeemSuccessPainter.margin),
          child: Material(
            type: MaterialType.transparency,
            child: effect == null
                ? _standardContent(context, playing)
                : _visorContent(context, playing, effect, motion),
          ),
        ),
      ),
    );
  }

  Widget _standardContent(BuildContext context, bool playing) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final typography = theme.textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            widget.successLabel,
            style: typography.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            widget.itemName,
            textAlign: TextAlign.center,
            style: typography.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.balanceLabel,
            style: typography.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 16),
          _actions(playing),
        ],
      ),
    );
  }

  Widget _visorContent(
    BuildContext context,
    bool playing,
    PointsRedeemSuccessEffect effect,
    PointsRedeemSuccessMotion motion,
  ) {
    final type = Theme.of(context).textTheme;
    final night = effect != PointsRedeemSuccessEffect.verdict;
    final (ink, glow) = switch (effect) {
      PointsRedeemSuccessEffect.nightshade => (
        PointsRedeemSuccessPalette.nightWhite,
        PointsRedeemSuccessPalette.nightRed,
      ),
      PointsRedeemSuccessEffect.verdict => (
        PointsRedeemSuccessPalette.verdictWhite,
        PointsRedeemSuccessPalette.verdictCool,
      ),
      PointsRedeemSuccessEffect.nightfall => (
        PointsRedeemSuccessPalette.nightfallWhite,
        PointsRedeemSuccessPalette.nightfallYellow,
      ),
    };
    const start = PointsRedeemSuccessMotion.contentMs;
    return Padding(
      padding: const EdgeInsets.fromLTRB(36, 32, 36, 25),
      child: Column(
        children: [
          Column(
            children: [
              if (widget.heroImage case final image?)
                PointsRedeemSuccessArt(
                  key: const ValueKey('redeem-success-art'),
                  image: image,
                  motion: motion,
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Opacity(
                      key: const ValueKey('redeem-success-title'),
                      opacity: motion.phase(start, 2380, Curves.easeOutCubic),
                      child: Column(
                        children: [
                          Text(
                            widget.itemName,
                            textAlign: TextAlign.center,
                            style: type.headlineLarge?.copyWith(
                              fontSize: 40,
                              fontWeight: FontWeight.w700,
                              color: ink,
                              letterSpacing: night ? 3 : 1.5,
                              shadows: [
                                Shadow(
                                  color: glow.withValues(
                                    alpha: night ? 0.68 : 0.65,
                                  ),
                                  offset: night
                                      ? Offset.zero
                                      : const Offset(0, -1),
                                  blurRadius: night ? 9 : 5,
                                ),
                              ],
                            ),
                          ),
                          if (!night)
                            const ColoredBox(
                              color: PointsRedeemSuccessPalette.verdictRed,
                              child: SizedBox(width: 62, height: 1),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 5),
                    Opacity(
                      opacity: motion.phase(2240, 2490, Curves.easeOutCubic),
                      child: Text(
                        widget.successLabel,
                        textAlign: TextAlign.center,
                        style: type.titleSmall?.copyWith(
                          color: ink.withValues(alpha: 0.83),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Opacity(
                      opacity: motion.phase(2370, 2610, Curves.easeOutCubic),
                      child: Text(
                        widget.balanceLabel,
                        textAlign: TextAlign.center,
                        style: type.bodyMedium?.copyWith(
                          color: ink.withValues(alpha: 0.68),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 28, 0),
            child: Opacity(
              opacity: motion.phase(
                2500,
                PointsRedeemSuccessMotion.durationMs.toDouble(),
                Curves.easeOutCubic,
              ),
              child: _actions(playing),
            ),
          ),
        ],
      ),
    );
  }

  Widget _actions(bool playing) => Wrap(
    // Mount the enabled button faces on the final frame without a second fade.
    key: ValueKey(playing),
    alignment: WrapAlignment.center,
    spacing: 12,
    runSpacing: 8,
    children: [
      StarBridgeActionButton(
        controlKey: const ValueKey('points-success-close'),
        kind: StarBridgeActionKind.quiet,
        autofocus: !playing && widget.onPrimary == null,
        onActivate: playing ? null : widget.onSecondary,
        minHeight: 42,
        child: Text(widget.secondaryLabel),
      ),
      if (widget.primaryLabel case final label?)
        StarBridgeActionButton(
          controlKey: const ValueKey('points-success-use'),
          kind: StarBridgeActionKind.primary,
          autofocus: !playing,
          onActivate: playing ? null : widget.onPrimary,
          minHeight: 42,
          child: Text(label),
        ),
    ],
  );
}
