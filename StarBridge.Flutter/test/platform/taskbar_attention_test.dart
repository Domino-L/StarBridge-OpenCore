import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import '../features/party_rooms/party_rooms_test.dart'
    show TestRoomsPort, ready, wire, room;

void main() {
  test('unread and work growth within five seconds only update the badge', () async {
    var elapsed = Duration.zero;
    final quiet = ValueNotifier(true);
    final unread = ValueNotifier(0);
    final arrivals = ValueNotifier(0);
    final work = ValueNotifier(0);
    final reduceMotion = ValueNotifier(false);
    final publications = <Map<String, Object?>>[];
    var chatFlashes = 0;
    final binding = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [quiet, unread, work, reduceMotion],
      pending: () => unread.value > 0 || work.value > 0,
      reduceMotion: () => reduceMotion.value,
      chatFlash: TaskbarChatFlash(
        flashPending: () => work.value > 0,
        messagesPending: () => unread.value > 0,
        workCounts: () => [work.value],
        mode: () => 'always',
        arrivals: arrivals,
        quiet: () => quiet.value,
        postQuietBaselineActive: () => elapsed < const Duration(seconds: 5),
      ),
      publish: (value) async => publications.add(value),
      publishArrival: () async {
        chatFlashes++;
      },
    );
    addTearDown(() {
      binding.dispose();
      for (final notifier in [quiet, unread, arrivals, work, reduceMotion]) {
        notifier.dispose();
      }
    });
    Future<void> flush() => Future<void>.delayed(Duration.zero);
    void publishDirectory(int total) {
      if (total > unread.value) arrivals.value++;
      unread.value = total;
    }

    quiet.value = false;
    elapsed += const Duration(seconds: 1);
    publishDirectory(2);
    work.value = 2;
    await flush();
    expect(publications.last['quiet'], isFalse);
    expect(publications.last['pending'], isTrue);
    expect(publications.last['messagesPending'], isFalse);
    expect(publications.last['flashPending'], isFalse);
    expect(chatFlashes, 0);

    elapsed += const Duration(seconds: 4);
    reduceMotion.value = true;
    await flush();
    expect(publications.last['messagesPending'], isFalse);
    expect(publications.last['flashPending'], isFalse);
    expect(chatFlashes, 0);

    reduceMotion.value = false;
    publishDirectory(3);
    work.value = 3;
    await flush();
    expect(publications.last['messagesPending'], isTrue);
    expect(publications.last['flashPending'], isTrue);
    expect(chatFlashes, 1);

    quiet.value = true;
    work.value = 5;
    work.value = 3;
    elapsed = Duration.zero;
    quiet.value = false;
    elapsed += const Duration(seconds: 5);
    publishDirectory(3);
    work.value = 3;
    publishDirectory(4);
    work.value = 4;
    await flush();
    expect(publications.last['messagesPending'], isTrue);
    expect(publications.last['flashPending'], isTrue);
    expect(chatFlashes, 2);
  });

  test('organization replies and pending management share the baseline window', () async {
    var elapsed = Duration.zero;
    final quiet = ValueNotifier(true);
    final organizationA = Completer<int>();
    final organizationB = Completer<int>();
    final organizationUnread = ValueNotifier(0);
    Future<void> receiveOrganization(Future<int> reply) async {
      final unread = await reply;
      organizationUnread.value += unread;
    }
    final first = receiveOrganization(organizationA.future);
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 1,
    );
    final inbox = NotificationInboxController(session);
    final management = inbox.pendingManagement;
    final arrivals = ValueNotifier(0);
    final emitted = <Map<String, Object?>>[];
    bool hasWork() => organizationUnread.value > 0 || management.value > 0;
    final binding = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [quiet, organizationUnread, management],
      pending: hasWork,
      reduceMotion: () => false,
      chatFlash: TaskbarChatFlash(
        flashPending: hasWork,
        messagesPending: () => false,
        workCounts: () => [organizationUnread.value, management.value],
        mode: () => 'always',
        quiet: () => quiet.value,
        postQuietBaselineActive: () => elapsed < const Duration(seconds: 5),
        arrivals: arrivals,
      ),
      publish: (value) async => emitted.add(value),
    );
    addTearDown(() async {
      binding.dispose();
      quiet.dispose();
      organizationUnread.dispose();
      arrivals.dispose();
      inbox.dispose();
      await session.close();
      await pair.host.close();
    });
    Future<void> expectBadgeOnly() async {
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last['pending'], isTrue);
      expect(emitted.last['flashPending'], isFalse);
      expect(emitted.any((value) => value['flashPending'] == true), isFalse);
    }

    quiet.value = false;
    final second = receiveOrganization(organizationB.future);
    elapsed += const Duration(seconds: 1);
    organizationA.complete(2);
    await first;
    expect(organizationUnread.value, 2);
    await expectBadgeOnly();

    elapsed += const Duration(seconds: 1);
    organizationB.complete(1);
    await second;
    expect(organizationUnread.value, 3);
    await expectBadgeOnly();

    elapsed += const Duration(seconds: 1);
    expect(management.value, 0);
    await pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'notificationSettings.pendingManagement',
        sessionGeneration: 1,
        sequence: 1,
        payload: {'schemaVersion': 1, 'count': 1},
      ),
    );
    await expectBadgeOnly();
    expect(management.value, 1);

    elapsed += const Duration(seconds: 3);
    await Future<void>.delayed(Duration.zero);
    expect(emitted.last['flashPending'], isFalse);
    organizationUnread.value++;
    await Future<void>.delayed(Duration.zero);
    expect(emitted.last['flashPending'], isTrue);
  });

  test('quiet restores pending badge without replaying either window flash', () async {
    var elapsed = const Duration(seconds: 5);
    final quiet = ValueNotifier(false);
    final work = ValueNotifier(1);
    final unread = ValueNotifier(1);
    final arrivals = ValueNotifier(0);
    final emitted = <Map<String, Object?>>[];
    var chatArrivals = 0;
    final binding = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [quiet, work, unread],
      pending: () => work.value > 0 || unread.value > 0,
      reduceMotion: () => false,
      chatFlash: TaskbarChatFlash(
        flashPending: () => work.value > 0,
        workCounts: () => [work.value],
        messagesPending: () => unread.value > 0,
        mode: () => 'always',
        quiet: () => quiet.value,
        postQuietBaselineActive: () => elapsed < const Duration(seconds: 5),
        arrivals: arrivals,
      ),
      publish: (value) async => emitted.add(value),
      publishArrival: () async {
        chatArrivals++;
      },
    );
    Future<void> flush() => Future<void>.delayed(Duration.zero);
    await flush();
    expect(emitted.last['flashPending'], isTrue);
    expect(emitted.last['messagesPending'], isTrue);
    quiet.value = true;
    work.value++;
    unread.value++;
    arrivals.value++;
    await flush();
    expect(emitted.last, containsPair('quiet', true));
    expect(emitted.last, containsPair('flashPending', false));
    expect(emitted.last, containsPair('messagesPending', false));
    expect(chatArrivals, 0);
    elapsed = Duration.zero;
    quiet.value = false;
    await flush();
    expect(emitted.last, containsPair('quiet', false));
    expect(emitted.last, containsPair('pending', true));
    expect(emitted.last, containsPair('flashPending', false));
    expect(emitted.last, containsPair('messagesPending', false));
    expect(chatArrivals, 0);
    elapsed += const Duration(seconds: 5);
    work.value++;
    arrivals.value++;
    unread.value++;
    await flush();
    expect(emitted.last, containsPair('flashPending', true));
    expect(emitted.last, containsPair('messagesPending', true));
    expect(chatArrivals, 1);
    binding.dispose();
    quiet.dispose();
    work.dispose();
    unread.dispose();
    arrivals.dispose();
  });

  test('independent application bindings do not silence each other', () async {
    final firstChanges = ValueNotifier(false);
    final secondChanges = ValueNotifier(false);
    final firstEvents = <Map<String, Object?>>[];
    final secondEvents = <Map<String, Object?>>[];
    final first = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [firstChanges],
      pending: () => firstChanges.value,
      reduceMotion: () => false,
      publish: (value) async => firstEvents.add(value),
    );
    final second = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [secondChanges],
      pending: () => secondChanges.value,
      reduceMotion: () => false,
      publish: (value) async => secondEvents.add(value),
    );
    firstChanges.value = true;
    secondChanges.value = true;
    await Future<void>.delayed(Duration.zero);
    expect(firstEvents.last['pending'], true);
    expect(secondEvents.last['pending'], true);
    first.dispose();
    await Future<void>.delayed(Duration.zero);
    expect(firstEvents.last['pending'], false);
    expect(secondEvents.last['pending'], true);
    second.dispose();
    firstChanges.dispose();
    secondChanges.dispose();
  });
  test('room pending attention survives read failure until confirmed completion or denial', () async {
    final mine = room('a')
      ..['viewerIsHost'] = true
      ..['pendingApplications'] = [
        {
          'applicationId': 'synthetic',
          'callsign': 'Applicant',
          'gameId': 'Example',
          'createdAt': '2026-09-06T11:00:00Z',
        },
      ];
    final port = TestRoomsPort()
      ..result = ready(wire(current: 'a', rooms: [mine]));
    final module = PartyRoomsModule(port);
    await module.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(module.activityCount.value, 1);
    module.select('a');
    await Future<void>.delayed(Duration.zero);
    expect(module.applicationCount, 1);
    expect(module.activityCount.value, 1);
    port.result = const RoomReadResult(RoomReadState.unavailable);
    await module.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(module.activityCount.value, 1);
    port.result = const RoomReadResult(
      RoomReadState.unavailable,
      failure: 'forbidden',
    );
    await module.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(module.activityCount.value, 0);
    module.dispose();
  });
  test(
    'all sources retain attention until every unread/task is cleared',
    () async {
      final sources = List.generate(7, (_) => ValueNotifier(0));
      final reduce = ValueNotifier(false);
      final emitted = <Map<String, Object?>>[];
      final binding = TaskbarAttentionBinding(
        scope: TaskbarAttentionScope(),
        changes: [...sources, reduce],
        pending: () => sources.any((v) => v.value > 0),
        reduceMotion: () => reduce.value,
        publish: (v) async => emitted.add(v),
      );
      await Future<void>.delayed(Duration.zero);
      for (final source in sources) {
        source.value = 1;
        await Future<void>.delayed(Duration.zero);
        expect(emitted.last['pending'], true);
      }
      expect(
        emitted.length,
        2,
      ); // No restart on bursts or different positive count.
      for (final source in sources.take(6)) {
        source.value = 0;
      }
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last['pending'], true);
      reduce.value = true;
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last, {'pending': true, 'reduceMotion': true});
      sources.last.value = 0;
      await Future<void>.delayed(Duration.zero);
      expect(emitted.last['pending'], false);
      binding.dispose();
      for (final source in sources) {
        source.dispose();
      }
      reduce.dispose();
    },
  );
  test('old in-flight binding cannot clear its replacement', () async {
    final scope = TaskbarAttentionScope();
    final gate = Completer<void>();
    final change = ValueNotifier(0);
    final old = <Map<String, Object?>>[], next = <Map<String, Object?>>[];
    final first = TaskbarAttentionBinding(
      scope: scope,
      changes: [change],
      pending: () => true,
      reduceMotion: () => false,
      publish: (v) async {
        old.add(v);
        await gate.future;
      },
    );
    first.dispose();
    final second = TaskbarAttentionBinding(
      scope: scope,
      changes: [change],
      pending: () => true,
      reduceMotion: () => false,
      publish: (v) async => next.add(v),
    );
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(old, [
      {'pending': true, 'reduceMotion': false},
    ]);
    expect(next.last['pending'], true);
    second.dispose();
    change.dispose();
  });
  test(
    'pending management is fenced and independent from inbox read receipts',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 1,
      );
      final inbox = NotificationInboxController(session);
      var sequence = 0;
      Future<void> emit(
        String name,
        Map<String, Object?> payload, {
        int generation = 1,
      }) async {
        await pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'event',
            name: name,
            sessionGeneration: generation,
            sequence: ++sequence,
            payload: payload,
          ),
        );
        await Future<void>.delayed(Duration.zero);
      }

      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': 2,
      });
      expect(inbox.pendingManagement.value, 2);
      inbox.unread.value = 0; // Reading the inbox isn't approving applicants.
      expect(inbox.pendingManagement.value, 2);
      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': -1,
      });
      expect(inbox.pendingManagement.value, 2);
      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': 0,
      }, generation: 0);
      expect(inbox.pendingManagement.value, 2);
      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': 0,
      });
      expect(inbox.pendingManagement.value, 0);
      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': 3,
      });
      await emit('account.changed', {'schemaVersion': 1}, generation: 2);
      expect(inbox.pendingManagement.value, 0);
      await emit('notificationSettings.pendingManagement', {
        'schemaVersion': 1,
        'count': 10,
      });
      expect(inbox.pendingManagement.value, 0);
      inbox.dispose();
      await session.close();
      await pair.host.close();
    },
  );
}
