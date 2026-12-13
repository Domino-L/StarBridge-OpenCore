import 'package:flutter/material.dart';

import '../../design_system/surfaces/light_visual_text.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_change_text.dart';

class MarketBannerStat extends StatelessWidget {
  const MarketBannerStat({
    required this.label,
    required this.value,
    this.suffix,
    this.note,
    this.valueColor,
    this.dot,
    this.small = false,
    super.key,
  });
  final String label, value;
  final String? suffix, note;
  final Color? valueColor;
  final bool? dot;
  final bool small;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final open = dot == true;
    final color = dot == null
        ? valueColor ?? t.colors.textPrimary
        : open
        ? t.colors.success
        : t.colors.textSecondary;
    final valueStyle = TextStyle(
      fontSize: small ? 15 : 20,
      height: 1.1,
      fontWeight: FontWeight.w600,
      fontFamily: small ? null : t.typography.monoFamily,
      color: color,
    );
    final suffixStyle = TextStyle(fontSize: 12, color: t.colors.textSecondary);
    Widget valueLabel() => Text.rich(
      TextSpan(
        children: [
          if (dot != null) TextSpan(text: open ? '● ' : '○ '),
          TextSpan(text: value),
          if (suffix != null) TextSpan(text: suffix, style: suffixStyle),
        ],
      ),
      maxLines: 1,
      style: valueStyle,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11.5, color: t.colors.textSecondary),
          ),
          const SizedBox(height: 3),
          // The clock and profile changes immediately show the current window.
          if (small)
            valueLabel()
          else
            MarketChangeText(
              value + (suffix ?? ''),
              numeric: true,
              style: valueStyle,
              maxLines: 1,
              settledLabel: (_) => valueLabel(),
            ),
          if (note != null) ...[
            const SizedBox(height: 3),
            Text(
              note!,
              maxLines: 1,
              overflow: fadeOverflow(context),
              softWrap: false,
              style: TextStyle(
                fontSize: 11,
                color: t.colors.textSecondary.withValues(alpha: .8),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
