import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';

/// The line between the conversation and the message box. Dragging it up or
/// down changes how tall the message box is (user 12-12, WG1-6).
class ChatComposerResizeHandle extends StatelessWidget {
  const ChatComposerResizeHandle({required this.onDrag, super.key});

  /// Called with the pointer's vertical movement; up is negative.
  final ValueChanged<double> onDrag;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeRow,
      child: GestureDetector(
        key: const Key('chat-composer-resize'),
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) => onDrag(details.delta.dy),
        child: SizedBox(
          height: 11,
          child: Stack(
            alignment: Alignment.center,
            children: [
              const Divider(height: 1),
              Container(
                width: 28,
                height: 3,
                decoration: BoxDecoration(
                  color: tokens.colors.textSecondary.withValues(alpha: .45),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
