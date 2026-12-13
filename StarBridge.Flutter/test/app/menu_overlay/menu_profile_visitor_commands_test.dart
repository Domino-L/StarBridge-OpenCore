import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profiles_session.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/platform/window/menu_preview_window_port.dart';
import 'package:starbridge_flutter/platform/window/menu_profile_navigation.dart';

import 'menu_profiles_session_test.dart' show fixtureProfile;

/// D117 part 2: friend commands from a visitor profile window in the game
/// menu. The renderer sends command names only; the primary engine keeps the
/// references and revalidates every command.
class _Port implements UserInteractionPort {
  _Port(this.relation, {this.failSocial = false});
  String relation;
  final bool failSocial;
  final changes = StreamController<void>.broadcast();
  final commands = <(String, String)>[];
  int socialReads = 0;
  Completer<FriendCommandResult>? pending;
  Completer<PersonalProfileSnapshot>? profilePending;

  @override
  Stream<void> get invalidations => changes.stream;
  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async =>
      profilePending?.future ?? fixtureProfile;
  @override
  Future<FriendRow?> social(UserTarget target) async {
    socialReads++;
    if (failSocial) throw StateError('relationship read failed');
    return FriendRow(
      'Fixture pilot',
      'Fixture-Pilot',
      relation,
      DateTime.utc(2026),
      targetRef: 'private-social-ref',
      chatTargetRef: 'private-chat-ref',
      actions: friendActionsFor(relation),
    );
  }

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    commands.add((action, reference));
    if (pending case final result?) return result.future;
    return const FriendCommandResult('accepted');
  }

  @override
  Future<void> close() async {}
}

class _Opener implements MenuChatOpener {
  final opened = <MenuChatTarget?>[];
  @override
  void openChat(MenuChatTarget? target) => opened.add(target);
}

void main() {
  late List<_Port> ports;
  late List<Map<String, Object?>> views;
  late bool accountCurrent;
  late MenuProfilesSession session;
  late String relation;
  late bool failSocial;
  Completer<PersonalProfileSnapshot>? nextProfile;

  Map<String, Object?> last() => views.last;

  setUp(() {
    ports = [];
    views = [];
    accountCurrent = true;
    relation = 'friend';
    failSocial = false;
    nextProfile = null;
    session = MenuProfilesSession(() {
      final port = _Port(relation, failSocial: failSocial)
        ..profilePending = nextProfile;
      ports.add(port);
      return port;
    }, views.add);
  });
  Future<void> open(WidgetTester tester) async {
    session.open(
      'p1',
      MenuProfileTarget(
        source: 'friend',
        reference: 'private-profile-ref',
        query: '',
        isCurrent: () => true,
        isAccountCurrent: () => accountCurrent,
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the window gets the relationship and command names, no refs', (
    tester,
  ) async {
    await open(tester);
    expect(ports.single.socialReads, 1);
    expect(last()['state'], 'ready');
    expect(last()['social'], {
      'relationship': 'friend',
      'actions': ['remove', 'block'],
      'chat': true,
    });
    final wire = jsonEncode(views);
    expect(wire, isNot(contains('private-social-ref')));
    expect(wire, isNot(contains('private-chat-ref')));
    expect(wire, isNot(contains('private-profile-ref')));
    session.dispose();
    await tester.pump();
  });

  testWidgets('message resolves the chat from the current row only', (
    tester,
  ) async {
    await open(tester);
    final chat = session.chatTarget('p1')!;
    expect(chat.reference, 'private-chat-ref');
    expect(chat.name, 'Fixture pilot');
    expect(session.chatTarget('p2'), isNull);
    accountCurrent = false;
    expect(session.chatTarget('p1'), isNull);
    session.dispose();
    await tester.pump();
  });

  // D117 R1 P1-1: the 30 s poll and a manual refresh wait for a running
  // command instead of closing its port; one read follows the command.
  testWidgets('a refresh during a command waits and reads once after it', (
    tester,
  ) async {
    await open(tester);
    final port = ports.single..pending = Completer<FriendCommandResult>();
    session.command('p1', 'confirm', 'block');
    await tester.pump();
    session.refresh('p1');
    session.refresh('p1');
    // Let a port release (if one started) finish on the real loop.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(ports, hasLength(1));
    port.pending!.complete(const FriendCommandResult('accepted'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(ports, hasLength(2));
    expect(port.commands, [('block', 'private-social-ref')]);
    session.dispose();
    await tester.pump();
  });

  // D117 R1 P1-2: while a read renews the port, the window gets no message
  // button and no chat target; commands wait.
  testWidgets('a renewing read takes message and chat away until it ends', (
    tester,
  ) async {
    await open(tester);
    expect((last()['social'] as Map)['chat'], isTrue);
    nextProfile = Completer<PersonalProfileSnapshot>();
    session.refresh('p1');
    await tester.pump();
    expect((last()['social'] as Map)['chat'], isFalse);
    expect(last()['friendBusy'], isTrue);
    expect(session.chatTarget('p1'), isNull);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    nextProfile!.complete(fixtureProfile);
    await tester.pumpAndSettle();
    expect((last()['social'] as Map)['chat'], isTrue);
    expect(last()['friendBusy'], isNull);
    expect(session.chatTarget('p1'), isNotNull);
    session.dispose();
    await tester.pump();
  });

  testWidgets('a blocked person has no chat from the window', (tester) async {
    relation = 'blocked';
    await open(tester);
    expect(session.chatTarget('p1'), isNull);
    session.dispose();
    await tester.pump();
  });

  testWidgets('a confirmed remove runs with the kept ref and reads again', (
    tester,
  ) async {
    await open(tester);
    relation = 'none';
    session.command('p1', 'confirm', 'remove');
    await tester.pumpAndSettle();
    // Releasing the old port cancels its subscription on the real loop.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(ports.first.commands, [('remove', 'private-social-ref')]);
    expect(last()['friendResult'], {
      'seq': 1,
      'command': 'remove',
      'status': 'accepted',
    });
    // The read after the command renews the port and the relationship.
    expect(ports.length, 2);
    expect((last()['social'] as Map)['relationship'], 'none');
    expect(jsonEncode(views), isNot(contains('private-social-ref')));
    session.dispose();
    await tester.pump();
  });

  for (final (mode, command) in [
    ('run', 'remove'),
    ('run', 'block'),
    ('confirm', 'send'),
    ('confirm', 'unblock'),
    ('other', 'remove'),
    ('run', 'delete-everything'),
  ]) {
    testWidgets('$mode $command is refused before anything runs', (
      tester,
    ) async {
      await open(tester);
      final before = views.length;
      session.command('p1', mode, command);
      await tester.pumpAndSettle();
      expect(ports.single.commands, isEmpty);
      expect(views.length, before);
      session.dispose();
      await tester.pump();
    });
  }

  testWidgets('a command the relationship does not allow runs nothing', (
    tester,
  ) async {
    await open(tester);
    session.command('p1', 'run', 'send');
    await tester.pumpAndSettle();
    expect(ports.first.commands, isEmpty);
    expect(
      views.any((v) {
        final result = v['friendResult'];
        return result is Map &&
            result['command'] == 'send' &&
            result['error'] == 'targetChanged';
      }),
      isTrue,
    );
    session.dispose();
    await tester.pump();
  });

  testWidgets('a switched account revokes the window and runs nothing', (
    tester,
  ) async {
    await open(tester);
    accountCurrent = false;
    session.command('p1', 'confirm', 'block');
    await tester.pumpAndSettle();
    expect(ports.single.commands, isEmpty);
    expect(last(), {'window': 'p1', 'state': 'revoked'});
    session.dispose();
    await tester.pump();
  });

  testWidgets('a closed window or a running command takes no command', (
    tester,
  ) async {
    await open(tester);
    final port = ports.single..pending = Completer<FriendCommandResult>();
    session.command('p1', 'confirm', 'block');
    await tester.pump();
    expect(last()['friendBusy'], isTrue);
    session.command('p1', 'confirm', 'remove');
    await tester.pump();
    expect(port.commands, [('block', 'private-social-ref')]);
    session.closeWindow('p1');
    port.pending!.complete(const FriendCommandResult('accepted'));
    await tester.pumpAndSettle();
    final after = views.length;
    session.command('p1', 'confirm', 'remove');
    await tester.pumpAndSettle();
    expect(port.commands, hasLength(1));
    expect(views.length, after);
    session.dispose();
    await tester.pump();
  });

  // D117 R1 P2: a failed relationship read still gives the window a social
  // section (copy entries stay) and keeps the last command result.
  testWidgets('a failed relationship read keeps the window and the result', (
    tester,
  ) async {
    await open(tester);
    failSocial = true;
    session.command('p1', 'confirm', 'remove');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect(ports, hasLength(2));
    expect(last()['social'], {
      'relationship': 'unknown',
      'actions': <String>[],
      'chat': false,
      'failed': true,
    });
    expect((last()['friendResult'] as Map)['status'], 'accepted');
    expect(session.chatTarget('p1'), isNull);
    failSocial = false;
    session.refresh('p1');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    expect((last()['social'] as Map)['relationship'], 'friend');
    expect((last()['social'] as Map)['failed'], isNull);
    expect((last()['friendResult'] as Map)['status'], 'accepted');
    session.dispose();
    await tester.pump();
  });

  // D117 R2 P2: "message" that meets a renewing read keeps the open chat
  // and tells the window; a friends row keeps its old behaviour.
  testWidgets('message during a renewing read tells the window', (
    tester,
  ) async {
    await open(tester);
    final opener = _Opener();
    nextProfile = Completer<PersonalProfileSnapshot>();
    session.refresh('p1');
    await tester.pump();
    expect(openMenuWindowChat('profile', 'p1', session, opener), isFalse);
    await tester.pump();
    expect(opener.opened, isEmpty);
    expect(last()['chatMissed'], 1);
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    nextProfile!.complete(fixtureProfile);
    await tester.pumpAndSettle();
    expect((last()['social'] as Map)['chat'], isTrue);
    expect(openMenuWindowChat('profile', 'p1', session, opener), isTrue);
    expect(opener.opened.single?.reference, 'private-chat-ref');
    expect(last()['chatMissed'], 1);
    expect(openMenuWindowChat('friend', 'missing', session, opener), isTrue);
    expect(opener.opened, hasLength(2));
    expect(opener.opened.last, isNull);
    session.dispose();
    await tester.pump();
  });
}
