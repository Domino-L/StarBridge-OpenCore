import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import 'social_window_test.dart' as fixture;

final class _IdentityPort extends fixture.Port
    implements DirectMessageIdentityPort {
  final identity = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  int directories = 0;
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => identity.stream;
  // Like the bridge port: every invalidation also reaches the plain stream.
  @override
  Stream<void> get invalidations => identity.stream.map((_) {});
  @override
  Future<List<Conversation>> directory() {
    directories++;
    return super.directory();
  }
}

/// 0.7.4 TODO 29 (archived R2 P1): every identity loss advanced the window
/// scope, the child rebuilt its module and page, the new page read the
/// directory at once, failed and advanced the scope again.
void main() {
  testWidgets(
    'resolveIssue requires a current messages scope and login availability',
    (t) async {
      const messagesChannel = MethodChannel('starbridge/messages-primary');
      const noticesChannel = MethodChannel('starbridge/notifications-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final channel in [messagesChannel, noticesChannel]) {
        messenger.setMockMethodCallHandler(
          channel,
          (call) async => call.method == 'show' ? true : null,
        );
      }
      final projection = ValueNotifier(
        const AccountProjection.loading().copyWith(
          sessionState: AccountSessionState.reauthorizationRequired,
          operation: AccountOperation.none,
        ),
      );
      var calls = 0;
      final port = _IdentityPort(), inbox = NotificationInboxController(null);
      SocialWindowBinding bind(String kind, MethodChannel channel) =>
          SocialWindowBinding(
            kind: kind,
            messages: port,
            inbox: inbox,
            navigate: (_) async {},
            account: projection,
            resolveIssue: () => calls++,
            channel: channel,
          );
      final messages = bind('messages', messagesChannel);
      final notices = bind('notifications', noticesChannel);
      await messages.open();
      await notices.open();
      Future<Object?> request(SocialWindowBinding binding, {String? scope}) =>
          fixture.native(binding.channel.name, 'rpc', {
            'op': 'resolveIssue',
            'opening': binding.snapshot['opening'],
            'scope': scope ?? binding.scope,
          });
      Object? advertised() {
        final view = jsonDecode(messages.snapshot['view'] as String) as Map;
        return (view['account'] as Map)['resolveIssue'];
      }

      Future<void> denied(Future<Object?> rpc) async {
        await expectLater(rpc, throwsA(isA<PlatformException>()));
        expect(calls, 0);
      }

      await denied(request(notices));
      final retiredScope = messages.scope;
      messages.invalidate();
      await denied(request(messages, scope: retiredScope));

      projection.value = projection.value.copyWith(
        operation: AccountOperation.signingIn,
      );
      expect(advertised(), isFalse);
      await denied(request(messages));

      projection.value = projection.value.copyWith(
        operation: AccountOperation.none,
        sessionState: AccountSessionState.signedIn,
      );
      expect(advertised(), isFalse);
      await denied(request(messages));

      projection.value = projection.value.copyWith(
        sessionState: AccountSessionState.reauthorizationRequired,
      );
      expect(advertised(), isTrue);
      expect(await request(messages), isTrue);
      expect(calls, 1);

      messages.dispose();
      notices.dispose();
      inbox.dispose();
      projection.dispose();
      await port.identity.close();
      await port.close();
      await t.pump();
      for (final channel in [messagesChannel, noticesChannel]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    },
  );

  testWidgets('identity loss keeps the window scope and clears the child', (
    t,
  ) async {
    const channel = MethodChannel('starbridge/messages-primary');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'show' ? true : null,
    );
    final port = _IdentityPort(), inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: port,
      inbox: inbox,
      navigate: (_) async {},
    );
    await binding.open();
    Map view() => jsonDecode(binding.snapshot['view'] as String) as Map;
    final child = WindowMessagesPort(
      (op, args) => fixture.native(channel.name, 'rpc', {
        ...args,
        'op': op,
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
      }),
      () => {'supportsSending': true},
    );
    expect(
      child.acceptIdentity(
        view()['identityLosses'],
        view()['identityRefusals'],
      ),
      isFalse,
    );
    final module = DirectMessagesModule(child);
    await module.refresh();
    module.editDraft('fixture draft');
    expect(module.rows, isNotEmpty);
    final scope = binding.scope, reads = port.directories;

    port.identity.add(DirectMessageInvalidation.identityRefused);
    final refusal = view();
    expect(refusal['identityRefusals'], 1);
    expect(refusal['identityLosses'], 0);
    expect(
      child.acceptIdentity(
        refusal['identityLosses'],
        refusal['identityRefusals'],
      ),
      isTrue,
    );
    expect(module.rows, isNotEmpty);
    expect(module.draft, 'fixture draft');
    expect(module.error, 'identity_unavailable');
    expect(module.identityRefused, isTrue);
    expect(port.directories, reads);

    port.identity.add(DirectMessageInvalidation.identityLost);
    await t.pump();
    final kept = binding.scope;
    child.acceptIdentityLosses(view()['identityLosses']);
    await t.pump();
    final error = module.error, rows = module.rows, draft = module.draft;
    final after = port.directories;

    // A refresh (account changed) still starts a new scope.
    port.identity.add(DirectMessageInvalidation.refresh);
    await t.pump();
    final renewed = binding.scope;
    module.dispose();
    await child.close();
    binding.dispose();
    inbox.dispose();
    await t.pump();
    messenger.setMockMethodCallHandler(channel, null);
    expect(kept, scope);
    expect(error, 'identity_unavailable');
    expect(rows, isEmpty);
    expect(draft, isEmpty);
    expect(after, reads);
    expect(renewed, isNot(scope));
  });

  // R2 P1-1/P1-2: an expired account clears the window even when the
  // snapshot carrying it never reaches the child.
  testWidgets('an expired account refuses the window and clears the child', (
    t,
  ) async {
    const channel = MethodChannel('starbridge/messages-primary');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'show' ? true : null,
    );
    final account = ValueNotifier(
      const AccountProjection.loading().copyWith(
        sessionState: AccountSessionState.signedIn,
      ),
    );
    final port = _IdentityPort(), inbox = NotificationInboxController(null);
    final binding = SocialWindowBinding(
      kind: 'messages',
      messages: port,
      inbox: inbox,
      navigate: (_) async {},
      account: account,
    );
    await binding.open();
    Map view() => jsonDecode(binding.snapshot['view'] as String) as Map;
    final child = WindowMessagesPort(
      (op, args) => fixture.native(channel.name, 'rpc', {
        ...args,
        'op': op,
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
      }),
      () => {'supportsSending': true},
    );
    child.acceptIdentity(view()['identityLosses'], view()['identityRefusals']);
    final module = DirectMessagesModule(child);
    await module.refresh();
    module.editDraft('old account draft');
    expect(module.rows, isNotEmpty);
    final losses = view()['identityLosses'] as int, reads = port.directories;

    account.value = account.value.copyWith(
      sessionState: AccountSessionState.reauthorizationRequired,
    );
    // The primary counts a loss at once; a later snapshot still carries it.
    expect(view()['identityLosses'], losses + 1);
    // The child never saw that snapshot; its next read is refused and clears.
    await module.refresh();
    await t.pump();
    final rows = module.rows, draft = module.draft, error = module.error;
    final after = port.directories;
    module.dispose();
    await child.close();
    binding.dispose();
    inbox.dispose();
    account.dispose();
    await t.pump();
    messenger.setMockMethodCallHandler(channel, null);
    expect(rows, isEmpty);
    expect(draft, isEmpty);
    expect(error, 'identity_unavailable');
    expect(after, reads);
  });

  // R3 P1-1: an account change retires the window scope; the old child's
  // read and send must clear it even if the snapshot never arrived.
  for (final via in const ['read', 'send']) {
    testWidgets('a retired scope clears the old child on $via', (t) async {
      const channel = MethodChannel('starbridge/messages-primary');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (c) async => c.method == 'show' ? true : null,
      );
      final port = _IdentityPort(), inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: port,
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open();
      final oldScope = binding.scope;
      final child = WindowMessagesPort(
        (op, args) => fixture.native(channel.name, 'rpc', {
          ...args,
          'op': op,
          'opening': binding.snapshot['opening'],
          'scope': oldScope, // The child never learns the new scope.
        }),
        () => {'supportsSending': true},
      );
      final module = DirectMessagesModule(child);
      await module.refresh();
      expect(module.rows, isNotEmpty);
      final row = module.rows.single;
      if (via == 'send') {
        await module.open(row);
        await t.pump();
      }
      module.editDraft('old account draft');

      port.identity.add(DirectMessageInvalidation.refresh);
      await t.pump();
      expect(binding.scope, isNot(oldScope));
      if (via == 'read') {
        await module.receive(directoryOnly: true, freshDirectory: true);
      } else {
        await module.send();
      }
      await t.pump();
      final rows = module.rows, draft = module.draft;
      final selected = module.selected, error = module.error;
      module.dispose();
      await child.close();
      binding.dispose();
      inbox.dispose();
      await t.pump();
      messenger.setMockMethodCallHandler(channel, null);
      expect(rows, isEmpty);
      expect(selected, isNull);
      expect(draft, isEmpty);
      expect(error, 'identity_unavailable');
    });
  }
}
