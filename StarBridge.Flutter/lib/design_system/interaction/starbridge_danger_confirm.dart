import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../icons/standard_icon.dart';
import 'starbridge_action_button.dart';
import 'starbridge_checkbox_tile.dart';
import 'starbridge_dialog.dart';

/// Asks before a dangerous action (remove, block, kick, delete, cancel).
/// Resolves true only when the red action button was used; Cancel, Esc and
/// a barrier click all resolve false.
///
/// * [title] is a question ("移除好友？"), [message] the consequence in one or
///   two sentences, [actionLabel] the verb on the red button ("移除好友"),
///   never "OK".
/// * [target] optionally shows who or what is affected (avatar and name, an
///   item or ship name) in a tinted box.
/// * [acknowledgement] adds a checkbox ("我已了解，移交后不能撤回") that must
///   be ticked before the red button works; use it for actions that affect a
///   whole organization and cannot be undone.
/// * Focus starts on Cancel, so Enter right away does not confirm.
Future<bool> showStarBridgeDangerConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String actionLabel,
  InteractionSource? source,
  Widget? target,
  String? acknowledgement,
  String? cancelLabel,
}) async {
  final result = await showStarBridgeDialog<bool>(
    context,
    source: source,
    autofocusFallback: false,
    builder: (context) => StarBridgeDangerConfirm(
      title: title,
      message: message,
      actionLabel: actionLabel,
      target: target,
      acknowledgement: acknowledgement,
      cancelLabel: cancelLabel,
    ),
  );
  return result ?? false;
}

/// The dialog body of [showStarBridgeDangerConfirm]; public for tests and for
/// callers that already own a dialog route.
class StarBridgeDangerConfirm extends StatefulWidget {
  const StarBridgeDangerConfirm({
    required this.title,
    required this.message,
    required this.actionLabel,
    this.target,
    this.acknowledgement,
    this.cancelLabel,
    super.key,
  });

  final String title, message, actionLabel;
  final Widget? target;
  final String? acknowledgement, cancelLabel;

  @override
  State<StarBridgeDangerConfirm> createState() =>
      _StarBridgeDangerConfirmState();
}

class _StarBridgeDangerConfirmState extends State<StarBridgeDangerConfirm> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final palette = InteractionScope.of(context).palette;
    final danger = palette.danger;
    final text = Theme.of(context).textTheme;
    final ready = widget.acknowledgement == null || _acknowledged;
    final target = widget.target;
    final acknowledgement = widget.acknowledgement;
    return AlertDialog(
      key: const ValueKey('starbridge-danger-confirm'),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: danger),
      ),
      titlePadding: EdgeInsets.zero,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            key: const ValueKey('starbridge-danger-confirm-bar'),
            height: 3,
            child: ColoredBox(color: danger),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
            child: Row(
              children: [
                StandardIcon(
                  StandardIconSemantic.warningAmber,
                  size: 20,
                  color: danger,
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(widget.title)),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (target != null)
              Container(
                key: const ValueKey('starbridge-danger-confirm-target'),
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: danger.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: target,
              ),
            Text(
              widget.message,
              style: text.bodyMedium?.copyWith(color: palette.textSecondary),
            ),
            if (acknowledgement != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: StarBridgeCheckboxTile(
                  controlKey: const ValueKey(
                    'starbridge-danger-confirm-acknowledge',
                  ),
                  value: _acknowledged,
                  label: acknowledgement,
                  onChanged: (value) => setState(() => _acknowledged = value),
                ),
              ),
          ],
        ),
      ),
      actions: [
        StarBridgeActionButton(
          controlKey: const ValueKey('starbridge-danger-confirm-cancel'),
          kind: StarBridgeActionKind.secondary,
          autofocus: true,
          onActivate: (source) =>
              dismissStarBridgeDialog(context, source: source, result: false),
          child: Text(
            widget.cancelLabel ??
                MaterialLocalizations.of(context).cancelButtonLabel,
          ),
        ),
        StarBridgeActionButton(
          controlKey: const ValueKey('starbridge-danger-confirm-action'),
          kind: StarBridgeActionKind.danger,
          onActivate: ready
              ? (source) => dismissStarBridgeDialog(
                  context,
                  source: source,
                  result: true,
                )
              : null,
          child: Text(widget.actionLabel),
        ),
      ],
    );
  }
}
