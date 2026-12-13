import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// The mark shown for a notification category.
StarBridgeIconSemantic notificationCategoryIcon(String category) =>
    switch (category) {
      'trade' => StarBridgeIconSemantic.marketplace,
      'tradeChat' => StarBridgeIconSemantic.messages,
      'social' => StarBridgeIconSemantic.friends,
      'fleet' => StarBridgeIconSemantic.community,
      'activities' => StarBridgeIconSemantic.activity,
      'room' => StarBridgeIconSemantic.room,
      'safety' => StarBridgeIconSemantic.privacy,
      _ => StarBridgeIconSemantic.notifications,
    };

/// One named action at the end of an inbox row ("查看申请", "打开对话").
typedef NoticeRowAction = ({
  String label,
  Key key,
  bool primary,
  ValueChanged<InteractionSource>? onActivate,
});

/// Inbox row (D574 A): unread dot, category mark, title, "category · body",
/// time and named actions. [compact] is the light popup (two lines, actions
/// under the text); otherwise actions sit at the row end.
class NotificationInboxRow extends StatelessWidget {
  const NotificationInboxRow({
    required this.title,
    required this.body,
    required this.categoryLabel,
    required this.categoryColor,
    required this.categoryIcon,
    required this.time,
    required this.unread,
    required this.actions,
    this.onOpen,
    this.unavailableReason,
    this.expanded = false,
    this.onToggleExpanded,
    this.compact = false,
    this.rowKey,
    this.openKey,
    super.key,
  });

  final String title, body, categoryLabel, time;
  final Color categoryColor;
  final StarBridgeIconSemantic categoryIcon;
  final bool unread, compact;
  final List<NoticeRowAction> actions;

  /// Row click: open the destination (and mark read). Null keeps the row
  /// readable; a click then only marks it read through [onOpen]'s owner.
  final ValueChanged<InteractionSource>? onOpen;

  /// Shown in place of the actions when the item can no longer be acted on.
  final String? unavailableReason;
  final bool expanded;
  final VoidCallback? onToggleExpanded;
  final Key? rowKey, openKey;

  /// A row with nowhere to go (no named action) opens in place to show the
  /// whole title and body (review P2 P1-3: the text is otherwise cut).
  bool get _expandable => actions.isEmpty;

  @override
  Widget build(BuildContext context) {
    if (onToggleExpanded != null) {
      return _build(
        context,
        _expandable && expanded,
        _expandable ? onToggleExpanded : null,
      );
    }
    return _RowExpansion(
      enabled: _expandable,
      builder: (open, toggle) => _build(context, open, toggle),
    );
  }

  Widget _build(BuildContext context, bool open, VoidCallback? toggle) {
    final t = context.tokens;
    final c = t.colors;
    final buttons = unavailableReason != null
        ? Text(
            unavailableReason!,
            style: TextStyle(fontSize: 12, color: c.textSecondary),
          )
        : actions.isEmpty
        ? null
        : Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final a in actions)
                StarBridgeActionButton(
                  controlKey: a.key,
                  kind: a.primary
                      ? StarBridgeActionKind.primary
                      : StarBridgeActionKind.secondary,
                  minHeight: compact ? 26 : 30,
                  padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
                  onActivate: a.onActivate,
                  child: Text(a.label),
                ),
            ],
          );
    final titleStyle = TextStyle(
      fontSize: compact ? 12.5 : 13.5,
      height: 1.3,
      fontWeight: unread ? FontWeight.w700 : FontWeight.w400,
      color: unread ? c.textPrimary : c.textSecondary,
    );
    final subStyle = TextStyle(
      fontSize: compact ? 11.5 : 12,
      height: 1.3,
      color: c.textSecondary,
    );
    final mark = compact
        ? Padding(
            padding: const EdgeInsets.only(top: 2),
            child: StarBridgeIcon(categoryIcon, size: 15, color: categoryColor),
          )
        : Container(
            width: 30,
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: categoryColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(t.shape.radiusSmall),
            ),
            child: StarBridgeIcon(categoryIcon, size: 16, color: categoryColor),
          );
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: open ? null : 1,
                overflow: open ? TextOverflow.clip : TextOverflow.ellipsis,
                style: titleStyle,
              ),
            ),
            const SizedBox(width: 8),
            Text(time, style: subStyle.copyWith(fontSize: 11.5)),
            if (toggle != null) ...[
              const SizedBox(width: 4),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: t.motion.pointerMicro,
                child: StarBridgeIcon(
                  StarBridgeIconSemantic.menuDown,
                  key: const Key('notification-row-expand'),
                  size: 12,
                  color: c.textSecondary,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(categoryLabel, style: subStyle.copyWith(color: categoryColor)),
            if (body.isNotEmpty) ...[
              Text(' · ', style: subStyle),
              Expanded(
                child: Text(
                  body,
                  maxLines: open ? null : (compact ? 1 : 2),
                  overflow: open ? TextOverflow.clip : TextOverflow.ellipsis,
                  style: subStyle,
                ),
              ),
            ],
          ],
        ),
        if (buttons != null && compact) ...[const SizedBox(height: 6), buttons],
      ],
    );
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 14,
        vertical: compact ? 7 : 10,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 8,
            height: compact ? 20 : 30,
            child: unread
                ? Center(
                    child: Container(
                      key: const Key('notification-unread-dot'),
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: AttentionBadgePalette.background,
                        shape: BoxShape.circle,
                      ),
                    ),
                  )
                : null,
          ),
          SizedBox(width: compact ? 4 : 8),
          mark,
          SizedBox(width: compact ? 8 : 12),
          Expanded(child: text),
          if (buttons != null && !compact) ...[
            const SizedBox(width: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: buttons,
            ),
          ],
        ],
      ),
    );
    return Container(
      key: rowKey,
      decoration: BoxDecoration(
        color: unread ? c.accent.withValues(alpha: 0.05) : null,
        border: Border(
          bottom: BorderSide(
            color: t.surfaces.panel.border.withValues(alpha: 0.6),
          ),
        ),
      ),
      child: StarBridgeActionRow(
        controlKey: openKey,
        baseRadius: 0,
        inheritContentStyle: true,
        semanticLabel: '$title\n$categoryLabel\n$time',
        onActivate: onOpen == null && toggle == null
            ? null
            : (_, source) {
                toggle?.call();
                onOpen?.call(source);
              },
        child: content,
      ),
    );
  }
}

class _RowExpansion extends StatefulWidget {
  const _RowExpansion({required this.enabled, required this.builder});
  final bool enabled;
  final Widget Function(bool open, VoidCallback? toggle) builder;
  @override
  State<_RowExpansion> createState() => _RowExpansionState();
}

class _RowExpansionState extends State<_RowExpansion> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => widget.builder(
    widget.enabled && _open,
    widget.enabled ? () => setState(() => _open = !_open) : null,
  );
}
