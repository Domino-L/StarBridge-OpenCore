import 'package:flutter/material.dart';

import '../../../design_system/icons/standard_icon.dart';
import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../../shared/remote_image.dart';

/// A Core or lobby avatar with a fallback for missing or failed images.
class SpaceAvatar extends StatelessWidget {
  const SpaceAvatar({
    required this.name,
    this.link,
    this.size = 32,
    this.showInitial = true,
    super.key,
  });

  final String name;
  final String? link;
  final double size;
  final bool showInitial;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    final source = link;
    final fallback = Container(
      alignment: Alignment.center,
      color: colors.textSecondary.withValues(alpha: .18),
      child: showInitial
          ? Text(
              name.trim().isEmpty
                  ? '?'
                  : name.trim().characters.first.toUpperCase(),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: colors.textSecondary,
              ),
            )
          : StandardIcon(
              StandardIconSemantic.person,
              size: size * .56,
              color: colors.textSecondary,
            ),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size / 2),
        child: SizedBox.square(
          dimension: size,
          child: source == null || !source.startsWith('https://')
              ? fallback
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    fallback,
                    RemoteImage(
                      source,
                      key: const Key('space-avatar-image'),
                      fit: BoxFit.cover,
                      cacheWidth: (size * 2).round(),
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}
