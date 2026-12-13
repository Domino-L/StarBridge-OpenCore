import 'dart:math';

import '../../shared/draft_submission.dart';

/// An order to attach to the next Marketplace message.
class MarketChatAttachment {
  const MarketChatAttachment(this.orderNumber, this.label);
  final String orderNumber;
  final String label;
}

/// A message this client sent and is still waiting on, or one SCM refused or
/// never answered. Never resent automatically; the user decides.
class MarketChatOutgoing {
  MarketChatOutgoing(
    this.content, {
    this.orderNumber,
    String? id,
    this.submission,
  }) : clientMessageId = id ?? _newId();
  DraftSubmission? submission;
  final String content;
  final String? orderNumber;

  /// SCM's key for this one message: a manual resend keeps it, so SCM
  /// stores the message once however often it is sent (SCM spec §6.2).
  final String clientMessageId;
  String status = 'sending'; // sending | rejected | uncertain
  String? reason;

  static final _random = Random.secure();
  static String _newId() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}
