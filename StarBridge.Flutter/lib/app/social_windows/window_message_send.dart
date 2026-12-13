import 'window_generation.dart';

import 'package:flutter/services.dart';

import '../../features/direct_messages/direct_messages_contract.dart';
import 'social_window_codec.dart';

Future<Map<String, Object?>> sendWindowMessage(
  DirectMessagesPort messages,
  String ref,
  Map args, {
  WindowGeneration? generation,
}) async {
  final guard = generation ?? WindowGeneration();
  final DirectSendResult sent;
  if (args['op'] == 'sendReply') {
    if (messages is! DirectMessageReplyPort ||
        args['replyTo'] is! String ||
        (args['replyTo'] as String).isEmpty ||
        (args['replyTo'] as String).length > 256) {
      throw PlatformException(code: 'window.invalid');
    }
    sent = await guard.guarded(
      () => (messages as DirectMessageReplyPort).sendReply(
        ref,
        args['text'] as String,
        args['id'] as String,
        args['replyTo'] as String,
      ),
    );
  } else if (args['op'] == 'sendTrade') {
    final order = DirectOrderContext.parse(args['order']);
    if (messages is! DirectMessageTradePort ||
        !(messages as DirectMessageTradePort).supportsTradeContext ||
        args['order'] != null && order == null ||
        args['tradeReplyTo'] != null && args['tradeReplyTo'] is! String) {
      throw PlatformException(code: 'window.invalid');
    }
    sent = await guard.guarded(
      () => (messages as DirectMessageTradePort).sendTrade(
        ref,
        args['text'] as String,
        args['id'] as String,
        order: order,
        tradeReplyTo: args['tradeReplyTo'] as String?,
      ),
    );
  } else {
    sent = await guard.guarded(
      () => (messages as DirectMessageSender).send(
        ref,
        args['text'] as String,
        args['id'] as String,
      ),
    );
  }
  return {
    'status': sent.status,
    'error': sent.error,
    if (sent.message != null) 'message': encodeMessage(sent.message!),
  };
}
