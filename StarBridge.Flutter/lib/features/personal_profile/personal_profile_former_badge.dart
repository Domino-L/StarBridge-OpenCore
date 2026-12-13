import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../hangar/local_hangar_copy.dart';

/// The "曾拥有" mark of a formerly owned favourite. The list row has always
/// shown it; user 11-22 (D36) asked for the same mark on the picture cards,
/// on the owner's page and the visitor page alike.
class ProfileFormerBadge extends StatelessWidget {
  const ProfileFormerBadge({required this.runtimeId, super.key});

  final String runtimeId;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      key: Key('profile-former-$runtimeId'),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: tokens.colors.warning.withValues(alpha: .12),
        borderRadius: tokens.shape.small,
      ),
      child: Text(
        LocalHangarCopy(context).formerlyOwned,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: tokens.colors.warning),
      ),
    );
  }
}
