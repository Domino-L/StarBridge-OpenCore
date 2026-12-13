import 'package:flutter/material.dart';

import '../../design_system/styles/marketplace_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_identity_avatar.dart';
import 'marketplace_trade_chat_copy.dart';

/// Peer avatar with the SCM presence dot (online / away / offline).
class TradeChatAvatar extends StatelessWidget {
  const TradeChatAvatar(
    this.name,
    this.online, {
    this.avatar,
    this.size = 36,
    super.key,
  });
  final String name;
  final Object? online;
  final String? avatar;
  final double size;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final status = (online as num?)?.toInt();
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        fit: StackFit.expand,
        children: [
          MarketplaceIdentityAvatar(name, avatar: avatar),
          if (status != null)
            Positioned(
              right: -3,
              bottom: -3,
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: status == 1
                      ? t.colors.success
                      : status == 2
                      ? MarketplacePalette.attention
                      : t.colors.textDisabled,
                  border: Border.all(color: t.surfaces.panel.fill, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

String tradeChatPresence(BuildContext context, Object? online) =>
    switch ((online as num?)?.toInt()) {
      1 => chatText(context, '在线'),
      2 => chatText(context, '离开'),
      0 => chatText(context, '离线'),
      _ => '',
    };
