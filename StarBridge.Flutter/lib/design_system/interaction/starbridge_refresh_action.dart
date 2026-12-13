import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../icons/icon_semantic.dart';
import '../icons/starbridge_icon.dart';
import '../tokens/starbridge_tokens.dart';
import 'starbridge_native_icon_action.dart';

/// The one refresh control: a 34 px icon target with the refresh glyph, the
/// achievements centre's approved look. Pages used to mix text buttons,
/// outlined icon buttons and plain "刷新" links (12-03 feedback 11).
///
/// - [refreshing]: grey and inert, the hint says it is refreshing. The page's
///   own read indicator shows the wait, so the glyph does not animate (and
///   nothing runs under reduced motion).
/// - [unavailableReason]: grey and inert, and the hint says why (never hidden).
/// The caller owns the read; this widget only presents and forwards the tap.
class StarBridgeRefreshAction extends StatelessWidget {
  const StarBridgeRefreshAction({
    required this.label,
    required this.onRefresh,
    this.refreshing = false,
    this.refreshingLabel,
    this.unavailableReason,
    this.controlKey,
    super.key,
  });

  /// Hint and reader text, e.g. "刷新通知".
  final String label;
  final ValueChanged<InteractionSource>? onRefresh;
  final bool refreshing;

  /// Hint while [refreshing]; falls back to [label].
  final String? refreshingLabel;

  /// Shown as the hint when refreshing is not possible right now.
  final String? unavailableReason;
  final Key? controlKey;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final reason = unavailableReason;
    final enabled = !refreshing && reason == null && onRefresh != null;
    final hint = refreshing ? refreshingLabel ?? label : reason ?? label;
    final size = tokens.icons.small;
    return StarBridgeNativeIconAction(
      controlKey: controlKey,
      label: hint,
      semanticLabel: hint == label ? label : '$label · $hint',
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
      onActivate: enabled ? onRefresh : null,
      icon: StarBridgeIcon(StarBridgeIconSemantic.refresh, size: size),
    );
  }
}
