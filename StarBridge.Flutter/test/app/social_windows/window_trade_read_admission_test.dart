import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import '../../features/marketplace/marketplace_chat_p2fix4_test.dart'
    show BridgeReadFixture;
import 'social_window_test.dart' show Port, native;

void main() {
  for (final change in ['switch', 'inactive', 'switch back', 'hidden/reopen']) {
    testWidgets('forwarded trade read rechecks $change after account lookup', (
      tester,
    ) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'show' ? true : null,
      );
      final fixture = BridgeReadFixture()..gateAfterFocus = false;
      final trade = MarketplaceChatController(fixture.port);
      final messages = Port();
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: messages,
        inbox: inbox,
        navigate: (_) async {},
        tradeChat: trade,
      );
      Future<Object?> rpc(String op, [Map<String, Object?> input = const {}]) =>
          native(channel.name, 'rpc', {
            'opening': binding.snapshot['opening'],
            'scope': binding.scope,
            'op': op,
            ...input,
          });
      Future<Object?> active(bool value) => native(
        channel.name,
        'viewportActive',
        {'opening': binding.snapshot['opening'], 'active': value},
      );
      Future<Object?> viewport(String ref) =>
          rpc('viewport', {'tradeRef': ref});
      Future<Object?> read() => rpc('trade', {
        'operation': 'read',
        'input': {'ref': 'p1'},
      });
      try {
        await binding.open();
        await active(true);
        await viewport('p1');
        fixture.gateNextAccount = true;
        final pending = read();
        await tester.pumpAndSettle();
        expect(fixture.heldAccount, isNotNull);
        if (change == 'inactive') {
          await active(false);
        } else if (change == 'hidden/reopen') {
          await native(channel.name, 'hidden', {
            'opening': binding.snapshot['opening'],
          });
          await binding.open();
          await active(true);
          await viewport('p1');
        } else {
          await viewport('p2');
          if (change == 'switch back') await viewport('p1');
        }
        if (change == 'hidden/reopen') {
          final rejected = expectLater(
            pending,
            throwsA(
              isA<PlatformException>().having(
                (e) => e.code,
                'code',
                'window.stale',
              ),
            ),
          );
          fixture.releaseAccount();
          await rejected;
        } else {
          fixture.releaseAccount();
          expect(await pending, {'confirmed': false});
        }
        expect(fixture.reads, 0);
        await active(true);
        await viewport('p1');
        expect(await read(), {'confirmed': true});
        expect(fixture.reads, 1);
      } finally {
        binding.dispose();
        trade.dispose();
        inbox.dispose();
        await messages.close();
        await fixture.close();
        await tester.pumpAndSettle();
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  }
}
