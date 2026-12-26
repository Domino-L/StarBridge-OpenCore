import '../../shared/relay_service_banner.dart';
import '../../app/routing/chat_window_entry.dart';
import '../../shared/guide/guide_empty_state.dart';
import '../../app/localization/app_strings.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../common/organization_activity_copy.dart';
import 'notification_activity_route.dart';

import '../../design_system/interaction/starbridge_compact_select.dart';
import '../settings/help_support_action.dart';
import '../common/social_read_activity.dart';

import '../../app/routing/open_destination_intent.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../../shared/diagnostics/loading_metrics.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/styles/notification_category_palette.dart';
import 'notification_context_menu.dart';
import 'notification_inbox_controller.dart';
import 'notification_inbox_notes.dart';
import 'points_notice_copy.dart';
import '../points_shop/points_scope.dart';
import '../points_shop/points_shop_presentation.dart';
import '../../design_system/components/starbridge_page_state.dart';
import 'notification_inbox_row.dart';
import 'notification_popup_view.dart';
import 'notification_time.dart';

export 'notification_activity_route.dart' show activityInboxRoute;

class NotificationInboxPage extends StatefulWidget {
  const NotificationInboxPage({
    required this.controller,
    this.openSafety,
    this.windowsNotice,
    super.key,
  });
  final NotificationInboxController controller;
  final VoidCallback? openSafety;

  /// The window's Windows notifications card (guide), until answered.
  final Widget? windowsNotice;

  @override
  State<NotificationInboxPage> createState() => _NotificationInboxPageState();
}

class _NotificationInboxPageState extends State<NotificationInboxPage> {
  final _viewport = GlobalKey();
  final _rows = <String, GlobalKey>{};
  final _expanded = <String>{}; // readKeys: references renew per read
  final _attempted = <String>{};
  int? _attemptOwner;
  Timer? _readTimer;
  late SocialReadActivityBinding _readActivity;

  // Background fetches are not reads; only the active window marks rows.
  void _readVisible() {
    if (!mounted ||
        !NativeViewportScope.isActive(context) ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.of(context)?.isCurrent == false ||
        (WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed)) {
      return;
    }
    final c = widget.controller;
    if (!c.ready ||
        c.busy ||
        c.error != null) {
      return;
    }
    if (_attemptOwner != c.accountSession) {
      if (_attemptOwner != null) _expanded.clear(); // account changed
      _attemptOwner = c.accountSession;
      _attempted.clear();
    }
    final viewport = _viewport.currentContext?.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return;
    final bounds = viewport.localToGlobal(Offset.zero) & viewport.size;
    final visible = <InboxItem>[];
    for (final item in c.items) {
      if (item.read || _attempted.contains(item.readKey)) continue;
      final row = _rows[item.reference]?.currentContext?.findRenderObject();
      if (row is! RenderBox || !row.attached || !row.hasSize) continue;
      final rect = row.localToGlobal(Offset.zero) & row.size;
      // Require meaningful content exposure, not a one-pixel edge intersection.
      final overlap = bounds.intersect(rect);
      final need = rect.height < 48 ? rect.height - 0.5 : 48; // short rows
      if (overlap.width > 0 && overlap.height >= need) visible.add(item);
    }
    if (visible.isEmpty) return;
    // Auto attempts survive rollback and row replacement; clicks call markRead.
    _attempted.addAll(visible.map((item) => item.readKey));
    unawaited(c.markRead(visible));
  }

  @override
  void dispose() {
    _readActivity.dispose();
    _readTimer?.cancel();
    super.dispose();
  }

  void _readClicked(InboxItem item) {
    unawaited(widget.controller.markRead([item]));
  }

  String filter = 'all', category = 'all';
  String t(String cn, String tw, String en) {
    final locale = Localizations.localeOf(context);
    return locale.languageCode != 'zh'
        ? en
        : locale.countryCode == 'TW'
        ? tw
        : cn;
  }

  @override
  void initState() {
    super.initState();
    _readActivity = SocialReadActivityBinding(
      widget.controller,
      () => widget.controller.busy,
      initialRead: !widget.controller.ready,
    );
    widget.controller.refresh(reuseFresh: true);
    _readTimer = Timer.periodic(
      const Duration(milliseconds: 600),
      (_) => _readVisible(),
    );
  }

  @override
  void didUpdateWidget(NotificationInboxPage old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      _attempted.clear();
      _expanded.clear();
      _readActivity.dispose();
      _readActivity = SocialReadActivityBinding(
        widget.controller,
        () => widget.controller.busy,
        initialRead: !widget.controller.ready,
      );
    }
  }

  AppStrings get _strings =>
      AppStrings.resolve(Localizations.localeOf(context));

  (String, String) _itemCopy(InboxItem item) {
    if (item.points != null) return pointsNoticeCopy(_strings, item);
    return (item.title, item.body);
  }

  String label(String category) => switch (category) {
    'trade' => t('交易', '交易', 'Trades'),
    'tradeChat' => t('交易私信', '交易私訊', 'Trade messages'),
    'social' => t('好友', '好友', 'Social'),
    'fleet' => t('组织 / 主舰队', '組織 / 主艦隊', 'Organizations'),
    'activities' => activityText(context, 'activityCategory'),
    'room' => t('房间', '房間', 'Rooms'),
    'system' => t('系统', '系統', 'System'),
    'safety' => t('账号安全', '帳號安全', 'Account safety'),
    'all' => t('全部类型', '全部類型', 'All types'),
    _ => t('其他', '其他', 'Other'),
  };

  /// The card's right-click menu (context menu batch 3): its two actions and
  /// 复制内容; reading them marks the item read as the buttons do.
  Widget _withMenu(
    BuildContext context,
    InboxItem item,
    Widget card, {
    bool pointsAvailable = true,
  }) {
    final destination = item.available ? route(item) : null;
    final safety =
        item.available &&
        item.target == 'account_safety' &&
        widget.openSafety != null;
    final (title, body) = _itemCopy(item);
    return NotificationCardMenu(
      // The open menu follows its notification when the list changes (R1 P2-1).
      key: ValueKey(('notification-card-menu', item.reference)),
      semanticLabel: t('通知操作', '通知操作', 'Notification actions'),
      hasButtons: destination != null || safety,
      entries: notificationCardMenu(
        t: t,
        title: title,
        body: body,
        destinationDisabledReason: item.target == 'marketplace_chat'
            ? ChatWindowScope.disabledReason(context)
            : item.target == 'points_shop' && !pointsAvailable
            ? shopText(context, 'notLive')
            : null,
        openDestination: destination == null
            ? null
            : () {
                _open(item);
              },
        openSafety: safety
            ? () {
                _readClicked(item);
                widget.openSafety?.call();
              }
            : null,
      ),
      child: card,
    );
  }

  String? route(InboxItem item) => switch (item.target) {
    'fleet_applications' => '/communities',
    'organization_activities' => activityInboxRoute(
      item.actionEntityId,
      reference: item.reference,
    ),
    'room_invitations' => '/rooms/invitations',
    'room_applications' => '/rooms',
    'overlay_settings' => '/overlay',
    // SCM station messages (0.7.2): 我的交易 and 交易消息.
    'marketplace_trade' =>
      item.actionEntityId.isEmpty
          ? '/marketplace?section=trades'
          : '/marketplace?section=trade:${Uri.encodeComponent(item.actionEntityId)}',
    'marketplace_chat' => 'chat-window',
    'points_shop' => pointsShopRoute,
    _ => null,
  };
  Widget? _local(BuildContext context) => guideOnlineRequired(
    context,
    AppStrings.of(context).text('navigation.notifications'),
  );

  /// The named action for a destination (D574: never a generic "前往相关页面").
  String _actionLabel(InboxItem item) => switch (item.target) {
    'fleet_applications' => t('查看申请', '查看申請', 'View applications'),
    'organization_activities' => t('查看活动', '查看活動', 'View activity'),
    'room_invitations' => t('查看邀请', '查看邀請', 'View invitations'),
    'room_applications' => t('查看申请', '查看申請', 'View applications'),
    'overlay_settings' => t('打开浮层设置', '開啟浮層設定', 'Overlay settings'),
    'marketplace_trade' => t('查看交易', '查看交易', 'View trade'),
    'marketplace_chat' => t('打开对话', '開啟對話', 'Open chat'),
    'points_shop' => t('打开点数商店', '開啟點數商店', 'Open points shop'),
    _ => t('前往相关页面', '前往相關頁面', 'Open related page'),
  };

  bool _safety(InboxItem item) =>
      item.available &&
      item.target == 'account_safety' &&
      widget.openSafety != null;

  void _open(InboxItem item) {
    if (item.target == 'points_shop') {
      if (item.available && openPointsShop(context)) _readClicked(item);
      return;
    }
    final destination = item.available ? route(item) : null;
    _readClicked(item);
    if (_safety(item)) {
      widget.openSafety?.call();
    } else if (destination != null) {
      if (item.target == 'marketplace_chat') {
        unawaited(
          ChatWindowScope.open(
            context,
            const OpenChatWindowIntent(trade: true),
          ),
        );
      } else {
        Actions.invoke(context, OpenDestinationIntent(destination));
      }
    }
  }

  Widget _row(InboxItem item, DateTime now) {
    if (item.target == 'points_shop') {
      return PointsShopAvailabilityBuilder(
        builder: (context, available) =>
            _rowContent(item, now, pointsAvailable: available),
      );
    }
    return _rowContent(item, now);
  }

  Widget _rowContent(
    InboxItem item,
    DateTime now, {
    bool pointsAvailable = true,
  }) {
    final (title, body) = _itemCopy(item);
    final locale = Localizations.localeOf(context);
    final color = NotificationCategoryPalette.of(
      item.category,
      Theme.of(context).brightness,
    );
    final destination = item.available ? route(item) : null;
    final primary = item.priority == 'action_required';
    final actions = <NoticeRowAction>[
      if (_safety(item))
        (
          label: t('查看账号状态', '查看帳號狀態', 'View account status'),
          key: ValueKey(('notification-safety', item.reference)),
          primary: primary,
          onActivate: (_) => _open(item),
        ),
      if (destination != null)
        (
          label:
              item.target == 'marketplace_chat' &&
                  ChatWindowScope.disabledReason(context) != null
              ? ChatWindowScope.disabledReason(context)!
              : pointsAvailable
              ? _actionLabel(item)
              : '${_actionLabel(item)} · ${shopText(context, 'notLive')}',
          key: ValueKey(('notification-destination', item.reference)),
          primary: primary,
          onActivate:
              pointsAvailable &&
                  (item.target != 'marketplace_chat' ||
                      ChatWindowScope.disabledReason(context) == null)
              ? (_) => _open(item)
              : null,
        ),
    ];
    return _withMenu(
      context,
      item,
      NotificationInboxRow(
        rowKey: _rows.putIfAbsent(item.reference, GlobalKey.new),
        openKey: ValueKey(('notification-row', item.reference)),
        title: title,
        body: body,
        categoryLabel: label(item.category),
        categoryColor: color,
        categoryIcon: notificationCategoryIcon(item.category),
        time: noticeTimeText(locale, item.created, now),
        // D578–D581: a kind another place owns is a record here: no unread.
        unread: !item.read && NotificationInboxController.reminds(item),
        compact: true,
        actions: actions,
        expanded: actions.isEmpty && _expanded.contains(item.readKey),
        onToggleExpanded: actions.isEmpty
            ? () => setState(() {
                if (!_expanded.remove(item.readKey)) {
                  _expanded.add(item.readKey);
                }
              })
            : null,
        unavailableReason: item.available
            ? null
            : t('该事项已失效', '該事項已失效', 'This item is no longer available'),
        onOpen:
            item.target == 'marketplace_chat' &&
                ChatWindowScope.disabledReason(context) != null
            ? null
            : !pointsAvailable
            ? null
            : actions.isNotEmpty
            ? (_) => _open(item)
            : item.read
            ? null
            : (_) => _readClicked(item),
      ),
      pointsAvailable: pointsAvailable,
    );
  }

  bool _matches(InboxItem x) =>
      (category == 'all' || x.category == category) &&
      (filter == 'all' ||
          filter == 'unread' && (_counts(x) || _expanded.contains(x.readKey)) ||
          filter == 'action' && _todo(x));

  static bool _counts(InboxItem x) =>
      !x.read && NotificationInboxController.reminds(x);
  static bool _todo(InboxItem x) =>
      x.available &&
      x.priority == 'action_required' &&
      NotificationInboxController.reminds(x);

  List<String> _categories(NotificationInboxController c) => [
    for (final key in [
      'trade',
      'tradeChat',
      'social',
      'fleet',
      if (c.activitiesVisible) 'activities',
      'room',
      'system',
      'safety',
    ])
      if (c.items.any((x) => x.category == key)) key,
  ];

  /// Signed out / could not read / reading: one state each, never mixed with
  /// "no notifications" (feedback 9). A failed mark-read keeps the list.
  Widget? _state(NotificationInboxController c) {
    final size = c.items.isEmpty
        ? StarBridgePageStateSize.page
        : StarBridgePageStateSize.inline;
    if (c.error == 'signedOut') {
      return _local(context) ??
          StarBridgePageState.signedOut(
            body: t(
              '通知跟着 SCM 账号走。其他工具不登录也能用。',
              '通知跟著 SCM 帳號走。其他工具不登入也能用。',
              'Notifications follow your SCM account. Other tools work signed out.',
            ),
            size: size,
            onAction: (_) => Actions.invoke(
              context,
              const OpenDestinationIntent('/settings/account'),
            ),
          );
    }
    if (c.error != null && c.error != 'write' && c.items.isEmpty) {
      return StarBridgePageState.failed(
        body: t(
          '通知服务暂时没有回应，会自动重试，也可以现在重新读取。',
          '通知服務暫時沒有回應，會自動重試，也可以現在重新讀取。',
          'The notification service is not answering. It retries on its own, or read again now.',
        ),
        size: size,
        onAction: c.busy ? null : (_) => c.refresh(),
      );
    }
    if (!c.ready && c.error == null) {
      return StarBridgePageState.loading(
        title: t('正在读取通知…', '正在讀取通知…', 'Reading notifications…'),
        size: size,
      );
    }
    return null;
  }

  Widget _empty(NotificationInboxController c) {
    if (c.items.isEmpty && GuideEmptyState.active(context)) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: GuideEmptyState('notifications'),
      );
    }
    final size = c.items.isEmpty
        ? StarBridgePageStateSize.page
        : StarBridgePageStateSize.inline;
    final filtered = filter != 'all' || category != 'all';
    return StarBridgePageState.empty(
      title: filter == 'unread' && category == 'all'
          ? t('都看完了', '都看完了', 'All caught up')
          : t('这里暂无通知', '這裡暫無通知', 'No notifications here'),
      body: filtered
          ? null
          : t(
              '组织申请、交易进度、房间邀请和系统消息会出现在这里。',
              '組織申請、交易進度、房間邀請和系統訊息會出現在這裡。',
              'Applications, trades, room invitations and system news appear here.',
            ),
      secondaryLabel: filtered ? t('查看全部', '查看全部', 'Show all') : null,
      onSecondary: filtered
          ? (_) => setState(() {
              filter = 'all';
              category = 'all';
              _expanded.clear();
            })
          : null,
      icon: StarBridgeIconSemantic.notifications,
      size: size,
    );
  }

  List<Widget> _notes(NotificationInboxController c) =>
      inboxNotes(context, c, widget.controller, _readActivity, t, _strings);

  List<Widget> _pager(NotificationInboxController c) => [
    if (c.scmHistoryLimit)
      Padding(
        padding: const EdgeInsets.all(12),
        child: Center(
          child: Text(_strings.text('notification.inbox.historyLimit')),
        ),
      ),
    if (c.scmHasMore)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: HelpSupportAction(
            controlKey: const Key('notification-load-more'),
            onActivate: c.busy
                ? null
                : (_) => c.loadMore(),
            child: Text(_strings.text('notification.inbox.loadMore')),
          ),
        ),
      ),
  ];

  /// The window's one select (D-window-only): views, then categories.
  Widget _popupFilter(NotificationInboxController c) {
    final value = category != 'all' ? 'cat:$category' : filter;
    return StarBridgeCompactSelect<String>(
      identity: 'notification-popup-filter',
      controlKey: const Key('notification-popup-filter'),
      semanticLabel: t('筛选', '篩選', 'Filter'),
      value: value,
      options: [
        StarBridgeSelectOption(value: 'all', label: t('全部', '全部', 'All')),
        StarBridgeSelectOption(value: 'unread', label: t('未读', '未讀', 'Unread')),
        StarBridgeSelectOption(
          value: 'action',
          label: t('待处理', '待處理', 'Action required'),
        ),
        for (final key in _categories(c))
          StarBridgeSelectOption(value: 'cat:$key', label: label(key)),
      ],
      onSelected: (id, _) => setState(() {
        final isCategory = id.startsWith('cat:');
        category = isCategory ? id.substring(4) : 'all';
        filter = isCategory ? 'all' : id;
        _expanded.clear();
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, relayServices]),
    builder: (context, _) {
      final c = widget.controller;
      // A category whose items are gone (or hidden activities) falls back to
      // 全部 so the window's select always shows an existing option.
      if (category != 'all' && !_categories(c).contains(category)) {
        category = 'all';
      }
      final items = c.items;
      final references = items.map((item) => item.reference).toSet();
      _rows.removeWhere((reference, _) => !references.contains(reference));
      final visible = items.where(_matches).toList();
      final now = DateTime.now();
      return _probe(
        c,
        visible,
        ServicePage(
          const [RelayService.notifications],
          child: NotificationPopupView(
            controller: c,
            items: visible,
            filter: _popupFilter(c),
            notice: widget.windowsNotice,
            text: t,
            viewport: _viewport,
            row: (item) => _row(item, now),
            notes: _notes(c),
            state: _state(c),
            empty: _empty(c),
            pager: _pager(c),
          ),
        ),
      );
    },
  );
}

Widget _probe(
  NotificationInboxController c,
  List<InboxItem> visible,
  Widget child,
) => LoadingContentProbe(
  route: '/notifications',
  status: c.busy
      ? (c.items.isEmpty
            ? LoadingContentStatus.waiting
            : LoadingContentStatus.partial)
      : c.error != null
      ? (c.error == 'signedOut' || c.error == 'unavailable'
            ? LoadingContentStatus.unavailable
            : LoadingContentStatus.failed)
      : !c.ready
      ? LoadingContentStatus.unavailable
      : visible.isEmpty
      ? LoadingContentStatus.empty
      : LoadingContentStatus.data,
  items: visible.length,
  child: child,
);
