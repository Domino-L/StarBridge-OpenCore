import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_refresh_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'notification_inbox_controller.dart';

/// The light popup form of 通知中心 (D573/D574: the top-bar window is a
/// list, not a small copy of the page). 待处理 first, then 最近, compact
/// rows. The window is the only notifications view now: one compact select
/// (全部 / 未读 / 待处理 / categories) heads the list, and the Windows
/// notifications card sits on top until answered. Older history loads at the
/// end of the list (D622).
class NotificationPopupView extends StatelessWidget {
  const NotificationPopupView({
    required this.controller,
    required this.items,
    required this.filter,
    this.notice,
    required this.text,
    required this.row,
    required this.notes,
    required this.state,
    required this.empty,
    required this.viewport,
    required this.pager,
    super.key,
  });

  final NotificationInboxController controller;

  /// The rows the select lets through (all items when 全部).
  final List<InboxItem> items;
  final Widget filter;

  /// The Windows notifications card, until it is answered.
  final Widget? notice;
  final String Function(String cn, String tw, String en) text;
  final Widget Function(InboxItem item) row;
  final List<Widget> notes;

  /// Signed out / failed / loading, or null when the list shows.
  final Widget? state;
  final Widget empty;
  final Key viewport;

  /// 加载更多 / history-limit rows from the page, after the list (D622).
  final List<Widget> pager;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final c = controller;
    final onlyState = notice == null && notes.isEmpty && items.isEmpty;
    final Widget? lone = !onlyState
        ? null
        : state ?? (c.ready && !c.busy && pager.isEmpty ? empty : null);
    // D578–D581: kinds another place owns are records: never 待处理/unread.
    bool reminds(InboxItem x) => NotificationInboxController.reminds(x);
    final todo = items
        .where(
          (x) => x.available && x.priority == 'action_required' && reminds(x),
        )
        .toList();
    final recent = items.where((x) => !todo.contains(x)).toList();
    final unread = c.items.where((x) => !x.read && reminds(x)).toList();
    Widget section(String label, Key key) => Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: t.colors.textSecondary,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 32,
          child: Row(
            children: [
              const SizedBox(width: 8),
              filter,
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  unread.isEmpty
                      ? text('没有未读', '沒有未讀', 'Nothing unread')
                      : text(
                          '${unread.length} 条未读',
                          '${unread.length} 則未讀',
                          '${unread.length} unread',
                        ),
                  key: const Key('notification-popup-unread'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: t.colors.textSecondary),
                ),
              ),
              const Spacer(),
              StarBridgeActionButton(
                controlKey: const Key('notification-mark-all-read'),
                kind: StarBridgeActionKind.quiet,
                minHeight: 26,
                onActivate: unread.isEmpty || c.busy
                    ? null
                    : (_) => c.markRead(unread),
                child: Text(text('全部已读', '全部已讀', 'Mark all read')),
              ),
              StarBridgeRefreshAction(
                controlKey: const Key('notification-refresh'),
                label: text('刷新', '重新整理', 'Refresh'),
                refreshing: c.busy,
                refreshingLabel: text('正在刷新…', '正在重新整理…', 'Refreshing…'),
                onRefresh: (_) => c.refresh(),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: t.surfaces.floating.border),
        Expanded(
          // A state that is the whole page (no items, notes or pager) gets
          // the full area so the shared card can sit in its centre.
          child: lone != null
              ? KeyedSubtree(key: viewport, child: lone)
              : ListView(
                  key: viewport,
                  padding: const EdgeInsets.only(bottom: 8),
                  children: [
                    if (notice != null)
                      Padding(
                        key: const Key('notification-popup-notice'),
                        padding: const EdgeInsets.fromLTRB(10, 10, 10, 2),
                        child: notice,
                      ),
                    ...notes,
                    if (state != null)
                      Padding(padding: const EdgeInsets.all(12), child: state)
                    else if (c.ready && items.isEmpty && !c.busy) ...[
                      Padding(padding: const EdgeInsets.all(12), child: empty),
                      // Review P2: a first page that was all skipped can still have
                      // more; the main window shows the pager here too.
                      ...pager,
                    ] else ...[
                      if (todo.isNotEmpty) ...[
                        section(
                          '${text('待处理', '待處理', 'Action required')} · ${todo.length}',
                          const Key('notification-popup-todo'),
                        ),
                        for (final item in todo) row(item),
                      ],
                      if (recent.isNotEmpty) ...[
                        section(
                          text('最近', '最近', 'Recent'),
                          const Key('notification-popup-recent'),
                        ),
                        for (final item in recent) row(item),
                      ],
                      ...pager,
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}
