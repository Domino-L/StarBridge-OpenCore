import 'marketplace_control_label.dart';
import 'package:flutter/material.dart';

import '../../shared/conversation_drafts.dart';
import '../../shared/draft_save_notice.dart';
import '../../shared/composer_draft_binding.dart';
import '../../shared/auxiliary_window_memory.dart';

import 'package:flutter/services.dart';

import '../common/chat_bubble_skin_source.dart';
import '../common/ordered_send_queue.dart';
import '../direct_messages/chat_message_bubble.dart';
import '../direct_messages/direct_message_outgoing_bubble.dart';
import '../common/chat_reply_widgets.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/styles/marketplace_palette.dart';
import '../../design_system/styles/attention_badge_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'marketplace_chat_controller.dart';
import 'marketplace_chat_viewport.dart';
import 'marketplace_copy.dart';
import 'marketplace_details.dart';
import 'marketplace_trade_chat_avatar.dart';
export 'marketplace_trade_chat_avatar.dart';
import 'marketplace_port.dart';
import 'marketplace_records_page.dart' show marketRecordTime;
import 'marketplace_surfaces.dart';
import 'marketplace_trade_chat_copy.dart';
import 'marketplace_trade_chat_pending_notice.dart';
import 'marketplace_widgets.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// One row of the 交易消息 list: full handle (as on SCM), last line, time,
/// unread count and a ban-history hint.
class TradeChatConversationRow extends StatelessWidget {
  const TradeChatConversationRow(
    this.row, {
    required this.selected,
    required this.onOpen,
    super.key,
  });
  final MarketRow row;
  final bool selected;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final unread = (row['unread'] as num?)?.toInt() ?? 0;
    final bans = (row['banCount'] as num?)?.toInt() ?? 0;
    return StarBridgeActionRow(
      controlKey: ValueKey(('trade-chat-conversation', '${row['ref']}')),
      inheritContentStyle: true,
      baseRadius: 0,
      onActivate: (_, _) => onOpen(),
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 9, 12, 9),
        decoration: BoxDecoration(
          color: selected ? t.colors.accent.withValues(alpha: .10) : null,
          border: Border(
            left: BorderSide(
              width: 3,
              color: selected ? t.colors.accent : Colors.transparent,
            ),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TradeChatAvatar(
              '${row['name'] ?? ''}',
              row['online'],
              avatar: row['avatar'] as String?,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${row['name'] ?? ''}',
                    maxLines: 1,
                    overflow: fadeOverflow(context),
                    softWrap: false,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${row['lastMessage'] ?? ''}',
                    maxLines: 1,
                    overflow: fadeOverflow(context),
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: t.colors.textSecondary,
                    ),
                  ),
                  if (row['banHistory'] == true)
                    Text(
                      '⚠ ${chatText(context, '封禁记录 {n}', {'n': '${bans > 0 ? bans : 1}'})}',
                      style: TextStyle(
                        fontSize: 11,
                        color: MarketplacePalette.attention,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (row['lastTime'] != null) MarketPublished(row['lastTime']),
                if (unread > 0) ...[
                  const SizedBox(height: 3),
                  TradeChatCount(unread),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The red unread count used on the 交易消息 group and rows.
class TradeChatCount extends StatelessWidget {
  const TradeChatCount(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 16),
    height: 16,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AttentionBadgePalette.background,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      count > 99 ? '99+' : '$count',
      style: TextStyle(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        fontFamily: context.tokens.typography.monoFamily,
        color: AttentionBadgePalette.foreground,
      ),
    ),
  );
}

/// A message: SCM's order card when quoted, the risky-link warning, the time
/// and (for mine) read state.
class TradeChatBubble extends StatelessWidget {
  const TradeChatBubble(
    this.message, {
    this.openOrder,
    this.peerRef,
    this.contextMenu = true,
    this.viewport,
    super.key,
  });
  final MarketRow message;
  final String? peerRef;
  final ValueChanged<String>? openOrder;

  /// The shared right-click menu (copy). The in-game menu overlay keeps the
  /// plain selectable text this version (context menu plan 3.5).
  final bool contextMenu;
  final TradeChatViewport? viewport;

  Widget _content(Widget child) => viewport == null
      ? child
      : TradeChatMessageExposure(
          viewport: viewport!,
          message: message,
          child: child,
        );

  Widget _bubble(BuildContext context, bool mine, {required Widget child}) {
    final t = context.tokens;
    Widget standard() => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: mine
            ? t.colors.accent.withValues(alpha: .16)
            : t.surfaces.panel.fill,
        border: Border.all(
          color: mine
              ? t.colors.accent.withValues(alpha: .35)
              : t.surfaces.panel.border,
        ),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(8),
          topRight: const Radius.circular(8),
          bottomLeft: Radius.circular(mine ? 8 : 2),
          bottomRight: Radius.circular(mine ? 2 : 8),
        ),
      ),
      child: child,
    );

    if (mine || peerRef == null) return standard();
    return ChatBubbleSkinBinding(
      senderRef: peerRef,
      builder: (context, skin) {
        if (skin == null) return standard();
        final value = message['time'];
        final millis = value is num ? value.toInt() : int.tryParse('$value');
        return ChatMessageBubble(
          bodyOnly: true,
          incoming: true,
          sender: '',
          time: '',
          skin: skin,
          motionId: ('trade', peerRef, message['id']),
          sentAt: millis != null && millis.abs() <= 8640000000000000
              ? DateTime.fromMillisecondsSinceEpoch(millis)
              : DateTime.tryParse('$value'),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final mine = message['mine'] == true;
    final quote = message['quote'];
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          children: [
            _bubble(
              context,
              mine,
              child: _content(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Right-click: copy (or the selection). The counterpart
                    // has no StarBridge profile to open from here.
                    if ('${message['content'] ?? ''}'.isNotEmpty &&
                        !contextMenu)
                      SelectableText(
                        '${message['content']}',
                        style: const TextStyle(fontSize: 13, height: 1.5),
                        contextMenuBuilder: starBridgeTextContextMenu,
                      )
                    else if ('${message['content'] ?? ''}'.isNotEmpty)
                      ChatHoverActions(
                        onReply: null,
                        copyText: '${message['content']}',
                        child: ChatMentionText(
                          '${message['content']}',
                          style: const TextStyle(fontSize: 13, height: 1.5),
                        ),
                      ),
                    if (quote is Map) ...[
                      const SizedBox(height: 6),
                      TradeChatOrderCard(
                        quote.cast<String, Object?>(),
                        openOrder: openOrder,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (message['attachmentMissing'] == true)
              Text(
                chatText(context, '订单没有附上'),
                style: TextStyle(fontSize: 11, color: t.colors.danger),
              ),
            if (message['risky'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  '⚠ ${chatText(context, '含外部链接，谨慎打开；SCM 不会通过链接收款。')}',
                  style: TextStyle(fontSize: 11, color: t.colors.danger),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                [
                  marketRecordTime(message['time']).split(' ').last,
                  if (mine)
                    chatText(context, message['read'] == true ? '已读' : '已送达'),
                ].where((s) => s.isNotEmpty).join(' · '),
                style: TextStyle(fontSize: 10.5, color: t.colors.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// SCM's order snapshot; only an explicit click requests the current detail.
class TradeChatOrderCard extends StatelessWidget {
  const TradeChatOrderCard(this.quote, {this.openOrder, super.key});
  final MarketRow quote;
  final ValueChanged<String>? openOrder;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (quote['type'] != 'order') {
      return Text(
        '[${chatText(context, '图片')}]',
        style: TextStyle(color: t.colors.textSecondary),
      );
    }
    final en = marketLocale(context) == 'en';
    final name =
        '${(en ? quote['itemNameEn'] : null) ?? quote['itemName'] ?? chatText(context, '订单')}';
    final kind = quote['displayType'];
    final number = quote['orderNo'];
    final validNumber =
        number is String &&
        number.length <= 64 &&
        RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(number) &&
        !number.endsWith('\n');
    final reason = !validNumber
        ? 'attachmentInvalidOrder'
        : openOrder == null
        ? 'attachmentOrderUnavailable'
        : null;
    final card = Container(
      constraints: const BoxConstraints(minWidth: 260),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
      decoration: BoxDecoration(
        color: t.surfaces.panel.fill,
        border: Border(
          left: const BorderSide(color: MarketplacePalette.gold, width: 3),
          top: BorderSide(color: t.surfaces.panel.border),
          right: BorderSide(color: t.surfaces.panel.border),
          bottom: BorderSide(color: t.surfaces.panel.border),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            name,
            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (kind == 2 || kind == 3)
                Text(chatText(context, kind == 2 ? '清单' : '以物易物')),
              if (kind == 3 && (num.tryParse('${quote['amount']}') ?? 0) <= 0)
                Text(chatText(context, '看详情'))
              else if (quote['amount'] != null)
                MarketPrice(quote['amount'], size: 13),
              if (kind == 2) Text(chatText(context, '每套')),
              Text(
                [
                  if (quote['orderNo'] != null) '#${quote['orderNo']}',
                  chatText(context, switch ('${quote['status']}') {
                    '1' => '上架中',
                    '0' => '已下架',
                    _ => '状态未知',
                  }),
                ].join(' · '),
                style: TextStyle(fontSize: 11, color: t.colors.textSecondary),
              ),
            ],
          ),
          DefaultTextStyle.merge(
            style: TextStyle(fontSize: 11, color: t.colors.textSecondary),
            child: MarketControlLabel(reason == null ? '' : chatText(context, reason),
              reserve: [chatText(context, 'attachmentInvalidOrder'), chatText(context, 'attachmentOrderUnavailable')]),
          ),
        ],
      ),
    );
    return StarBridgeActionButton(
      controlKey: ValueKey<(String, Object?)>(('trade-chat-order', number)),
      kind: StarBridgeActionKind.quiet,
      padding: EdgeInsets.zero,
      onActivate: validNumber && openOrder != null
          ? (_) => openOrder!(number)
          : null,
      child: card,
    );
  }
}

/// A message this client sent that is not yet confirmed, unconfirmed (never
/// resent automatically) or refused by SCM.
class TradeChatOutgoingBubble extends StatelessWidget {
  const TradeChatOutgoingBubble(
    this.message, {
    required this.refresh,
    required this.resend,
    required this.remove,
    this.avatar,
    super.key,
  });
  final MarketChatOutgoing message;
  final VoidCallback refresh, resend, remove;
  final String? avatar;
  @override
  Widget build(BuildContext context) {
    final uncertain = message.status == 'uncertain';
    final rejected = message.status == 'rejected';
    final reason = message.reason;
    final label = uncertain
        ? chatText(context, '没收到回执，不会自动重发')
        : chatText(context, '未发出：{reason}', {
            'reason': reason != null && reason.isNotEmpty && !reason.startsWith('marketplace.')
                ? reason
                : chatText(context, 'SCM 未接受'),
          });
    Widget link(String text, VoidCallback onTap, String key) =>
        OutgoingMessageLink(
          text,
          onTap,
          ValueKey(('trade-chat-outgoing', key, message.hashCode)),
        );
    return OutgoingMessageBubble(
      id: message.clientMessageId,
      state: uncertain || rejected ? DirectOutgoingState.failed : DirectOutgoingState.sending,
      avatar: avatar,
      senderRef: ChatBubbleSkinSourceScope.selfOf(context),
      // Neither resending nor removing is the default alert action.
      onRetry: null,
      failureMessage: label,
      failureActions: [
        if (uncertain) ...[
          link(chatText(context, '刷新查看'), refresh, 'refresh'),
          link(chatText(context, '再发一次'), resend, 'resend'),
        ],
        if (rejected) link(chatText(context, '移除'), remove, 'remove'),
      ],
      child: Text(message.content, style: const TextStyle(fontSize: 13, height: 1.5)),
    );
  }
}

/// The composer: 150 characters (SCM's limit), Enter sends, Shift+Enter
/// breaks the line; an attached order shows above the box.
class TradeChatComposer extends StatefulWidget {
  const TradeChatComposer(
    this.c, {
    required this.enabled,
    this.recentOrders,
    super.key,
  });
  final MarketplaceChatController c;
  final bool enabled;
  final List<MarketChatAttachment> Function()? recentOrders;
  @override
  State<TradeChatComposer> createState() => _ComposerState();
}

class _ComposerState extends State<TradeChatComposer> {
  void _sendChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    widget.c.addListener(_sendChanged);
  }

  late final _savedDraft = ComposerDraftBinding(
    _text,
    extras: () => {
      if (widget.c.attachment case final order?)
        'order': {'number': order.orderNumber, 'label': order.label},
    },
    restore: (value) {
      final order = value['order'];
      widget.c.attachment = order is Map
          ? MarketChatAttachment(
              order['number'] as String,
              order['label'] as String,
            )
          : null;
    },
    changed: () {
      if (mounted) setState(() {});
    },
  );
  void _bindDraft() {
    final attach = widget.c.attachment;
    _savedDraft.bind(
      ConversationDraftScope.maybeOf(context),
      widget.c.openRef == null ? null : 'trade:${widget.c.openRef}',
      seed: attach == null
          ? {}
          : {
              'order': {'number': attach.orderNumber, 'label': attach.label},
            },
    );
    widget.c.restorePendingDrafts(
      ConversationDraftScope.maybeOf(context),
      widget.c.openRef == null ? null : 'trade:${widget.c.openRef}',
      _savedDraft.confirm,
    );
  }

  @override
  void didUpdateWidget(TradeChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.c != widget.c) {
      oldWidget.c.removeListener(_sendChanged);
      widget.c.addListener(_sendChanged);
    }
    _bindDraft();
  }

  AuxiliaryWindowMemory? _windowMemory;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindDraft();
    _windowMemory?.remove(this);
    _windowMemory = AuxiliaryWindowScope.maybeOf(context);
    _windowMemory?.readers[this] = _savedDraft.capture;
    _windowMemory?.draftCaptures[this] = () =>
        _savedDraft.enabled && _savedDraft.loaded
        ? 'trade:${widget.c.openRef}'
        : null;
    _windowMemory?.blockers[this] = () => _savedDraft.enabled
        ? !_savedDraft.loaded
        : (_text.text.isNotEmpty || widget.c.attachment != null);
  }

  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    widget.c.removeListener(_sendChanged);
    _windowMemory?.remove(this);
    _savedDraft.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  // SCM counts UTF-16 code units (an emoji is 2): over the limit the text
  // stays in the box with a hint instead of being cleared and dropped.
  bool get _tooLong =>
      _text.text.trim().length > MarketplaceChatController.maxLength;

  Future<void> _send() async {
    final text = _text.text.trim();
    if (!widget.c.pendingDraftsLoaded ||
        !widget.enabled ||
        text.isEmpty ||
        _tooLong) {
      return;
    }
    if (!_savedDraft.enabled) {
      setState(_text.clear);
      await widget.c.send(text);
      return;
    }
    final order = widget.c.attachment;
    final token = _savedDraft.submission(
      MarketChatOutgoing(text).clientMessageId,
    );
    await widget.c.send(
      text,
      orderNumber: order?.orderNumber,
      submission: token,
    );
  }

  Future<void> _pickOrder() async {
    final orders = widget.recentOrders?.call() ?? const [];
    if (orders.isEmpty) return;
    final box = context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(Offset.zero);
    final picked = await showMenu<MarketChatAttachment>(
      context: context,
      position: RelativeRect.fromLTRB(
        at.dx + box.size.width - 320,
        at.dy - 8,
        at.dx + box.size.width,
        at.dy,
      ),
      items: [
        PopupMenuItem<MarketChatAttachment>(
          enabled: false,
          child: Text(chatText(context, '最近打开的订单')),
        ),
        for (final order in orders.take(8))
          PopupMenuItem(
            value: order,
            child: Text(
              order.label,
              maxLines: 1,
              overflow: fadeOverflow(context),
              softWrap: false,
            ),
          ),
      ],
    );
    if (picked != null && mounted) {
      setState(() => widget.c.attachment = picked);
      _savedDraft.save();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final attach = widget.c.attachment;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: t.surfaces.panel.fill,
        border: Border(top: BorderSide(color: t.surfaces.panel.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DraftSaveNotice('trade:${widget.c.openRef}'),
          TradeChatPendingNotice(widget.c),
          if (attach != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                key: const Key('trade-chat-attachment'),
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
                decoration: BoxDecoration(
                  border: Border(
                    left: const BorderSide(
                      color: MarketplacePalette.gold,
                      width: 3,
                    ),
                    top: BorderSide(color: t.surfaces.panel.border),
                    right: BorderSide(color: t.surfaces.panel.border),
                    bottom: BorderSide(color: t.surfaces.panel.border),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      chatText(context, '附上订单：{label}', {
                        'label': attach.label,
                      }),
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    StarBridgeActionButton(
                      controlKey: const Key('trade-chat-attachment-remove'),
                      kind: StarBridgeActionKind.quiet,
                      hoverFace: false,
                      semanticLabel: chatText(context, '移除'),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minHeight: 22,
                      onActivate: (_) {
                        setState(() => widget.c.attachment = null);
                        _savedDraft.save();
                      },
                      child: Text(
                        '✕',
                        style: TextStyle(color: t.colors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Focus(
                  onKeyEvent: (node, event) {
                    if (event is KeyDownEvent) widget.c.activity.userActivity();
                    if (event is KeyDownEvent &&
                        (event.logicalKey == LogicalKeyboardKey.enter ||
                            event.logicalKey ==
                                LogicalKeyboardKey.numpadEnter) &&
                        !HardwareKeyboard.instance.isShiftPressed &&
                        !_text.value.composing.isValid) {
                      _send();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    key: const Key('trade-chat-input'),
                    controller: _text,
                    focusNode: _focus,
                    onTap: widget.c.activity.userActivity,
                    enabled: widget.enabled,
                    minLines: 2,
                    maxLines: 4,
                    onChanged: (_) {
                      widget.c.activity.userActivity();
                      setState(() {
                        if (_text.text.isEmpty) widget.c.attachment = null;
                      });
                      _savedDraft.save();
                    },
                    style: const TextStyle(fontSize: 13),
                    decoration: InputDecoration(
                      hintText: chatText(
                        context,
                        '输入消息，Enter 发送，Shift+Enter 换行',
                      ),
                      isDense: true,
                    ),
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.recentOrders?.call().isNotEmpty == true)
                    StarBridgeActionButton(
                      controlKey: const Key('trade-chat-attach'),
                      onActivate: widget.enabled ? (_) => _pickOrder() : null,
                      child: Text(chatText(context, '附上订单')),
                    ),
                  const SizedBox(height: 6),
                  StarBridgeActionButton(
                    controlKey: const Key('trade-chat-send'),
                    kind: StarBridgeActionKind.primary,
                    onActivate:
                        widget.c.pendingDraftsLoaded &&
                            widget.enabled &&
                            !_tooLong
                        ? (_) => _send()
                        : null,
                    child: Text(chatText(context, '发送')),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  chatText(
                    context,
                    !widget.enabled
                        ? '无法发送：你们之间存在拉黑关系。'
                        : _tooLong
                        ? '最多 150 个字符（表情算 2 个），请删减后再发送。'
                        : '消息会同步到 SCM 网站；请勿在私信里交换账号密码。',
                  ),
                  key: const Key('trade-chat-hint'),
                  style: TextStyle(
                    fontSize: 11,
                    color: _tooLong && widget.enabled
                        ? t.colors.danger
                        : t.colors.textSecondary,
                  ),
                ),
              ),
              Text(
                '${_text.text.trim().length}/${MarketplaceChatController.maxLength}',
                key: const Key('trade-chat-count'),
                style: TextStyle(
                  fontSize: 11,
                  color: _tooLong ? t.colors.danger : t.colors.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
