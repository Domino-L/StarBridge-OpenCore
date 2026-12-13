import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/direct_message_refresh.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'chat_window_sync_test.dart' show ReceiptPort;
import 'social_window_test.dart' as social;

class SupersededDirectory extends ReceiptPort {
  SupersededDirectory(super.scope, super.state);
  @override
  Future<List<Conversation>> directory() => state.single == 0
      ? Future.error(const DirectReadSuperseded())
      : super.directory();
}

class ReceiptWriter extends ReceiptPort {
  ReceiptWriter(super.scope, super.state);
  int writes = 0;
  @override
  Future<DirectReadReceipt> markRead(String ref, int through) {
    writes++;
    return super.markRead(ref, through);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'superseded follow-up directory does not reject a confirmed window receipt',
    (t) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      final account = ValueNotifier(
        const AccountProjection.loading().copyWith(
          generation: 1,
          sessionState: AccountSessionState.signedIn,
        ),
      );
      final scope = DirectMessageReadScope(Object(), 1, 0), state = [2];
      final source = DirectMessageRefresh(
        SupersededDirectory(scope, state),
        account,
      );
      final raw = ReceiptWriter(scope, state), view = source.borrow(raw);
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: view,
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open();
      await view.directory();
      final proxy = WindowMessagesPort(
        (op, args) => social.native(channel.name, 'rpc', {
          ...args,
          'op': op,
          'scope': binding.scope,
          'opening': 1,
        }),
        () => {'supportsRead': true},
      );
    try {
      final receipt = await proxy.markRead(social.row.ref, 2);
      expect(receipt.through, 2);
      expect(receipt.unread, 0);
      expect(raw.writes, 1);
    } finally {
        await proxy.close();
        binding.dispose();
        source.dispose();
        inbox.dispose();
        account.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        await t.pump();
    }
    },
  );
}
