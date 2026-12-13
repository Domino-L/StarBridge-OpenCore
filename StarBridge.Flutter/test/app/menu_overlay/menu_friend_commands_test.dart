import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session_rows.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';

class CommandPort implements FriendsPort, FriendsCommandPort {
  final events = StreamController<void>.broadcast(sync: true);
  final reads = <({String? query, Completer<FriendsReadResult> result})>[];
  final writes =
      <({String action, String ref, Completer<FriendCommandResult> result})>[];
  @override
  bool commandsAvailable = true;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<FriendsReadResult> read({String? query}) {
    final result = Completer<FriendsReadResult>();
    reads.add((query: query, result: result));
    return result.future;
  }

  @override
  Future<FriendCommandResult> execute(String action, String targetRef) {
    final result = Completer<FriendCommandResult>();
    writes.add((action: action, ref: targetRef, result: result));
    return result.future;
  }

  @override
  void cancelPending() {}
  @override
  Future<void> close() => events.close();
}

FriendsSnapshot directory(
  String relation, {
  String? query,
  List<String>? actions,
  String ref = 'private-ref',
}) {
  final row = FriendRow(
    'Fixture',
    'fixture',
    relation,
    DateTime.utc(2026),
    targetRef: ref,
    actions: actions ?? friendActionsFor(relation),
    shared: const {'presence': 'Offline'},
  );
  final section = switch (relation) {
    'incoming' => FriendsSection.incoming,
    'outgoing' => FriendsSection.outgoing,
    'blocked' => FriendsSection.blocked,
    _ => FriendsSection.friends,
  };
  return FriendsSnapshot(
    groups: query == null
        ? {
            section: [row],
          }
        : const {},
    results: query == null ? [] : [row],
    query: query,
  );
}

void answer(CommandPort port, FriendsSnapshot snapshot) => port
    .reads
    .last
    .result
    .complete(FriendsReadResult(FriendsReadState.ready, snapshot: snapshot));

void main() {
  test('renderer and session agree on command names and row errors', () {
    expect(MenuFriendsView.commandNames, menuFriendCommandNames);
    expect(MenuFriendsView.rowErrors, menuFriendRowErrors);
  });
  testWidgets(
    'a confirm on a key renewed meanwhile finds the same person; a changed relation runs nothing',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final lease = MenuFriendsSession(port, views.add)..show(true);
      MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
      answer(port, directory('friend'));
      await tester.pump();
      final shown = view().rows.single.key!;
      // A background read renews the reference while the dialog is open.
      await tester.pump(const Duration(seconds: 10));
      answer(port, directory('friend', ref: 'renewed-ref'));
      await tester.pump();
      expect(view().rows.single.key, isNot(shown));
      lease.act('confirm', shown, 'remove');
      expect(port.writes.single.ref, 'renewed-ref');
      port.writes.single.result.complete(
        FriendCommandResult('accepted', directory: directory('friend')),
      );
      await tester.pump();
      lease.dispose();
      await tester.pump();

      final changedPort = CommandPort(),
          changedViews = <Map<String, Object?>>[];
      final changed = MenuFriendsSession(changedPort, changedViews.add)
        ..show(true);
      answer(changedPort, directory('friend'));
      await tester.pump();
      final old = MenuFriendsView.parse(jsonEncode(changedViews.last))
          .rows
          .single
          .key!;
      await tester.pump(const Duration(seconds: 10));
      // Now blocked: no longer in the friends list, nothing may run.
      answer(changedPort, directory('blocked', ref: 'renewed-ref'));
      await tester.pump();
      changed.act('confirm', old, 'remove');
      expect(changedPort.writes, isEmpty);
      changed.dispose();
      await tester.pump();
    },
  );
  testWidgets('every row projects its Game ID and relation, never a ref', (
    tester,
  ) async {
    final port = CommandPort(), views = <Map<String, Object?>>[];
    final lease = MenuFriendsSession(port, views.add)..show(true);
    answer(port, directory('friend'));
    await tester.pump();
    final friend = MenuFriendsView.parse(jsonEncode(views.last));
    expect(friend.gameIds[friend.rows.single.key], 'fixture');
    expect(friend.relations[friend.rows.single.key], 'friend');
    lease.dispose();

    final requestPort = CommandPort(), requestViews = <Map<String, Object?>>[];
    final requestLease = MenuFriendsSession(requestPort, requestViews.add)
      ..show(true);
    answer(requestPort, directory('incoming'));
    await tester.pump();
    final incoming = MenuFriendsView.parse(jsonEncode(requestViews.last));
    expect(incoming.requests, hasLength(1));
    // "呼号 @游戏ID" everywhere (D119), requests included.
    expect(incoming.gameIds[incoming.requests.single.key], 'fixture');
    expect(incoming.relations[incoming.requests.single.key], 'incoming');
    expect(jsonEncode(requestViews.last), isNot(contains('private-ref')));
    requestLease.dispose();
  });
  testWidgets(
    'a refusal of unknown kind locks writes; a definite one explains itself on the row',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final lease = MenuFriendsSession(port, views.add)..show(true);
      MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
      answer(port, directory('friend'));
      await tester.pump();
      lease.act('confirm', view().rows.single.key!, 'remove');
      port.writes.single.result.complete(
        const FriendCommandResult('rejected', error: 'forbidden'),
      );
      await tester.pump();
      expect(view().feedback, 'rejected');
      expect(view().requiresRefresh, true);
      expect(view().actions, isEmpty);

      lease.act('refresh', '', '');
      answer(port, directory('friend'));
      await tester.pump();
      final key = view().rows.single.key!;
      lease.act('confirm', key, 'block');
      port.writes.last.result.complete(
        const FriendCommandResult('rejected', error: 'rateLimited'),
      );
      await tester.pump();
      // Nothing was written: no lock, a read renews the references.
      expect(view().requiresRefresh, false);
      expect(port.reads.last.query, isNull);
      answer(port, directory('friend', ref: 'renewed-ref'));
      await tester.pump();
      final renewed = view();
      expect(renewed.results[renewed.rows.single.key], (
        action: 'block',
        error: 'rateLimited',
      ));
      expect(renewed.actions[renewed.rows.single.key], ['remove', 'block']);
      lease.dispose();
      await tester.pump();
    },
  );
  for (final entry in const {
    'send': 'none',
    'accept': 'incoming',
    'reject': 'incoming',
    'cancel': 'outgoing',
    'remove': 'friend',
    'block': 'friend',
    'unblock': 'blocked',
  }.entries) {
    testWidgets(
      '${entry.key} runs once on a current target and reports on its row',
      (tester) async {
        final port = CommandPort(), views = <Map<String, Object?>>[];
        final lease = MenuFriendsSession(port, views.add)..show(true);
        MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
        answer(port, directory('friend'));
        await tester.pump();
        if (entry.value == 'none') {
          lease.act('search', '', 'fixture');
          expect(port.reads.last.query, 'fixture');
          answer(port, directory('none', query: 'fixture'));
          await tester.pump();
        } else if (entry.value != 'friend') {
          lease.act('section', '', entry.value);
          answer(port, directory(entry.value));
          await tester.pump();
        }
        final section = view().section;
        final key = view().rows.single.key!;
        // Removing and blocking arrive only as 'confirm' (sent from the
        // renderer's confirmation dialog); everything else only as 'run'.
        final danger = const {'remove', 'block'}.contains(entry.key);
        final verb = danger ? 'confirm' : 'run';
        lease.act(verb, 'private-ref', entry.key);
        lease.act(verb, key, 'unknown-command');
        lease.act(danger ? 'run' : 'confirm', key, entry.key);
        expect(port.writes, isEmpty);
        expect(jsonEncode(views.last), isNot(contains('private-ref')));
        lease.act(verb, key, entry.key);
        lease.act(verb, key, entry.key);
        expect(port.writes.length, 1);
        expect(port.writes.single.action, entry.key);
        expect(port.writes.single.ref, 'private-ref');
        expect(view().busy, true);
        final reads = port.reads.length;
        port.writes.single.result.complete(
          FriendCommandResult('accepted', directory: directory('friend')),
        );
        await tester.pump();
        expect(view().busy, false);
        // No jump to another list (D118 甲): the result stays in place.
        expect(view().section, section);
        if (entry.value == 'none') {
          // The same search is renewed; the row returns with its new relation.
          expect(port.reads.length, reads + 1);
          expect(port.reads.last.query, 'fixture');
          answer(port, directory('outgoing', query: 'fixture'));
          await tester.pump();
        }
        final after = view();
        expect(after.feedback, 'success.${entry.key}');
        final row = after.rows.single;
        expect(after.results[row.key], (action: entry.key, error: null));
        if (entry.value == 'none') {
          expect(after.relations[row.key], 'outgoing');
          expect(after.actions[row.key], contains('cancel'));
        } else if (entry.value != 'friend') {
          // The person left this list: a read-only copy stays where it was.
          expect(after.kept, {row.key});
          expect(after.actions.containsKey(row.key), isFalse);
          lease.act('confirm', row.key!, 'remove');
          expect(port.writes.length, 1);
        }
        lease.dispose();
        await tester.pump();
      },
    );
  }
  testWidgets(
    'unknown result locks writes across reopen until explicit readback; late success is ignored',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final lease = MenuFriendsSession(port, views.add)..show(true);
      MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
      answer(port, directory('friend'));
      await tester.pump();
      final key = view().rows.single.key!;
      lease.act('confirm', key, 'remove');
      await tester.pump(const Duration(seconds: 16));
      expect(view().feedback, 'unknown');
      expect(view().requiresRefresh, true);
      final reads = port.reads.length;
      lease.show(false);
      lease.show(true);
      await tester.pump(const Duration(seconds: 20));
      expect(port.reads.length, reads);
      lease.act('confirm', key, 'remove');
      expect(port.writes.length, 1);
      lease.act('refresh', '', '');
      answer(port, directory('friend'));
      await tester.pump();
      expect(view().requiresRefresh, false);
      expect(view().feedback, 'reviewed');
      expect(port.writes.length, 1);
      port.writes.single.result.complete(
        FriendCommandResult('accepted', directory: directory('blocked')),
      );
      await tester.pump();
      expect(view().feedback, 'reviewed');
      lease.dispose();
      await tester.pump();
    },
  );
  testWidgets(
    'run revalidates after revocation, hide, account change and reused name',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final lease = MenuFriendsSession(port, views.add)..show(true);
      MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
      answer(port, directory('friend'));
      await tester.pump();
      final key = view().rows.single.key!;
      await tester.pump(const Duration(seconds: 10));
      answer(port, directory('friend', actions: []));
      await tester.pump();
      // Confirmed in the renderer after the grant was revoked: refused here.
      lease.act('confirm', key, 'block');
      expect(port.writes, isEmpty);
      expect(view().results[key], (action: 'block', error: 'targetChanged'));
      lease.show(false);
      lease.show(true);
      answer(port, directory('friend'));
      await tester.pump();
      final beforeAccount = view().rows.single.key!;
      port.events.add(null);
      lease.act(
        'search',
        '',
        'x',
      ); // invalid input must not republish previous account rows
      expect(view().rows, isEmpty);
      answer(port, directory('friend', ref: 'new-account-ref'));
      await tester.pump();
      expect(view().results, isEmpty);
      final current = view().rows.single.key!;
      // Keys never survive an account change.
      expect(current, isNot(beforeAccount));
      lease.act('confirm', beforeAccount, 'remove');
      expect(port.writes, isEmpty);
      lease.act('confirm', current, 'remove');
      expect(port.writes.single.ref, 'new-account-ref');
      port.events.add(null);
      answer(port, directory('friend', ref: 'third-account'));
      await tester.pump();
      port.writes.single.result.complete(
        FriendCommandResult('accepted', directory: directory('blocked')),
      );
      await tester.pump();
      expect(view().section, 'friends');
      expect(view().feedback, '');
      expect(view().results, isEmpty);
      lease.dispose();
      await tester.pump();
    },
  );
  testWidgets(
    'search is explicit, bounded, stale-safe and cannot grant relation-incompatible commands',
    (tester) async {
      final port = CommandPort(), views = <Map<String, Object?>>[];
      final lease = MenuFriendsSession(port, views.add)..show(true);
      MenuFriendsView view() => MenuFriendsView.parse(jsonEncode(views.last));
      answer(port, directory('friend'));
      await tester.pump();
      lease.act('search', '', 'x');
      lease.act('search', '', 'x' * 129);
      expect(port.reads.length, 1);
      lease.act('search', '', 'first');
      final stale = port.reads.last.result;
      lease.act('search', '', 'second');
      answer(
        port,
        directory('none', query: 'second', actions: ['send', 'remove']),
      );
      await tester.pump();
      final key = view().rows.single.key!;
      expect(view().actions[key], ['send']);
      lease.act('confirm', key, 'remove');
      expect(port.writes, isEmpty);
      stale.complete(
        FriendsReadResult(
          FriendsReadState.ready,
          snapshot: directory('friend', query: 'first'),
        ),
      );
      await tester.pump();
      expect(view().query, 'second');
      port.commandsAvailable = false;
      lease.act('run', key, 'send');
      expect(port.writes, isEmpty);
      lease.dispose();
      await tester.pump();
    },
  );
}
