import 'package:flutter/material.dart';

import '../../features/common/chat_reply_widgets.dart';
import 'menu_feature_view.dart';

/// Menu overlay message text (todo 60, D67 Q5 乙): shows the quote box and
/// mention highlights only. There is no reply or mention action here, and the
/// quote box does not jump anywhere.
class MenuChatMarkedText extends StatelessWidget {
  const MenuChatMarkedText({required this.text, this.marks, super.key});
  final String text;
  final MenuChatMarks? marks;

  @override
  Widget build(BuildContext context) {
    final value = marks;
    if (value == null) return SelectableText(text);
    final excerpt = value.replyExcerpt;
    return ChatMentionFrame(
      mentionsMe: value.mentionsMe,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (excerpt != null)
            ChatReplyQuote(
              author: value.replySelf
                  ? chatReplyText(context, 'self')
                  : value.replyAuthor ?? chatReplyText(context, 'member'),
              excerpt: excerpt,
              available: value.replyAvailable,
            ),
          ChatMentionText(text, mentions: value.mentions),
        ],
      ),
    );
  }
}
