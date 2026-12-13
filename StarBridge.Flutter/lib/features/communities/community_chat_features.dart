/// The relay's chat feature switches as the Host reports them
/// (`communities.chatFeatures`, todo 60). Anything unknown reads as off.
final class CommunityChatFeatures {
  const CommunityChatFeatures({this.mentions = false, this.replies = false});
  static const off = CommunityChatFeatures();

  /// Any malformed answer turns both features off.
  factory CommunityChatFeatures.parse(Map<String, Object?> row) {
    final mentions = row['mentions'], replies = row['replies'];
    if (row['schemaVersion'] != 1 || mentions is! bool || replies is! bool) {
      return off;
    }
    return CommunityChatFeatures(mentions: mentions, replies: replies);
  }
  final bool mentions, replies;
  bool get any => mentions || replies;
  CommunityChatFeatures withoutMentions() =>
      CommunityChatFeatures(replies: replies);
  @override
  bool operator ==(Object other) =>
      other is CommunityChatFeatures &&
      other.mentions == mentions &&
      other.replies == replies;
  @override
  int get hashCode => Object.hash(mentions, replies);
}

/// Optional on a chat port. Implementations cache per bridge session
/// generation and account scope; every failure answers [CommunityChatFeatures.off].
abstract interface class CommunityChatFeaturesPort {
  /// The last answer for the current scope, off until one arrived.
  CommunityChatFeatures get chatFeatures;
  Future<CommunityChatFeatures> readChatFeatures();

  /// The Host refused the new send keys: drop any read still in flight so a
  /// late answer cannot turn the features back on; the next open asks anew.
  void forgetChatFeatures();
}
