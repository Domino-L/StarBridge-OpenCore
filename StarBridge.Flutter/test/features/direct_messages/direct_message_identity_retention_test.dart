import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/presence/account_presence_scope.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_identity_notice.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';

import '../friends/social_layout_test.dart' show app, size;

final _row = Conversation(
  'peer',
  'Fixture peer',
  '',
  DateTime.utc(2026),
  0,
  'friend',
);
final _history = DirectMessage(
  1,
  'incoming',
  true,
  'Private history',
  DateTime.utc(2026),
  null,
);
const _projection = AccountProjection.loading();

final class _Port
    implements
        DirectMessagesPort,
        DirectMessageDirectoryUpdatesPort,
        DirectMessageIdentityPort,
        DirectMessageSender {
  final events = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  final sends = <String>[];
  final replies = <Completer<DirectSendResult>>[];
  Completer<List<Conversation>>? pendingDirectory;
  int directories = 0, cancels = 0;
  List<Conversation> rows = [_row];
  List<DirectMessage> historyRows = [_history];

  @override
  Stream<DirectMessageInvalidation> get readInvalidations => events.stream;
  @override
  Stream<void> get invalidations => events.stream.map((_) {});
  @override
  bool get supportsSending => true;
  @override
  Future<List<Conversation>> directory() async {
    directories++;
    return pendingDirectory == null ? rows : await pendingDirectory!.future;
  }

  @override
  Future<List<Conversation>> receiveDirectory() => directory();
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async {
    final messages = historyRows
        .where((message) => message.sequence > after)
        .toList();
    return DirectPage(
      ref,
      messages,
      messages.firstOrNull?.sequence ?? 0,
      historyRows.lastOrNull?.sequence ?? 0,
      false,
      'friend',
      canSend: true,
    );
  }

  @override
  Future<DirectSendResult> send(String ref, String text, String id) {
    sends.add(text);
    final pending = Completer<DirectSendResult>();
    replies.add(pending);
    return pending.future;
  }

  @override
  void cancel() => cancels++;
  @override
  Future<void> close() => events.close();

  void refuse() => events.add(DirectMessageInvalidation.identityRefused);
}

Future<DirectMessagesModule> _open(_Port port) async {
  final module = DirectMessagesModule(port);
  await module.refresh();
  await module.open(module.rows.single);
  return module;
}

Future<void> _show(
  WidgetTester t,
  DirectMessagesModule module,
  ValueNotifier<AccountProjection> account,
) async {
  size(t, const Size(1050, 720));
  await t.pumpWidget(
    AccountPresenceScope(
      account: account,
      connection: null,
      child: app(
        Scaffold(
          body: DirectMessagesPage(
            createPort: () => module.port,
            sharedModule: module,
            onBack: () {},
          ),
        ),
      ),
    ),
  );
  await t.pump();
}

Future<void> _close(WidgetTester tester, DirectMessagesModule module) async {
  await tester.pumpWidget(const SizedBox());
  module.dispose();
  await tester.pump();
}

ValueNotifier<AccountProjection> _account() => ValueNotifier(
  _projection.copyWith(sessionState: AccountSessionState.signedIn),
);

void main() {
  testWidgets(
    'same-account refusal preserves rows, history, draft and queue, then sends',
    (t) async {
      final port = _Port(), module = await _open(port);
      module.editDraft('already submitted');
      await module.send();
      module.editDraft('preserved draft');
      port.refuse();
      expect(module.error, 'identity_unavailable');
      expect(module.canSend, isFalse);
      expect(module.rows.single.ref, _row.ref);
      expect(module.messages, [_history]);
      expect(module.draft, 'preserved draft');
      expect(module.outgoing.single.text, 'already submitted');

      port.replies.single.complete(const DirectSendResult('unknown'));
      await t.pump(const Duration(seconds: 3));
      expect(port.sends, ['already submitted']);
      await module.send();
      expect(module.outgoing.map((message) => message.text), [
        'already submitted',
        'preserved draft',
      ]);
      expect(port.sends, hasLength(1));

      await module.retryIdentity();
      expect(module.error, isNull);
      expect(module.canSend, isTrue);
      expect(port.sends, ['already submitted', 'already submitted']);
      port.replies.last.complete(
        const DirectSendResult('rejected', error: 'rejected'),
      );
      await t.pump();
      expect(port.sends, [
        'already submitted',
        'already submitted',
        'preserved draft',
      ]);
      module.dispose();
    },
  );

  testWidgets(
    'sign-out clears refused data and shows the sign-out explanation',
    (t) async {
      final port = _Port(), module = await _open(port), account = _account();
      await _show(t, module, account);
      port.refuse();
      module.editDraft('outgoing');
      await module.send();
      module.editDraft('private draft');
      await t.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('direct-history-opacity')),
          matching: find.text('Private history'),
        ),
        findsOneWidget,
      );
      expect(module.outbox.hasPending, isTrue);

      account.value = account.value.copyWith(
        sessionState: AccountSessionState.signedOut,
      );
      expect(module.rows, isEmpty);
      expect(module.messages, isEmpty);
      expect(module.draft, isEmpty);
      expect(module.outbox.hasPending, isFalse);
      await t.pump();
      expect(
        find.byKey(const ValueKey('direct-identity-signed-out')),
        findsOneWidget,
      );
      expect(find.text('Private history'), findsNothing);
      expect(find.text('请刷新后重试。'), findsNothing);
      await _close(t, module);
      account.dispose();
    },
  );

  testWidgets('ten-minute limit applies to each queued entry during refusal', (
    t,
  ) async {
    final port = _Port(), module = await _open(port);
    port.refuse();
    module.editDraft('expired');
    await module.send();
    await t.pump(const Duration(minutes: 9));
    module.editDraft('still fresh');
    await module.send();
    await t.pump(const Duration(minutes: 1, milliseconds: 1));
    expect(module.outgoing.map((message) => message.state), [
      DirectOutgoingState.failed,
      DirectOutgoingState.sending,
    ]);
    expect(port.sends, isEmpty);

    await module.retryIdentity();
    expect(port.sends, ['still fresh']);
    expect(module.outgoing.first.state, DirectOutgoingState.failed);
    module.dispose();
  });

  testWidgets('grey retry joins an outstanding directory read', (t) async {
    final port = _Port(), account = _account();
    final module = DirectMessagesModule(port);
    port.refuse();
    port.pendingDirectory = Completer<List<Conversation>>();
    final existing = module.receive(directoryOnly: true);
    await _show(t, module, account);
    expect(module.loaded, isFalse);
    await t.pump(DirectIdentityTiming.retry);
    await t.pump(DirectIdentityTiming.retry);
    final reads = port.directories, cancels = port.cancels;
    await t.tap(find.byKey(const ValueKey('direct-identity-retry')));
    await t.pump();
    expect(port.directories, reads);
    expect(port.cancels, cancels);
    port.pendingDirectory!.complete(port.rows);
    expect(await existing, DirectMessageReceiveResult.changed);
    await t.pump();
    expect(module.error, isNull);
    await _close(t, module);
    account.dispose();
  });

  testWidgets(
    'send line tracks refusal; an expired projection clears everything',
    (t) async {
      final port = _Port(), module = await _open(port), account = _account();
      await _show(t, module, account);
      module.editDraft('failed to send');
      await module.send();
      port.replies.single.complete(
        const DirectSendResult('rejected', error: 'rejected'),
      );
      await t.pump();
      expect(find.textContaining('没发出去，草稿已保留'), findsOneWidget);
      expect(
        find.byKey(ValueKey('chat-send-retry-${module.outgoing.single.id}')),
        findsOneWidget,
      );

      module.editDraft('kept draft');
      port.refuse();
      await t.pump();
      expect(find.text('正在恢复连接，恢复后自动发出'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('direct-history-opacity')),
          matching: find.text('Private history'),
        ),
        findsOneWidget,
      );
      final history = find.byKey(const ValueKey('direct-history-opacity'));
      expect(t.widget<Opacity>(history).opacity, 1);
      expect(module.readyToSend, isTrue);

      // R1 P1-1: an expired projection may belong to the next account and
      // can arrive before account.changed (none is sent here at all). It
      // cannot prove whose content is shown, so everything clears before the
      // next frame; nothing of this account stays readable under it.
      module.addListener(() {
        if (module.authorizationExpired) {
          expectSync(module.rows, isEmpty);
          expectSync(module.messages, isEmpty);
        }
      });
      account.value = account.value.copyWith(
        sessionState: AccountSessionState.reauthorizationRequired,
      );
      expect(module.rows, isEmpty);
      expect(module.selected, isNull);
      expect(module.messages, isEmpty);
      expect(module.draft, isEmpty);
      expect(module.outbox.hasPending, isFalse);
      expect(module.identityRefused, isFalse);
      await t.pump();
      expect(
        find.byKey(const ValueKey('direct-identity-expired')),
        findsOneWidget,
      );
      expect(find.text('Private history'), findsNothing);
      expect(find.text('kept draft'), findsNothing);
      expect(module.readyToSend, isFalse);
      await module.send();
      expect(port.sends, ['failed to send']);
      await _close(t, module);
      account.dispose();
    },
  );

  testWidgets(
    'an empty identity view offers automatic sync instead of refresh',
    (t) async {
      final port = _Port()..rows = [];
      final module = DirectMessagesModule(port), account = _account();
      await module.refresh();
      port.refuse();
      await _show(t, module, account);
      expect(find.text('账号恢复后会自动同步。'), findsOneWidget);
      expect(find.text('请刷新后重试。'), findsNothing);
      await _close(t, module);
      account.dispose();
    },
  );

  // R2 P1-1: a pending target opened after expiry must not put the old
  // conversation back.
  testWidgets('an expired account cannot reopen a conversation', (t) async {
    final port = _Port(), module = await _open(port);
    final row = module.rows.single;
    module.updateAccountAccess(signedOut: false, authorizationExpired: true);
    expect(module.rows, isEmpty);
    await module.openFriend(row);
    expect(module.rows, isEmpty);
    expect(module.selected, isNull);
    module.dispose();
  });
}
