import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import 'menu_comms_session_test.dart' show Port, peer;

final class _IdentityPort extends Port implements DirectMessageIdentityPort {
  final identity = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => identity.stream;
  // Like the bridge port: every invalidation also reaches the plain stream.
  @override
  Stream<void> get invalidations => identity.stream.map((_) {});
}

/// 0.7.4 TODO 29 (archived R2 P1): while the Host keeps refusing, an identity
/// loss must not start a read at once. That read failed, lost the identity
/// again and looped without any user action or poll interval.
void main() {
  testWidgets('menu keeps its conversation on refusal and removes it on loss', (
    tester,
  ) async {
    final port = _IdentityPort(), views = <Map<String, Object?>>[];
    final session = MenuCommsSession(port, views.add)..show(true);
    port.directories.single.complete([peer('A')]);
    await tester.pump();
    final snapshot = MenuCommsView.parse(jsonEncode(views.last));
    final key = snapshot.rows.single.key;
    session.act('select', key);
    DirectPage page() => DirectPage(
      port.histories.first.ref,
      [
        DirectMessage(
          1,
          'fixture-id',
          true,
          'retained history',
          DateTime.utc(2026),
          null,
        ),
      ],
      1,
      1,
      false,
      'friend',
      canSend: true,
    );
    port.histories.single.reply.complete(page());
    await tester.pump();
    session.compose('edit', key, 'kept menu draft', 1);
    final rows = views.last['rows'];
    expect(rows, isNotEmpty);
    final history = views.last['messages'];
    expect(history, isNotEmpty);

    port.identity.add(DirectMessageInvalidation.identityRefused);
    expect(views.last['state'], 'ready');
    expect(views.last['rows'], rows);
    expect(views.last['messages'], history);
    expect(views.last['draft'], 'kept menu draft');
    expect(views.last['reason'], 'confirming');
    expect(port.directories, hasLength(1));

    session.compose('send', key, 'kept menu draft', 2);
    expect(views.last['locked'], isTrue);
    expect(port.sends, 0);
    await tester.pump(const Duration(seconds: 3));
    port.histories.last.reply.complete(page());
    await tester.pump();
    expect(port.sends, 1);
    // Complete the history refresh started by the derived send outcome.
    port.histories.last.reply.complete(page());
    await tester.pump();

    port.identity.add(DirectMessageInvalidation.identityLost);
    expect(views.last['state'], 'restricted');
    expect(views.last['rows'], isNull);
    expect(views.last['messages'], isNull);
    expect(views.last['draft'], isNull);
    expect(port.directories, hasLength(1));
    session.dispose();
    await port.identity.close();
    await tester.pump();
  });

  testWidgets('identity loss shows restricted and waits for the poll', (
    tester,
  ) async {
    final port = _IdentityPort(), views = <Map<String, Object?>>[];
    final session = MenuCommsSession(port, views.add)..show(true);
    port.directories.single.complete([peer('A')]);
    await tester.pump();
    expect(views.last['state'], 'ready');

    port.identity.add(DirectMessageInvalidation.identityLost);
    await tester.pump();
    expect(port.directories, hasLength(1));
    expect(views.last['state'], 'restricted');

    await tester.pump(const Duration(seconds: 3));
    expect(port.directories, hasLength(2));
    port.directories.last.completeError(
      const DirectReadFailure('identity_unavailable'),
    );
    port.identity.add(DirectMessageInvalidation.identityLost);
    await tester.pump();
    expect(port.directories, hasLength(2));
    expect(views.last['state'], 'restricted');

    // A plain refresh (account changed, bootstrap) still reads at once.
    port.identity.add(DirectMessageInvalidation.refresh);
    await tester.pump();
    expect(port.directories, hasLength(3));
    port.directories.last.complete([peer('B')]);
    await tester.pump();
    expect(views.last['state'], 'ready');
    session.dispose();
    await tester.pump();
  });

  // 0.7.4 TODO 29 step 2b R1.
  final signedIn = const AccountProjection.loading().copyWith(
    sessionState: AccountSessionState.signedIn,
  );
  DirectPage page(String ref, String text) => DirectPage(
    ref,
    [DirectMessage(1, 'fixture-id', true, text, DateTime.utc(2026), null)],
    1,
    1,
    false,
    'friend',
    canSend: true,
  );
  Future<
    (
      MenuCommsSession,
      _IdentityPort,
      ValueNotifier<AccountProjection>,
      List<Map<String, Object?>>,
      String,
    )
  >
  refusedChat(WidgetTester tester, {List<String> peers = const ['A']}) async {
    final port = _IdentityPort(), views = <Map<String, Object?>>[];
    final account = ValueNotifier(signedIn);
    final session = MenuCommsSession(
      port,
      views.add,
      identityChanges: account,
      account: () => account.value,
    )..show(true);
    port.directories.single.complete([for (final name in peers) peer(name)]);
    await tester.pump();
    final key = MenuCommsView.parse(jsonEncode(views.last)).rows.first.key;
    session.act('select', key);
    port.histories.single.reply.complete(
      page(port.histories.single.ref, 'private A history'),
    );
    await tester.pump();
    session.compose('edit', key, 'private A draft', 1);
    port.identity.add(DirectMessageInvalidation.identityRefused);
    expect(views.last['state'], 'ready');
    expect(views.last['messages'], isNotEmpty);
    return (session, port, account, views, key);
  }

  testWidgets('R1 P1-1: an expired projection clears kept menu content', (
    tester,
  ) async {
    final (session, port, account, views, key) = await refusedChat(tester);
    // The next account's expired projection, before any account.changed.
    account.value = account.value.copyWith(
      sessionState: AccountSessionState.reauthorizationRequired,
    );
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'expired');
    expect(views.last['rows'], isNull);
    expect(views.last['messages'], isNull);
    expect(views.last['draft'], isNull);
    expect(jsonEncode(views.last), isNot(contains('private A')));
    // Nothing of the old account comes back when access returns.
    account.value = signedIn;
    session.show(false);
    session.show(true);
    port.directories.last.complete([peer('A')]);
    await tester.pump();
    final again = MenuCommsView.parse(jsonEncode(views.last)).rows.single.key;
    session.act('select', again);
    port.histories.last.reply.complete(page(port.histories.last.ref, 'new'));
    await tester.pump();
    expect(views.last['draft'], isEmpty);
    session.dispose();
    account.dispose();
    await tester.pump();
  });

  testWidgets('R1 P2 b: a missing target stays not found while refused', (
    tester,
  ) async {
    final (session, _, account, views, _) = await refusedChat(tester);
    session.openChat(null);
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'notFound');
    session.dispose();
    account.dispose();
    await tester.pump();
  });

  testWidgets('R1 P2 b: reopening while expired says so instead of loading', (
    tester,
  ) async {
    final port = _IdentityPort(), views = <Map<String, Object?>>[];
    final account = ValueNotifier(
      signedIn.copyWith(
        sessionState: AccountSessionState.reauthorizationRequired,
      ),
    );
    final session = MenuCommsSession(
      port,
      views.add,
      identityChanges: account,
      account: () => account.value,
    )..show(true);
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'expired');
    session.show(false);
    session.show(true);
    expect(views.last['state'], 'restricted');
    expect(views.last['reason'], 'expired');
    expect(port.directories, isEmpty);
    session.dispose();
    account.dispose();
    await tester.pump();
  });

  testWidgets('R1 P2 c: a queue left behind fails at recovery, not later', (
    tester,
  ) async {
    final (session, port, account, views, key) = await refusedChat(
      tester,
      peers: const ['A', 'B'],
    );
    session.compose('send', key, 'private A draft', 2);
    expect(views.last['locked'], isTrue);
    session.act('back', '');
    await tester.pump(const Duration(seconds: 3));
    port.directories.last.complete([peer('A'), peer('B')]);
    await tester.pump();
    expect(views.last.containsKey('reason'), isFalse);
    // The directory was rebuilt after "back", so A has a new row key.
    final reopened = MenuCommsView.parse(jsonEncode(views.last)).rows.first.key;
    final histories = port.histories.length;
    session.act('select', reopened);
    expect(port.histories, hasLength(histories + 1));
    port.histories.last.reply.complete(page(port.histories.last.ref, 'h'));
    await tester.pump();
    expect(views.last['delivery'], 'rejected');
    expect(views.last['draft'], 'private A draft');
    expect(port.sends, 0);
    session.dispose();
    account.dispose();
    await tester.pump();
  });
}
