import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' as fixture;

AccountProjection _account(String subject) {
  const base = AccountProjection.loading();
  return AccountProjection(
    sessionState: AccountSessionState.signedIn,
    route: AccountRoute(
      environment: 'fixture',
      authority: 'fixture',
      subject: subject,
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
    'primary owns account slots; hidden flush works; old scope is refused',
    (t) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => true);
      final account = ValueNotifier(_account('account-A'));
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: fixture.Port(),
        inbox: inbox,
        account: account,
        navigate: (_) async {},
      );
      addTearDown(() {
        binding.dispose();
        inbox.dispose();
        account.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      await binding.open();
      Map<String, Object?> args(
        String op, [
        Map<String, Object?> extra = const {},
      ]) => {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
        'op': op,
        ...extra,
      };
      Future<Object?> rpc(String op, [Map<String, Object?> extra = const {}]) =>
          fixture.native(channel.name, 'rpc', args(op, extra));
      final view = jsonDecode(binding.snapshot['view'] as String) as Map;
      expect(view['drafts'], isTrue);
      expect(view.containsKey('route'), isFalse);
      await rpc('draftWrite', {
        'key': 'dm:one',
        'value': {'text': 'A draft'},
      });
      final old = args('draftRead', {'key': 'dm:one'});
      await fixture.native(channel.name, 'hidden', {
        'opening': binding.snapshot['opening'],
      });
      expect(await rpc('draftFlush'), isTrue);
      await expectLater(
        rpc('draftRead', {'key': 'dm:one'}),
        throwsA(isA<PlatformException>()),
      );
      await binding.open();
      expect(await rpc('draftRead', {'key': 'dm:one'}), {'text': 'A draft'});
      account.value = _account('account-B');
      await expectLater(
        fixture.native(channel.name, 'rpc', old),
        throwsA(isA<PlatformException>()),
      );
      expect(await rpc('draftRead', {'key': 'dm:one'}), isEmpty);
      await rpc('draftWrite', {
        'key': 'dm:one',
        'value': {'text': 'B draft'},
      });
      account.value = _account('account-A');
      expect(await rpc('draftRead', {'key': 'dm:one'}), {'text': 'A draft'});
      await rpc('draftClear', {'key': 'dm:one'});
      expect(await rpc('draftRead', {'key': 'dm:one'}), isEmpty);
      await rpc('draftFlush');
      binding.dispose();
      await t.pump();
    },
  );
}
