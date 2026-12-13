import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' as fixture;

AccountProjection draftTestAccount() {
  const base = AccountProjection.loading();
  return AccountProjection(
    sessionState: AccountSessionState.signedIn,
    route: const AccountRoute(
      environment: 'fixture',
      authority: 'fixture',
      subject: 'draft-test',
    ),
    operation: AccountOperation.none,
    generation: 1,
    profileFreshness: base.profileFreshness,
    identity: base.identity,
    compatibility: base.compatibility,
    localeOptions: const [],
    timeZoneOptions: const [],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'disk failure reports accepted only; hide and destroy still clean up',
    (t) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final root = Directory('.dart_tool/cx-d637/cleanup')
        ..createSync(recursive: true);
      final blocked = File('${root.path}/blocked')
        ..writeAsStringSync('block directory creation');
      addTearDown(() => root.deleteSync(recursive: true));
      final authority = WindowDraftAuthority(
        store: WindowDraftStore(Directory(blocked.path)),
      );
      final account = ValueNotifier(draftTestAccount());
      final inbox = NotificationInboxController(null);
      final port = fixture.Port();
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: port,
        inbox: inbox,
        account: account,
        navigate: (_) async {},
        drafts: authority,
      );
      await binding.open();
      final args = {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
        'op': 'draftWrite',
        'key': 'dm:one',
        'value': {'text': 'keep on failure'},
      };
      expect(await fixture.native(channel.name, 'rpc', args), {
        'accepted': true,
        'persisted': false,
      });
      expect(
        authority.store.read(authority.owner(account.value)!, 'dm:one')['text'],
        'keep on failure',
      );
      await expectLater(
        fixture.native(channel.name, 'hidden', {
          'opening': binding.snapshot['opening'],
        }),
        throwsA(isA<PlatformException>()),
      );
      // Visibility and the one-shot reclaim timer update even when flush throws.
      await expectLater(
        fixture.native(channel.name, 'rpc', {...args, 'op': 'viewport'}),
        throwsA(isA<PlatformException>()),
      );
      await t.pump(const Duration(minutes: 10));
      expect(calls, contains('reclaim'));
      expect(binding.dispose, throwsA(isA<FileSystemException>()));
      await t.pump();
      expect(port.events.isClosed, isTrue);
      expect(calls, contains('detach'));
      expect(await fixture.native(channel.name, 'rpc', args), isNull);
      binding.dispose();
      blocked.deleteSync();
      authority.flush();
      expect(
        WindowDraftStore(Directory(blocked.path))
            .read(authority.owner(account.value)!, 'dm:one')['text'],
        'keep on failure',
      );
      inbox.dispose();
      account.dispose();
    },
  );
}
