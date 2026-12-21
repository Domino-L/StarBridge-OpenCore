import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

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
