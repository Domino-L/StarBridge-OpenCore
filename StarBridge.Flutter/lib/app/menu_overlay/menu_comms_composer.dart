import 'menu_overlay_locale.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../features/common/chat_bubble_skins.dart';
import '../../features/common/ordered_send_queue.dart';
import '../../features/common/user_focus_read_trigger.dart';
import '../../features/direct_messages/direct_message_outgoing_bubble.dart';
import 'menu_inline_avatar.dart';
import 'menu_bridge_style.dart';
import 'menu_comms_view.dart';
import 'menu_chat_widgets.dart';
import '../../features/direct_messages/chat_send_shortcuts.dart';

class MenuCommsComposer extends StatefulWidget {
  const MenuCommsComposer({
    super.key,
    required this.view,
    required this.onCompose,
    this.disconnected = false,
    this.layout,
    this.ownPortrait,
    this.onSubmitted,
    this.onUserFocus,
  });
  final MenuCommsView view;
  final bool disconnected;
  final Widget Function(Widget? outgoing, Widget composer)? layout;
  final Widget? ownPortrait;
  final VoidCallback? onSubmitted, onUserFocus;
  final void Function(String action, String key, String text, int revision)
  onCompose;
  @override
  State<MenuCommsComposer> createState() => _MenuCommsComposerState();
}

class _MenuCommsComposerState extends State<MenuCommsComposer> {
  // The transport owns one draft. Keep any following text in the editor
  // until the first message releases that slot, without advancing its revision.
  late final _text = TextEditingController(text: _editorText);
  late int _revision = widget.view.draftRevision;
  String? _submittedText;
  bool get _submitted => _submittedText != null;
  bool _editingNext = false;
  bool get _awaitingResult => _delivery == 'sending' || _delivery == 'unknown';
  bool _unconfirmed = false;
  Timer? _ackTimer;

  String get _delivery {
    final view = widget.view;
    if (_submitted) return 'sending';
    if (view.draftRevision < _revision) return 'idle';
    if (view.delivery == 'idle' && view.locked && _recovering) return 'sending';
    return view.delivery;
  }

  String get _editorText => switch (_delivery) {
    'sending' || 'unknown' => '',
    _ => widget.view.draft,
  };

  void _restoreHandoff() {
    final submitted = _submittedText;
    if (submitted == null || _editingNext) return;
    _submittedText = null;
    _text.value = TextEditingValue(
      text: submitted,
      selection: TextSelection.collapsed(offset: submitted.length),
    );
  }

  bool get _recovering =>
      const {'confirming', 'recovering'}.contains(widget.view.reason);
  bool get _canDispatch =>
      widget.view.canSend &&
      !widget.view.locked &&
      !_awaitingResult &&
      !_unconfirmed &&
      !widget.disconnected;
  bool get _canSend => _canDispatch && _text.text.trim().isNotEmpty;
  bool get _canPublishNext =>
      _editingNext &&
      !_awaitingResult &&
      _delivery != 'rejected' &&
      !widget.view.locked &&
      !widget.disconnected;

  @override
  void didUpdateWidget(MenuCommsComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.view.profileKey != oldWidget.view.profileKey) {
      _editingNext = false;
      _revision = widget.view.draftRevision;
    }
    if (widget.disconnected) _restoreHandoff();
    if (widget.view.draftRevision >= _revision) {
      _ackTimer?.cancel();
      _unconfirmed = false;
      _revision = widget.view.draftRevision;
      _submittedText = null;
      if (_editingNext) {
        if (_canPublishNext) {
          // The owner can publish a new view synchronously from onCompose.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_canPublishNext) return;
            _editingNext = false;
            _act('edit');
          });
        }
        return;
      }
      final text = _editorText;
      if (_text.text != text) {
        _text.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
    }
  }

  void _act(String action, {String? retryText}) {
    // Old enabled callbacks can still arrive before the next frame. Do not
    // hand off twice or label a void dispatch as a confirmed transport result.
    if (!mounted || (action == 'send' && !_canDispatch)) return;
    final text = action == 'check' && _awaitingResult
        ? _submittedText ?? widget.view.draft
        : retryText ?? _text.text;
    if (action == 'send') {
      if (text.trim().isEmpty) return;
      setState(() {
        _submittedText = text;
        if (retryText == null) {
          _editingNext = false;
          _text.clear();
        }
      });
      widget.onSubmitted?.call();
    }
    if (action != 'check') {
      _ackTimer?.cancel();
      _ackTimer = Timer(const Duration(seconds: 5), () {
        if (!mounted) return;
        setState(() {
          _unconfirmed = true;
          _restoreHandoff();
        });
      });
    }
    widget.onCompose(
      action,
      widget.view.profileKey!,
      text,
      action == 'check' ? _revision : ++_revision,
    );
  }

  @override
  void dispose() {
    _ackTimer?.cancel();
    _text.dispose();
    super.dispose();
  }

  Widget _check() => StarBridgeActionButton(
    controlKey: const ValueKey('menu-message-check'),
    onActivate: (_) => _act('check'),
    child: Text(menuText(context, 'menu.overlay.comms.checkLatest')),
  );

  Widget? _outgoing(BuildContext context) {
    final view = widget.view;
    final delivery = _delivery;
    final text = (_submittedText ?? view.draft).trim();
    if (text.isEmpty ||
        !const {'sending', 'rejected', 'unknown'}.contains(delivery)) {
      return null;
    }
    final unknown = delivery == 'unknown';
    final canRetry = _canDispatch && delivery == 'rejected';
    final revision = _revision;
    void retry() {
      if (mounted && _delivery == 'rejected' && _revision == revision) {
        _act('send', retryText: _editingNext ? widget.view.draft : null);
      }
    }

    final id = 'menu-$revision';
    return LayoutBuilder(
      builder: (context, constraints) => OutgoingMessageBubble(
        id: id,
        state: delivery == 'sending'
            ? DirectOutgoingState.sending
            : DirectOutgoingState.failed,
        avatar: view.ownAvatar,
        avatarWidget:
            widget.ownPortrait ??
            MenuInlineAvatar(
              name: menuText(context, 'direct.me'),
              source: view.ownAvatar,
            ),
        menuLayout: true,
        compact: menuChatCompact(context, constraints.maxWidth),
        menuSkin: view.bubbleItem == null
            ? null
            : resolveChatBubbleSkin(view.bubbleItem!, context),
        onRetry: canRetry ? retry : null,
        failureMessage: unknown
            ? menuText(context, 'menu.overlay.comms.sendUnknown')
            : null,
        failureActions: [
          if (unknown)
            OutgoingMessageLink(
              menuText(context, 'menu.overlay.comms.checkLatest'),
              () => _act('check'),
              const ValueKey('menu-message-check'),
            )
          else if (delivery == 'rejected')
            OutgoingMessageLink(
              menuText(context, 'direct.send.retry'),
              canRetry ? retry : null,
              ValueKey('chat-send-retry-$id'),
            ),
        ],
        child: SelectableText(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final outgoing = _outgoing(context);
    final composer = _composer(context);
    return widget.layout?.call(outgoing, composer) ??
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [?outgoing, composer],
        );
  }

  Widget _composer(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // D1040 甲: spacing sets the composer apart, no rule above it.
      const SizedBox(height: 12),
      ChatSendShortcuts(
        controller: _text,
        onSend: _canSend ? () => _act('send') : null,
        child: StarBridgeFieldFrame(
          builder: (_, focus) => UserFocusReadTrigger(
            confirmTapScope: widget.view.pageKey,
            focus: focus,
            onUserFocus: widget.view.locked && !_awaitingResult
                ? null
                : widget.onUserFocus,
            child: TextField(
              focusNode: focus,
              key: const ValueKey('menu-message-draft'),
              controller: _text,
              readOnly: widget.view.locked && !_awaitingResult,
              minLines: 2,
              maxLines: 3,
              inputFormatters: [
                TextInputFormatter.withFunction(
                  (oldValue, newValue) =>
                      newValue.text.length <= 1000 ? newValue : oldValue,
                ),
              ],
              decoration: InputDecoration(
                hintText: menuText(context, 'menu.overlay.comms.input'),
              ),
              onChanged: (value) {
                if (_awaitingResult ||
                    (_editingNext && _delivery == 'rejected')) {
                  setState(
                    () => _editingNext =
                        value.isNotEmpty || _delivery == 'rejected',
                  );
                  return;
                }
                setState(() => _editingNext = false);
                _act('edit');
              },
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (widget.disconnected ||
          _unconfirmed ||
          const {'sent', 'request_sent', 'limit'}.contains(_delivery) ||
          _recovering ||
          widget.view.reason == 'expired')
        Semantics(
          liveRegion: true,
          child: widget.disconnected
              ? BridgeCaption(
                  menuText(context, 'menu.overlay.comms.disconnected'),
                )
              : _unconfirmed
              ? BridgeCaption(
                  menuText(context, 'menu.overlay.comms.notResponding'),
                )
              : widget.view.reason == 'expired'
              ? BridgeCaption(menuText(context, 'direct.send.expired'))
              : _recovering && _delivery != 'rejected'
              ? BridgeCaption(menuText(context, 'direct.send.recovering'))
              : BridgeCaption(switch (_delivery) {
                  'sent' => menuText(context, 'menu.overlay.comms.sent'),
                  'request_sent' => menuText(
                    context,
                    'menu.overlay.comms.requestSent',
                  ),
                  'limit' => menuText(context, 'menu.overlay.comms.draftLimit'),
                  _ => '',
                }),
        ),
      if (!widget.view.canSend &&
          !widget.view.busy &&
          !widget.view.locked &&
          widget.view.delivery == 'idle')
        BridgeCaption(menuText(context, 'menu.overlay.comms.checkPermissions')),
      const SizedBox(height: 8),
      MenuChatSendBar(
        length: _text.text.length,
        sendKey: const ValueKey('menu-message-send'),
        onSend: _canSend ? () => _act('send') : null,
        leading:
            _delivery != 'unknown' &&
                (widget.disconnected ||
                    _unconfirmed ||
                    (!widget.view.canSend &&
                        !widget.view.locked &&
                        !widget.view.busy))
            ? _check()
            : null,
      ),
    ],
  );
}
