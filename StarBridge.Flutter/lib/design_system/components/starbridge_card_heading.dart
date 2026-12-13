import 'package:flutter/material.dart';

import '../icons/icon_semantic.dart';
import '../icons/starbridge_icon.dart';
import '../tokens/starbridge_tokens.dart';

/// Card title used across a settings page so every card opens the same way:
/// a tinted icon tile, a title and a one-line subtitle, optional trailing.
class StarBridgeCardHeading extends StatelessWidget {
  const StarBridgeCardHeading({
    required this.semantic,
    required this.title,
    this.subtitle,
    this.color,
    this.trailing,
    super.key,
  });

  final StarBridgeIconSemantic semantic;
  final String title;
  final String? subtitle;
  final Color? color;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context).textTheme;
    final tone = color ?? t.colors.accent;
    final tile = t.density.compactControlHeight + t.space.xs;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: tile,
          height: tile,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: 0.12),
            border: Border.all(
              color: tone.withValues(alpha: 0.4),
              width: t.stroke.hairline,
            ),
            borderRadius: t.shape.small,
          ),
          child: StarBridgeIcon(semantic, size: t.icons.small, color: tone),
        ),
        SizedBox(width: t.space.sm + t.space.xxs),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.titleMedium?.copyWith(
                  color: t.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle case final text?) ...[
                SizedBox(height: t.space.xxs),
                Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.bodySmall?.copyWith(
                    color: t.colors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing case final widget?) ...[
          SizedBox(width: t.space.sm),
          widget,
        ],
      ],
    );
  }
}
