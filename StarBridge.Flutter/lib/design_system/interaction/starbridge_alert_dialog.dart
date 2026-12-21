import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../controls/semantic_action_style.dart';
import '../icons/icon_semantic.dart';
import '../icons/starbridge_icon.dart';
import '../tokens/starbridge_tokens.dart';
import 'starbridge_action_button.dart';
import 'starbridge_dialog.dart';

/// One action in a [StarBridgeAlertDialog] row.
class StarBridgeDialogAction {
  const StarBridgeDialogAction({
    required this.label,
    this.onActivate,
    this.kind = StarBridgeActionKind.secondary,
    this.tone,
    this.autofocus = false,
    this.controlKey,
    this.disabledReason,
  }) : _closes = false,
       result = null;

  /// Closes the dialog with [result] (cancel-style actions).
  const StarBridgeDialogAction.close({
    required this.label,
    this.result,
    this.kind = StarBridgeActionKind.secondary,
    this.tone,
    this.autofocus = false,
    this.controlKey,
  }) : onActivate = null,
       disabledReason = null,
       _closes = true;

  final String label;

  /// Null with no [disabledReason] and not [StarBridgeDialogAction.close]:
  /// the button shows disabled.
  final ValueChanged<InteractionSource>? onActivate;
  final StarBridgeActionKind kind;

  /// Semantic colour on top of [kind] (e.g. an outlined danger button).
  final ActionTone? tone;
  final bool autofocus;
  final Key? controlKey;

  /// Shown under the actions while this one is unavailable (grey, never
  /// hidden).
  final String? disabledReason;
  bool get closes => _closes;
  final bool _closes;

  /// Returned from the dialog by a [StarBridgeDialogAction.close] action.
  final Object? result;
}

/// The design-system dialog content: the themed dialog frame, a title (with an
/// optional leading icon), a body, and a row of StarBridge buttons. Replaces
/// Material `AlertDialog` + `TextButton`/`FilledButton` actions outside the
/// design system (12-03: "buttons still use Flutter's default style").
///
/// Open it with [showStarBridgeDialog]; it is content, not a route.
class StarBridgeAlertDialog extends StatelessWidget {
  const StarBridgeAlertDialog({
    this.title,
    this.message,
    this.content,
    this.actions = const [],
    this.icon,
    this.titleTrailing,
    this.tone,
    this.maxWidth = 440,
    this.scrollable = false,
    super.key,
  }) : assert(message == null || content == null);

  final String? title;

  /// Plain body text. Use [content] for richer bodies (fields, lists).
  final String? message;
  final Widget? content;
  final List<StarBridgeDialogAction> actions;
  final StarBridgeIconSemantic? icon;

  /// Kept in the fixed title row, never scrolled away with the body: a small
  /// secondary action ("later") or a status badge.
  final Widget? titleTrailing;

  /// Icon colour; defaults to the accent.
  final Color? tone;

  /// Null lets the supplied body retain its own sizing and scrolling.
  final double? maxWidth;
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    // Works under a plain Material theme too (isolated page tests mount
    // dialogs without the StarBridge token extension).
    final tokens = Theme.of(context).extension<StarBridgeTokens>();
    final scheme = Theme.of(context).colorScheme;
    final secondaryText =
        tokens?.colors.textSecondary ?? scheme.onSurfaceVariant;
    final xs = tokens?.space.xs ?? 6, sm = tokens?.space.sm ?? 10;
    final text = Theme.of(context).textTheme;
    final glyph = icon;
    final heading = title;
    final reasons = [
      for (final a in actions)
        if (a.onActivate == null && !a.closes && a.disabledReason != null)
          a.disabledReason!,
    ];
    final body =
        content ??
        (message == null
            ? null
            : Text(
                message!,
                style: text.bodyMedium?.copyWith(color: secondaryText),
              ));
    return AlertDialog(
      scrollable: scrollable,
      title: heading == null
          ? null
          : glyph == null && maxWidth == null && titleTrailing == null
          ? Text(heading)
          : Row(
              children: [
                if (glyph != null) ...[
                  StarBridgeIcon(
                    glyph,
                    size: tokens?.icons.small ?? 20,
                    color: tone ?? tokens?.colors.accent ?? scheme.primary,
                  ),
                  SizedBox(width: xs),
                ],
                Expanded(child: Text(heading)),
                if (titleTrailing case final trailing?) ...[
                  SizedBox(width: xs),
                  trailing,
                ],
              ],
            ),
      // Unavailable actions say why under the body, never inside the action
      // row (a full-width reason there stacked the buttons; review P2).
      content: reasons.isEmpty && (body == null || maxWidth == null)
          ? body
          : ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth ?? double.infinity,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // A long body scrolls within the dialog; the reasons below
                  // keep their place (review P2).
                  if (body != null)
                    scrollable
                        ? body
                        : Flexible(child: SingleChildScrollView(child: body)),
                  if (reasons.isNotEmpty) ...[
                    if (body != null) SizedBox(height: sm),
                    Text(
                      reasons.join('\n'),
                      key: const Key('starbridge-dialog-disabled-reason'),
                      style: text.bodySmall?.copyWith(color: secondaryText),
                    ),
                  ],
                ],
              ),
            ),
      actions: [
        for (final a in actions)
          StarBridgeActionButton(
            controlKey: a.controlKey,
            kind: a.kind,
            tone: a.tone,
            autofocus: a.autofocus,
            onActivate: a.closes
                ? (source) => dismissStarBridgeDialog<Object?>(
                    context,
                    source: source,
                    result: a.result,
                  )
                : a.onActivate,
            child: Text(a.label),
          ),
      ],
    );
  }
}
