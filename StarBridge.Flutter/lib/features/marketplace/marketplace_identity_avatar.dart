import 'package:flutter/material.dart';

import '../../design_system/styles/marketplace_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/remote_image.dart';
import 'marketplace_surfaces.dart';

class MarketplaceIdentityAvatar extends StatelessWidget {
  const MarketplaceIdentityAvatar(this.name, {this.avatar, super.key});

  final String name;
  final String? avatar;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(6));
    final source = avatar;
    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: MarketplacePalette.artBackdrop,
              border: Border.all(color: marketLine(context)),
              borderRadius: radius,
            ),
            child: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: context.tokens.colors.textSecondary,
              ),
            ),
          ),
          if (source != null && source.startsWith('https://'))
            RemoteImage(
              source,
              fit: BoxFit.cover,
              cacheWidth: 84,
              kind: RemoteImageResourceKind.avatar,
              followRedirects: false,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }
}
