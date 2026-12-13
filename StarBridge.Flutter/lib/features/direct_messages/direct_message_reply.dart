import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/marketplace_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/trade_chat_slot.dart';
import '../common/chat_reply_widgets.dart';
import '../common/chat_room_invitation.dart';
import '../communities/community_invitation_card.dart';
import 'direct_messages_module.dart';

/// Private chat replies (todo 60): replies only, never @ mentions. Shown only
/// while the Host reports the relay's replies feature on.
final class DirectMessageReplyState extends ChangeNotifier {
  DirectMessageReplyState(this.module) {
    _invalidations = directMessageInvalidations(module.port).listen((event) {
      if (event == DirectMessageInvalidation.identityRefused &&
          directMessagesUseCore(module.port)) {
        // The module keeps the Core draft and its trade parent while the
        // same account recovers. Keep the visible reply target with it.
        return;
      }
      _target = null;
      unawaited(refresh());
    });
    final port = module.port;
    if (port is DirectMessageReplyCapabilityPort) {
      _capability = (port as DirectMessageReplyCapabilityPort)
          .replyCapabilityChanges
          .listen((_) => unawaited(refresh()));
    }
    module.addListener(_conversationChanged);
  }

  StreamSubscription<void>? _capability;

  /// Every conversation open asks the Host again; nothing is kept across.
  String? _openedRef;
  void _conversationChanged() {
    final ref = module.selected?.ref;
    if (ref == _openedRef) return;
    _openedRef = ref;
    if (ref != null) unawaited(refresh());
  }

  final DirectMessagesModule module;
  late final StreamSubscription<DirectMessageInvalidation> _invalidations;
  bool _on = false, _disposed = false;
  int _read = 0;
  (Conversation, DirectMessage)? _target;
  String? _highlighted;
  Timer? _highlight;

  bool get available {
    final port = module.port;
    return _on &&
        !_reading &&
        module.supportsSending &&
        port is DirectMessageReplyPort &&
        (port as DirectMessageReplyPort).repliesAvailable;
  }

  String? get highlighted => _highlighted;

  bool _reading = false;

  Future<void> refresh() async {
    final read = ++_read;
    _reading = true;
    final port = module.port;
    final on = port is DirectMessageReplyPort
        ? await (port as DirectMessageReplyPort).readRepliesAvailable()
        : false;
    if (_disposed || read != _read) return;
    _reading = false;
    _on = on;
    if (!on) _target = null;
    notifyListeners();
  }

  /// The message being replied to in the open conversation, if any.
  DirectMessage? get replying {
    final target = _target, selected = module.selected;
    if (!available || target == null || selected == null) return null;
    final (row, message) = target;
    final same =
        row.ref == selected.ref ||
        row.conversationKey?.isNotEmpty == true &&
            row.conversationKey == selected.conversationKey;
    return same ? message : null;
  }

  void start(DirectMessage message) {
    final selected = module.selected;
    if (!available || selected == null) return;
    _target = (selected, message);
    module.setTradeReply(message.tradeContext != null ? message.id : null);
    notifyListeners();
  }

  void cancel() {
    if (_target == null) return;
    _target = null;
    module.setTradeReply(null);
    notifyListeners();
  }

  /// The original's id for the message about to be sent; clears the strip.
  /// Null when nothing will be sent or replies are off.
  String? consume() {
    final id = module.readyToSend ? replying?.id : null;
    // The module captures the business reply together with the draft.
    if (id != null) {
      _target = null;
      notifyListeners();
    }
    return id;
  }

  /// Jumps to a loaded original and marks it for two seconds; null when the
  /// original is not in the loaded history or no longer available.
  VoidCallback? openFor(
    BuildContext context,
    DirectMessage message,
    Map<String, GlobalKey> keys,
  ) {
    final reply = message.replyTo;
    final id = reply?.messageId;
    if (reply == null ||
        !reply.available ||
        id == null ||
        !module.messages.any((m) => m.id == id)) {
      return null;
    }
    return () {
      final target = keys[id]?.currentContext;
      if (target != null && target.mounted) {
        final reduce =
            InteractionScope.maybeOf(context)?.reduceMotion ??
            MediaQuery.maybeDisableAnimationsOf(context) ??
            false;
        unawaited(
          Scrollable.ensureVisible(
            target,
            alignment: 0.3,
            duration: reduce
                ? Duration.zero
                : const Duration(milliseconds: 200),
          ),
        );
      }
      _highlighted = id;
      _highlight?.cancel();
      _highlight = Timer(const Duration(seconds: 2), () {
        _highlighted = null;
        if (!_disposed) notifyListeners();
      });
      notifyListeners();
    };
  }

  @override
  void dispose() {
    _disposed = true;
    _highlight?.cancel();
    module.removeListener(_conversationChanged);
    unawaited(_invalidations.cancel());
    unawaited(_capability?.cancel());
    super.dispose();
  }
}

/// "Replying to X: excerpt" above the private chat composer.
class DirectMessageReplyStrip extends StatelessWidget {
  const DirectMessageReplyStrip(this.state, {required this.peer, super.key});
  final DirectMessageReplyState state;
  final String peer;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final message = state.replying;
      if (message == null) return const SizedBox.shrink();
      final line = message.text.trim().split('\n').first.characters;
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: ChatReplyStrip(
          author: message.incoming ? peer : chatReplyText(context, 'self'),
          excerpt: line.length > 80 ? '${line.take(80)}…' : '$line',
          onCancel: state.cancel,
        ),
      );
    },
  );
}

/// One private message's content: the quote box, the text, then any card or
/// attachment line, with the hover "Reply" action.
class DirectMessageBody extends StatelessWidget {
  const DirectMessageBody({
    required this.message,
    required this.peer,
    required this.openingInvite,
    this.onOpenInvitation,
    this.onReply,
    this.onOpenReply,
    this.highlighted = false,
    this.onViewProfile,
    super.key,
  });
  final DirectMessage message;

  /// Opens the peer's profile from the message menu (their messages only).
  final VoidCallback? onViewProfile;
  final String peer;
  final bool openingInvite, highlighted;
  final ValueChanged<String>? onOpenInvitation;
  final VoidCallback? onReply, onOpenReply;

  @override
  Widget build(BuildContext context) {
    String t(String key) => AppStrings.of(context).text('direct.$key');
    final reply = message.replyTo;
    final open = onOpenInvitation;
    final openOrder = UnifiedDirectOrderSlot.maybeOf(context)?.open;
    Widget body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (reply != null)
          ChatReplyQuote(
            author: switch (reply.incoming) {
              true => peer,
              false => chatReplyText(context, 'self'),
              // Whose message it was is unknown: never guess the peer.
              null => chatReplyText(context, 'member'),
            },
            excerpt: reply.excerpt,
            available: reply.available,
            onOpen: onOpenReply,
          ),
        if (message.text.isNotEmpty) ChatMentionText(message.text),
        if (message.communityInvitation != null)
          CommunityInvitationCard(
            value: message.communityInvitation!,
            busy: openingInvite,
            onOpen: open == null
                ? null
                : () => open(message.communityInvitation!.inviteCode),
          )
        else if (message.roomInvitation != null)
          ChatRoomInvitationCard(value: message.roomInvitation!)
        else if (message.tradeContext case final order?
            when message.attachment == 'trade_order')
          ActionChip(
            avatar: const MarketplaceIcon(
              MarketplaceGlyph.orderReceipt,
              size: 16,
            ),
            label: Text(order.summary),
            onPressed: openOrder == null
                ? null
                : () => unawaited(openOrder(context, order.reference)),
          )
        else if (message.attachment != null)
          Text(
            '${t('attachment.${message.attachment}')} · ${t('attachmentReadOnly')}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
      ],
    );
    if (highlighted) {
      body = DecoratedBox(
        key: const ValueKey('direct-message-reply-target'),
        decoration: BoxDecoration(color: context.tokens.colors.accentSoft),
        child: body,
      );
    }
    return ChatHoverActions(
      onReply: onReply,
      copyText: message.text,
      senderName: peer,
      onViewProfile: message.incoming ? onViewProfile : null,
      child: body,
    );
  }
}
