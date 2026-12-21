import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// Chat @mentions and replies (todo 60, D67 Q1 乙 / Q2 甲 / Q3 甲). Shared by
/// organization chat, main fleet chat, private chat and the menu overlay.
const chatReplyCopy = <String, (String, String, String)>{
  'reply': ('回复', '回覆', 'Reply'),
  'mention': ('@ 提及', '@ 提及', '@ Mention'),
  'replyingTo': ('回复 {name}：', '回覆 {name}：', 'Replying to {name}: '),
  'cancelReply': ('取消回复', '取消回覆', 'Cancel reply'),
  'originalUnavailable': (
    '原消息已不可查看',
    '原訊息已無法查看',
    'Original message is no longer available',
  ),
  'member': ('成员', '成員', 'Member'),
  'self': ('我', '我', 'Me'),
  'candidates': ('提及成员', '提及成員', 'Mention a member'),
  'actions': ('消息操作', '訊息操作', 'Message actions'),
  'copy': ('复制', '複製', 'Copy'),
  'copySelection': ('复制所选', '複製所選', 'Copy selection'),
  'viewProfile': ('查看 {name} 的资料', '查看 {name} 的資料', "View {name}'s profile"),
};

String chatReplyText(BuildContext context, String key) {
  final row = chatReplyCopy[key]!;
  final locale = AppStrings.of(context).locale;
  return locale.languageCode == 'en'
      ? row.$3
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? row.$2
      : row.$1;
}

/// Marks a message that has its own right-click menu (reply, @). Its text
/// then opens no second, built-in selection menu on the same click;
/// selecting and Ctrl+C still copy.
class ChatActionsScope extends InheritedWidget {
  const ChatActionsScope({required super.child, this.onSelection, super.key});

  /// The selected part of the message text ('' when nothing is selected),
  /// for the menu's 复制所选.
  final ValueChanged<String>? onSelection;
  static bool active(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatActionsScope>() != null;
  static ChatActionsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatActionsScope>();
  @override
  bool updateShouldNotify(ChatActionsScope oldWidget) => false;
}

/// One mention range inside a message text (UTF-16 positions, as sent).
typedef ChatMentionRange = ({int start, int length, bool isSelf});

/// The message text with mention ranges in the accent colour; the range that
/// is the reader is drawn inverted. Text is shown exactly as received.
class ChatMentionText extends StatelessWidget {
  const ChatMentionText(
    this.text, {
    this.mentions = const [],
    this.style,
    super.key,
  });
  final String text;
  final List<ChatMentionRange> mentions;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final valid = chatMentionSpans(text, mentions);
    final scope = ChatActionsScope.maybeOf(context);
    final ownMenu = scope != null;
    void selected(TextSelection selection, SelectionChangedCause? _) =>
        scope?.onSelection?.call(
          selection.isValid &&
                  !selection.isCollapsed &&
                  selection.end <= text.length
              ? selection.textInside(text)
              : '',
        );
    if (valid.isEmpty) {
      return ownMenu
          ? SelectableText(
              text,
              style: style,
              contextMenuBuilder: null,
              onSelectionChanged: selected,
            )
          : SelectableText(
              text,
              style: style,
              contextMenuBuilder: starBridgeTextContextMenu,
            );
    }
    final colors = context.tokens.colors;
    final spans = <TextSpan>[];
    var at = 0;
    for (final range in valid) {
      if (range.start > at) {
        spans.add(TextSpan(text: text.substring(at, range.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(range.start, range.start + range.length),
          style: range.isSelf
              ? TextStyle(
                  color: colors.onAccent,
                  backgroundColor: colors.accent,
                  fontWeight: FontWeight.w600,
                )
              : TextStyle(color: colors.accent, fontWeight: FontWeight.w600),
        ),
      );
      at = range.start + range.length;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    final span = TextSpan(children: spans);
    return ownMenu
        ? SelectableText.rich(
            span,
            style: style,
            contextMenuBuilder: null,
            onSelectionChanged: selected,
          )
        : SelectableText.rich(
            span,
            style: style,
            contextMenuBuilder: starBridgeTextContextMenu,
          );
  }
}

/// Sorted, in-bounds, non-overlapping "@…" ranges; anything else is ignored.
List<ChatMentionRange> chatMentionSpans(
  String text,
  List<ChatMentionRange> mentions,
) {
  final sorted = [...mentions]..sort((a, b) => a.start.compareTo(b.start));
  final result = <ChatMentionRange>[];
  var end = 0;
  for (final range in sorted) {
    if (range.start < end ||
        range.length < 2 ||
        range.start + range.length > text.length ||
        text.codeUnitAt(range.start) != 0x40) {
      continue;
    }
    result.add(range);
    end = range.start + range.length;
  }
  return result;
}

/// A message that mentions or replies to the reader: a 3px gold left bar and
/// a very light gold background around its content.
class ChatMentionFrame extends StatelessWidget {
  const ChatMentionFrame({
    required this.mentionsMe,
    required this.child,
    super.key,
  });
  final bool mentionsMe;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!mentionsMe) return child;
    final colors = context.tokens.colors;
    return DecoratedBox(
      key: const ValueKey('chat-mentions-me'),
      decoration: BoxDecoration(
        color: colors.warningSoft.withValues(alpha: 0.35),
        border: Border(left: BorderSide(color: colors.warning, width: 3)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 8, top: 2, bottom: 2),
        child: child,
      ),
    );
  }
}

/// The quote box above a reply: author (or the neutral label) in bold and a
/// one-line excerpt. [onOpen] jumps to the original when it is allowed and
/// loaded; an unavailable original says so when tapped.
class ChatReplyQuote extends StatefulWidget {
  const ChatReplyQuote({
    required this.author,
    required this.excerpt,
    required this.available,
    this.onOpen,
    super.key,
  });
  final String author, excerpt;
  final bool available;
  final VoidCallback? onOpen;

  @override
  State<ChatReplyQuote> createState() => _ChatReplyQuoteState();
}

/// A chat action whose parent supplies the layout and hit target.
StarBridgeActionButton chatInlineAction({
  required Key controlKey,
  required VoidCallback? onTap,
  required Widget child,
  ButtonStyle? nativeStyle,
}) => StarBridgeActionButton(
  controlKey: controlKey,
  kind: StarBridgeActionKind.quiet,
  padding: EdgeInsets.zero,
  minHeight: 0,
  hoverFace: false,
  nativeStyle: nativeStyle,
  onActivate: onTap == null ? null : (_) => onTap(),
  child: child,
);

class _ChatReplyQuoteState extends State<ChatReplyQuote> {
  bool _notice = false;

  @override
  void didUpdateWidget(covariant ChatReplyQuote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.available != widget.available) _notice = false;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final style = Theme.of(context).textTheme.bodySmall;
    final quote = DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: tokens.colors.textDisabled, width: 2),
        ),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 8, top: 2, bottom: 2),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${widget.author}  ',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              TextSpan(text: widget.excerpt.replaceAll('\n', ' ')),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style?.copyWith(color: tokens.colors.textSecondary),
        ),
      ),
    );
    final open = widget.onOpen;
    final tappable = open != null || !widget.available;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!tappable)
            quote
          else
            chatInlineAction(
              controlKey: const ValueKey('chat-reply-quote'),
              onTap: () =>
                  open != null ? open() : setState(() => _notice = true),
              child: quote,
            ),
          if (_notice)
            Text(
              chatReplyText(context, 'originalUnavailable'),
              key: const ValueKey('chat-reply-unavailable'),
              style: style?.copyWith(color: tokens.colors.textDisabled),
            ),
        ],
      ),
    );
  }
}

/// "Replying to X: excerpt" above the composer, dismissible.
class ChatReplyStrip extends StatelessWidget {
  const ChatReplyStrip({
    required this.author,
    required this.excerpt,
    required this.onCancel,
    super.key,
  });
  final String author, excerpt;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      key: const ValueKey('chat-reply-strip'),
      padding: const EdgeInsetsDirectional.only(start: 8),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: tokens.colors.accent, width: 2)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${chatReplyText(context, 'replyingTo').replaceAll('{name}', author)}'
              '${excerpt.replaceAll('\n', ' ')}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          StarBridgeIconAction(
            controlKey: const ValueKey('chat-reply-cancel'),
            label: chatReplyText(context, 'cancelReply'),
            onActivate: (_) => onCancel(),
            icon: const StandardIcon(StandardIconSemantic.close, size: 16),
          ),
        ],
      ),
    );
  }
}

/// A chat message's actions (copy, reply, @mention, profile) live only in its
/// right-click menu, which the context-menu key, Shift+F10 and a long press
/// open as well. Hover only tints the row faintly; no buttons appear over the
/// text (user feedback on build113: the hover buttons covered the message).
class ChatHoverActions extends StatefulWidget {
  const ChatHoverActions({
    required this.child,
    required this.onReply,
    this.onMention,
    this.copyText = '',
    this.senderName = '',
    this.onViewProfile,
    this.profileDisabledReason,
    super.key,
  });
  final Widget child;
  final VoidCallback? onReply, onMention;

  /// Opens the sender's profile (查看 {name} 的资料); null leaves it out.
  final VoidCallback? onViewProfile;
  final String? profileDisabledReason;
  final String senderName;

  /// The message text. "Copy" is always the menu's first item, also when
  /// replies and mentions are off, so right-click copy keeps working.
  final String copyText;

  @override
  State<ChatHoverActions> createState() => _ChatHoverActionsState();
}

class _ChatHoverActionsState extends State<ChatHoverActions> {
  bool _hovered = false;
  String _selected = '';
  Timer? _pressTimer;
  Offset _pressAt = Offset.zero;

  @override
  void dispose() {
    _pressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reply = widget.onReply, mention = widget.onMention;
    final copy = widget.copyText;
    final content = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: DecoratedBox(
        key: const ValueKey('chat-message-hover'),
        decoration: BoxDecoration(
          color: _hovered ? Theme.of(context).hoverColor : Colors.transparent,
        ),
        child: ChatActionsScope(
          onSelection: (text) {
            if (text != _selected && mounted) {
              setState(() => _selected = text);
            }
          },
          child: widget.child,
        ),
      ),
    );
    StarBridgeMenuEntry entry(
      String key,
      VoidCallback? run, {
      String? label,
      Object? group,
      String? shortcut,
      String? disabledReason,
    }) {
      final text = label ?? chatReplyText(context, key);
      return StarBridgeMenuEntry(
        id: key,
        label: text,
        controlKey: ValueKey('chat-menu-$key'),
        child: Text(text),
        group: group,
        shortcut: shortcut,
        disabledReason: disabledReason,
        onActivate: run == null ? null : (_) => run(),
      );
    }

    final selected = _selected;
    final profile = widget.onViewProfile;
    // D67 Q3 甲: the same actions on right-click, and from the keyboard with
    // the context-menu key or Shift+F10 while the message has focus. Copy
    // stays first (the selected part when there is one, else the message).
    return StarBridgeMenuAnchor(
      contextMenu: true,
      closeOnWindowDeactivate: true,
      // The remembered selection is only good for this opening: the text
      // can lose it without telling us (focus moves to the menu), R1 P2-1.
      onClose: () {
        if (mounted && _selected.isNotEmpty) setState(() => _selected = '');
      },
      semanticLabel: chatReplyText(context, 'actions'),
      entries: [
        entry(
          'copy',
          () => unawaited(
            Clipboard.setData(
              ClipboardData(text: selected.isEmpty ? copy : selected),
            ),
          ),
          label: chatReplyText(
            context,
            selected.isEmpty ? 'copy' : 'copySelection',
          ),
          group: 'copy',
          shortcut: 'Ctrl+C',
        ),
        if (reply != null) entry('reply', reply, group: 'answer'),
        if (mention != null) entry('mention', mention, group: 'answer'),
        if (profile != null || widget.profileDisabledReason != null)
          entry(
            'profile',
            profile,
            label: chatReplyText(
              context,
              'viewProfile',
            ).replaceAll('{name}', widget.senderName),
            group: 'profile',
            disabledReason: widget.profileDisabledReason,
          ),
      ],
      builder: (context, controller, focus, toggle) => StarBridgeContextRegion(
        focusNode: focus,
        toggle: toggle,
        // The message keeps its own focus node (tests and keyboard reach it).
        childOwnsFocus: true,
        child: Focus(
          key: const ValueKey('chat-message-focus'),
          focusNode: focus,
          // A long press (touch screens) opens the same menu at the finger.
          // A Listener with its own timer, not a gesture: the selectable
          // text inside wins the gesture arena for long presses (it selects
          // a word), and the menu then offers 复制所选 for it.
          child: Builder(
            builder: (inner) => Listener(
              key: const ValueKey('chat-message-long-press'),
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) {
                if (event.kind != PointerDeviceKind.touch) return;
                _pressTimer?.cancel();
                _pressAt = event.position;
                _pressTimer = Timer(kLongPressTimeout, () {
                  _pressTimer = null;
                  if (!mounted) return;
                  final scope = StarBridgeContextMenuScope.maybeOf(inner);
                  if (scope == null) {
                    toggle(InteractionSource.pointer);
                  } else {
                    scope.openAt(_pressAt);
                  }
                });
              },
              onPointerMove: (event) {
                if ((event.position - _pressAt).distance > kTouchSlop) {
                  _pressTimer?.cancel();
                  _pressTimer = null;
                }
              },
              onPointerUp: (_) {
                _pressTimer?.cancel();
                _pressTimer = null;
              },
              onPointerCancel: (_) {
                _pressTimer?.cancel();
                _pressTimer = null;
              },
              child: content,
            ),
          ),
        ),
      ),
    );
  }
}
