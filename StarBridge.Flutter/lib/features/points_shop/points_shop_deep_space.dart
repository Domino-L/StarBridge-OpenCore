import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// D377 "深空" look for the points shop home: a layered deep-space ground
/// with self-drawn stars and two faint nebulae, a glow behind the featured
/// item, cut-corner shelf titles, tier edge light on cards and terminal-style
/// rail panels. Everything is painted once; nothing animates.
class PointsDeepSpaceBackdrop extends StatelessWidget {
  const PointsDeepSpaceBackdrop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(
            key: const ValueKey('points-deep-space'),
            painter: PointsDeepSpacePainter(
              ground: tokens.surfaces.ground.fill,
              accent: tokens.colors.accent,
              info: tokens.colors.info,
              star: tokens.colors.textPrimary,
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class PointsDeepSpacePainter extends CustomPainter {
  PointsDeepSpacePainter({
    required this.ground,
    required this.accent,
    required this.info,
    required this.star,
  });

  final Color ground, accent, info, star;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.lerp(ground, accent, 0.10)!,
            ground,
            Color.lerp(ground, Colors.black, 0.45)!,
          ],
          stops: const [0, 0.45, 1],
        ).createShader(rect),
    );
    for (final (at, reach, color, alpha) in [
      (const Offset(0.72, 0.12), 0.6, accent, 0.26),
      (const Offset(0.18, 0.78), 0.5, info, 0.14),
    ]) {
      final center = Offset(size.width * at.dx, size.height * at.dy);
      final radius = size.longestSide * reach;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: alpha),
              color.withValues(alpha: 0),
            ],
          ).createShader(Rect.fromCircle(center: center, radius: radius)),
      );
    }
    // Fixed seed: the same sky on every paint.
    final random = math.Random(74);
    final dot = Paint();
    for (var i = 0; i < 340; i++) {
      final at = Offset(
        random.nextDouble() * size.width,
        random.nextDouble() * size.height,
      );
      final big = random.nextDouble() < 0.08;
      dot.color = star.withValues(
        alpha: big ? 0.6 : 0.14 + random.nextDouble() * 0.22,
      );
      canvas.drawCircle(at, big ? 1.3 : 0.7, dot);
    }
  }

  @override
  bool shouldRepaint(PointsDeepSpacePainter old) =>
      old.ground != ground ||
      old.accent != accent ||
      old.info != info ||
      old.star != star;
}

/// Accent glow around the featured item.
class PointsDeepHeroGlow extends StatelessWidget {
  const PointsDeepHeroGlow({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: tokens.shape.medium,
        boxShadow: [
          BoxShadow(
            color: tokens.colors.accent.withValues(alpha: 0.38),
            blurRadius: 36,
            spreadRadius: 1,
          ),
          BoxShadow(
            color: tokens.colors.accent.withValues(alpha: 0.16),
            blurRadius: 120,
            spreadRadius: 12,
          ),
        ],
      ),
      child: child,
    );
  }
}

/// Shelf title: a cut-corner label and a line fading out to the right.
class PointsDeepSectionTitle extends StatelessWidget {
  const PointsDeepSectionTitle(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = context.tokens.colors.accent;
    return Row(
      children: [
        ClipPath(
          clipper: const _CutCorner(),
          child: ColoredBox(
            color: accent.withValues(alpha: 0.18),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 22, 6),
              child: Text(
                label,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1.5),
              ),
            ),
          ),
        ),
        Expanded(
          child: Container(
            height: 1,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  accent.withValues(alpha: 0.55),
                  accent.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CutCorner extends CustomClipper<Path> {
  const _CutCorner();

  @override
  Path getClip(Size size) => Path()
    ..moveTo(0, 0)
    ..lineTo(size.width - 10, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(0, size.height)
    ..close();

  @override
  bool shouldReclip(_CutCorner old) => false;
}

/// Tier edge light drawn over a card.
class PointsDeepCardEdge extends StatelessWidget {
  const PointsDeepCardEdge({
    required this.tier,
    required this.child,
    super.key,
  });

  final Color tier;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shape = context.tokens.shape.medium;
    // The glow sits behind the opaque card so only its outside shows; the
    // foreground keeps just the line, so art and text are never tinted.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(color: tier.withValues(alpha: 0.14), blurRadius: 18),
        ],
      ),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: shape,
          border: Border.all(color: tier.withValues(alpha: 0.45)),
        ),
        child: child,
      ),
    );
  }
}

/// Clips a vertical scroll view only at its top and bottom, so glows on
/// full-width items fade into the page padding instead of ending on a
/// straight cut at the column's sides.
class PointsDeepSideBleed extends CustomClipper<Rect> {
  const PointsDeepSideBleed();

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(-size.width, 0, size.width * 2, size.height);

  @override
  bool shouldReclip(PointsDeepSideBleed old) => false;
}

/// Rail panel as an account terminal: accent bar on the left (heavier on the
/// first panel) and a light strip along the top.
class PointsDeepRailPanel extends StatelessWidget {
  const PointsDeepRailPanel({
    required this.child,
    this.first = false,
    super.key,
  });

  final Widget child;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final panel = tokens.surfaces.panel;
    final accent = tokens.colors.accent;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.lerp(
          panel.fill,
          Colors.black,
          0.25,
        )!.withValues(alpha: 0.82),
        border: Border(
          left: BorderSide(color: accent, width: first ? 3 : 1),
          top: BorderSide(color: panel.border),
          right: BorderSide(color: panel.border),
          bottom: BorderSide(color: panel.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 3,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  accent.withValues(alpha: 0.6),
                  accent.withValues(alpha: 0),
                ],
              ),
            ),
          ),
          Padding(padding: EdgeInsets.all(tokens.space.md), child: child),
        ],
      ),
    );
  }
}
