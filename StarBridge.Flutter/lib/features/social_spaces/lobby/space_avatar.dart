import 'package:flutter/material.dart';

import '../../../design_system/components/starbridge_avatar.dart';
import '../../../shared/remote_image.dart';

/// A Core or lobby avatar with a fallback for missing or failed images.
class SpaceAvatar extends StatelessWidget {
  const SpaceAvatar({
    required this.name,
    this.link,
    this.size = 32,
    this.showInitial = true,
    this.markImage = true,
    super.key,
  });

  final String name;
  final String? link;
  final double size;
  final bool showInitial;

  /// False for a repeated summary face (the room header), so the member
  /// list's own image stays the one 'space-avatar-image'.
  final bool markImage;

  @override
  Widget build(BuildContext context) {
    final source = link;
    final initial = showInitial
        ? (name.trim().isEmpty ? '?' : name.trim())
        : null;
    // The app's one avatar frame (D791 rounded square). Only https images;
    // without one (or when it fails) the frame shows the initial or glyph.
    return ExcludeSemantics(
      child: StarBridgeAvatar(
        size: size,
        initial: initial,
        image: source == null || !source.startsWith('https://')
            ? null
            : SizedBox.square(
                dimension: size,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    StarBridgeAvatar(size: size, initial: initial),
                    RemoteImage(
                      source,
                      key: markImage ? const Key('space-avatar-image') : null,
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
