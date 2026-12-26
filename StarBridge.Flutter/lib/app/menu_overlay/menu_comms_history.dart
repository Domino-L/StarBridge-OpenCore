import 'menu_overlay_locale.dart';

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../features/common/last_online_days.dart';
import '../localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import 'menu_chat_widgets.dart';
import 'menu_comms_view.dart';
import 'menu_comms_composer.dart';
import 'menu_inline_avatar.dart';
import 'menu_loading.dart';
import 'menu_avatar_actions.dart';
import 'menu_visible_receipts.dart';
import 'menu_feature_view.dart';

class MenuCommsHistory extends StatefulWidget {
  const MenuCommsHistory({
    super.key,
    required this.view,
    required this.active,
    required this.onAction,
    this.onProfile,
    this.onCompose,
    this.disconnected = false,
  });
  final MenuCommsView view;
  final bool active, disconnected;
  final void Function(String, String) onAction;
  final ValueChanged<String>? onProfile;
  final void Function(String, String, String, int)? onCompose;
  @override
  State<MenuCommsHistory> createState() => _MenuCommsHistoryState();
}

class _MenuCommsHistoryState extends State<MenuCommsHistory> {
  final _scroll = ScrollController();
  bool _newMessages = false;
  @override
  void didUpdateWidget(MenuCommsHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = oldWidget.view, next = widget.view;
    if (previous.profileKey != next.profileKey ||
        previous.pageKey != next.pageKey) {
      _newMessages = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    } else if (previous.messages.lastOrNull != next.messages.lastOrNull &&
        _scroll.hasClients &&
        _scroll.offset > 48) {
      final pixels = _scroll.offset, extent = _scroll.position.maxScrollExtent;
      _newMessages = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        _scroll.jumpTo(
          (pixels + _scroll.position.maxScrollExtent - extent).clamp(
            0,
            _scroll.position.maxScrollExtent,
          ),
        );
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget action(String key, String title) => StarBridgeActionButton(
    controlKey: ValueKey('menu-comms-$key'),
    semanticLabel: title,
    onActivate:
        widget.view.busy || (widget.view.reason == 'expired' && key != 'back')
        ? null
        : (_) => widget.onAction(key, ''),
    child: Text(title),
  );
  Widget portrait() => MenuAvatarActions(
    identity: ('peer', widget.view.profileKey),
    name: widget.view.name ?? '',
    onProfile: widget.onProfile == null || widget.view.profileKey == null
        ? null
        : () => widget.onProfile!(widget.view.profileKey!),
    child: MenuInlineAvatar(name: widget.view.name, source: widget.view.avatar),
  );
  Widget ownPortrait() {
    final name = menuText(context, 'direct.me');
    return MenuAvatarActions(
      identity: ('self', widget.view.pageKey),
      name: name,
      onProfile: widget.onProfile == null
          ? null
          : () => widget.onProfile!('self'),
      child: MenuInlineAvatar(name: name, source: widget.view.ownAvatar),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final expired = view.reason == 'expired';
    Widget historyBubble(Widget child) => expired
        ? IgnorePointer(child: Opacity(opacity: 0.55, child: child))
        : child;
    if (view.name == null) {
      return StarBridgePageState.empty(
        title: menuText(context, 'menu.overlay.comms.select'),
        body: menuText(context, 'menu.overlay.comms.selectBody'),
      );
    }
    final status = switch (view.conversationState) {
      'request_incoming' => menuText(
        context,
        'menu.overlay.comms.incomingRequest',
      ),
      'request_outgoing' => menuText(
        context,
        'menu.overlay.comms.outgoingRequest',
      ),
      'friend' => _friendStatus(context, view),
      'accepted' =>
        '${menuText(context, 'menu.overlay.comms.temporary')} · '
            '${menuText(context, 'menu.overlay.comms.accepted')}',
      'trade' => menuText(context, 'menu.overlay.comms.trade'),
      'none' => menuText(context, 'menu.overlay.comms.temporary'),
      _ => view.request ? menuText(context, 'menu.overlay.comms.request') : '',
    };
    if (view.compose && view.profileKey != null && widget.onCompose != null) {
      return MenuCommsComposer(
        key: ValueKey('composer-${view.profileKey}'),
        view: view,
        onCompose: widget.onCompose!,
        onUserFocus: widget.active && view.reason.isEmpty && view.focusRead != null
            ? () => widget.onAction('read', view.focusRead!)
            : null,
        disconnected: widget.disconnected,
        ownPortrait: ownPortrait(),
        onSubmitted: () {
          if (_scroll.hasClients) _scroll.jumpTo(0);
          if (_newMessages) setState(() => _newMessages = false);
        },
        layout: (outgoing, composer) =>
            _history(view, status, expired, historyBubble, outgoing, composer),
      );
    }
    return _history(view, status, expired, historyBubble, null, null);
  }

  Widget _history(
    MenuCommsView view,
    String status,
    bool expired,
    Widget Function(Widget) historyBubble,
    Widget? outgoing,
    Widget? composer,
  ) {
    final localCount = outgoing == null ? 0 : 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuChatHeader(
          title: view.name!,
          subtitle: status,
          portrait: portrait(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            action('back', menuText(context, 'menu.overlay.comms.back')),
            if (view.hasOlder)
              action('older', menuText(context, 'menu.overlay.comms.older')),
            action(
              'latest',
              view.olderPage
                  ? menuText(context, 'menu.overlay.comms.latest')
                  : menuText(context, 'menu.overlay.comms.refreshMessages'),
            ),
            if (view.inviteAvailable && view.canSend)
              action(
                'inviteSend',
                menuText(context, 'menu.overlay.comms.invite'),
              ),
            if (view.archiveAvailable)
              MenuFeatureAction(
                identity: view.profileKey ?? view.pageKey,
                action: (
                  key: 'clearLocal',
                  role: 'clearLocalHistory',
                  secret: false,
                  label: menuText(context, 'menu.overlay.comms.clearLocal'),
                  confirm: menuText(context, 'menu.overlay.comms.clearConfirm'),
                  input: null,
                  limit: 128,
                ),
                enabled: !view.busy && !expired,
                onAction: widget.onAction,
              ),
          ],
        ),
        if (view.notice.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    view.notice,
                    style: TextStyle(color: context.tokens.colors.warning),
                  ),
                ),
                action('retry', menuText(context, 'menu.display.reload')),
              ],
            ),
          ),
        if (view.readStatus == 'failed')
          Text(
            menuText(context, 'menu.overlay.comms.readSyncFailed'),
            style: TextStyle(color: context.tokens.colors.warning),
          ),
        if (view.refreshing) MenuLoading(feedback: view.readFeedback),
        Divider(color: context.tokens.surfaces.panel.border),
        Expanded(
          child: MenuVisibleReceipts(
            active: widget.active && view.notice.isEmpty && view.reason.isEmpty,
            tokens: view.receipts,
            onRead: (key) => widget.onAction('read', key),
            builder: (anchors) => view.messages.isEmpty && outgoing == null
                ? Center(
                    child: Text(menuText(context, 'menu.overlay.comms.empty')),
                  )
                : MenuChatScroll(
                    controller: _scroll,
                    child: ListView.builder(
                      key: const ValueKey('menu-message-history'),
                      controller: _scroll,
                      reverse: true,
                      itemCount: view.messages.length + localCount,
                      itemBuilder: (context, reverseIndex) {
                        // Only server rows participate in visible read receipts.
                        if (reverseIndex == 0 && outgoing != null) {
                          return historyBubble(outgoing);
                        }
                        final index =
                                view.messages.length -
                                1 -
                                (reverseIndex - localCount),
                            message = view.messages[index];
                        final time = message.time.toLocal();
                        String pad(int n) => n.toString().padLeft(2, '0');
                        return KeyedSubtree(
                          key: anchors[index],
                          child: historyBubble(
                            MenuChatMessage(
                              incoming: message.incoming,
                              sentAt: message.time,
                              bubbleItem: message.incoming
                                  ? view.partnerBubbleItem
                                  : view.bubbleItem,
                              sender: message.incoming
                                  ? view.name!
                                  : menuText(context, 'direct.me'),
                              time:
                                  '${time.year}/${time.month}/${time.day} ${pad(time.hour)}:${pad(time.minute)}',
                              portrait: message.incoming
                                  ? portrait()
                                  : ownPortrait(),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (message.text.isNotEmpty)
                                    SelectableText(message.text),
                                  if ((view.attachments[index] ?? '')
                                      .isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Text(view.attachments[index]!),
                                  ],
                                  if (view.attachmentKeys[index]
                                      case final key?)
                                    StarBridgeActionButton(
                                      semanticLabel: menuText(
                                        context,
                                        'menu.overlay.comms.viewInvite',
                                      ),
                                      onActivate:
                                          view.busy || view.notice.isNotEmpty
                                          ? null
                                          : (_) => widget.onAction(
                                              'attachment',
                                              key,
                                            ),
                                      child: Text(
                                        menuText(
                                          context,
                                          'menu.overlay.comms.viewInvite',
                                        ),
                                      ),
                                    )
                                  else if (message.attachment &&
                                      (view.attachments[index] ?? '').isEmpty)
                                    Text(
                                      menuText(
                                        context,
                                        'menu.overlay.comms.unsupportedAttachment',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ),
        if (_newMessages)
          Align(
            alignment: Alignment.centerRight,
            child: StarBridgeActionButton(
              kind: StarBridgeActionKind.quiet,
              controlKey: const ValueKey('menu-comms-new-messages'),
              semanticLabel: menuText(
                context,
                'menu.overlay.comms.newMessages',
              ),
              onActivate: (_) {
                if (_scroll.hasClients) _scroll.jumpTo(0);
                setState(() => _newMessages = false);
              },
              child: Text(menuText(context, 'menu.overlay.comms.newMessages')),
            ),
          ),
        composer ??
            Padding(
              padding: EdgeInsets.all(12),
              child: Text(menuText(context, 'menu.overlay.comms.cannotSend')),
            ),
      ],
    );
  }
}

/// "好友 · 游戏中" / "好友 · 离线 · 3 天前" (11-27), as on the main direct
/// messages page; without a status only "好友".
String _friendStatus(BuildContext context, MenuCommsView view) {
  final friends = menuText(context, 'menu.tools.friends');
  final locale =
      (Localizations.of<AppStrings>(context, AppStrings) ??
              AppStrings.resolve(const Locale('zh', 'CN')))
          .locale;
  final days = view.lastOnlineDays;
  final status = switch (view.presence) {
    'inGame' => menuText(context, 'presence.inGame'),
    'online' => menuText(context, 'presence.online'),
    'away' => menuText(context, 'presence.away'),
    'offline' => offlineWithLastOnline(
      menuText(context, 'presence.offline'),
      days,
      locale,
    ),
    _ => days == null ? null : lastOnlineDaysText(days, locale, prefix: true),
  };
  return status == null ? friends : '$friends · $status';
}
