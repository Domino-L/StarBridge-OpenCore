import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// The visitor actions while the relationship with the profile's owner is
/// unknown: the greyed actions, then one line naming what could not be read
/// and a retry (board 12-03; the menu overlay's own page says the same).
class ProfileVisitorSocialStatus extends StatelessWidget {
  const ProfileVisitorSocialStatus({
    required this.actions,
    required this.message,
    required this.retry,
    super.key,
  });

  final Widget actions, retry;
  final String message;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    mainAxisSize: MainAxisSize.min,
    children: [
      actions,
      const SizedBox(height: 4),
      Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            message,
            key: const ValueKey('profile-visitor-social-status'),
            style: TextStyle(
              fontSize: 12,
              color: context.tokens.colors.warning,
            ),
          ),
          retry,
        ],
      ),
    ],
  );
}
