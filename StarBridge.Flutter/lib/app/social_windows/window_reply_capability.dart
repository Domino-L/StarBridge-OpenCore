import 'window_generation.dart';
import '../../features/direct_messages/direct_messages_contract.dart';

/// The primary port retains account and capability checks.
Future<bool> windowRepliesAvailable(
  DirectMessagesPort port, {
  WindowGeneration? generation,
}) async =>
    port is DirectMessageReplyPort &&
    await (generation ?? WindowGeneration()).guarded(
      () => (port as DirectMessageReplyPort).readRepliesAvailable(),
    );
