import 'package:flutter/material.dart';

import '../../../design_system/tokens/starbridge_tokens.dart';

class SpaceRoomDialogFeedback extends StatelessWidget {
  const SpaceRoomDialogFeedback(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          key: const Key('space-room-error'),
          style: TextStyle(color: colors.danger),
        ),
      ),
    );
  }
}
