/// The short tag under a conversation's name (SCM Core states): trade
/// conversations say so; any other conversation with someone who is not a
/// friend is a temporary conversation. Friends get no tag.
String? directConversationTag(String state) => switch (state) {
  'trade' => 'tradeConversation',
  'accepted' ||
  'none' ||
  'request_incoming' ||
  'request_outgoing' => 'temporaryConversation',
  _ => null,
};
