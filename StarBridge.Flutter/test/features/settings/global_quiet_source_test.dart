import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/global_quiet/global_quiet_source.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';

void main() {
  test('expiry before the first taskbar binding still suppresses growth', () async {
    final fixture = _TaskbarQuietFixture();
    await fixture.expireQuiet();
    fixture.advance(const Duration(seconds: 2));
    fixture.bind();
    await fixture.expectGrowth(flashes: false);
  });

  test('a replacement taskbar binding retains the five-second window', () async {
    final fixture = _TaskbarQuietFixture();
    fixture.bind();
    await fixture.expireQuiet();
    fixture.advance(const Duration(seconds: 2));
    await fixture.expectGrowth(flashes: false);
    fixture.bind();
    await fixture.expectGrowth(flashes: false);
  });

  test('a first taskbar binding after five seconds flashes for growth', () async {
    final fixture = _TaskbarQuietFixture();
    await fixture.expireQuiet();
    fixture.advance(const Duration(seconds: 6));
    fixture.bind();
    await fixture.expectGrowth(flashes: true);
  });

  test('wall-clock rollback inside the window cannot delay its expiry', () async {
    final fixture = _TaskbarQuietFixture();
    await fixture.expireQuiet();
    fixture.bind();
    fixture.advance(const Duration(seconds: 2));
    fixture.now = fixture.now.subtract(const Duration(hours: 1));
    await fixture.expectGrowth(flashes: false);
    fixture.advance(const Duration(seconds: 3));
    await fixture.expectGrowth(flashes: true);
  });

  test('wall-clock rollback after expiry cannot reopen the window', () async {
    final fixture = _TaskbarQuietFixture();
    await fixture.expireQuiet();
    fixture.bind();
    fixture.advance(const Duration(hours: 1, seconds: 2));
    await fixture.expectGrowth(flashes: true);
    fixture.now = fixture.now.subtract(const Duration(hours: 1));
    await fixture.expectGrowth(flashes: true);
  });

  test('a late older read cannot replace a newer evaluation', () async {
    final fixture = _Fixture(deferReads: true);
    final source = GlobalQuietSource(fixture.session);
    addTearDown(() async {
      source.dispose();
      await fixture.close();
    });
    final second = source.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(fixture.requests, hasLength(2));
    await fixture.respond(fixture.requests[1], evaluation: {
      'active': true,
      'reason': 'schedule',
    });
    await second;
    expect(source.value.active, isTrue);
    await fixture.respond(fixture.requests[0]);
    await Future<void>.delayed(Duration.zero);
    expect(source.value.active, isTrue);
  });

  test('an event invalidates every already outstanding read', () async {
    final fixture = _Fixture(deferReads: true);
    final source = GlobalQuietSource(fixture.session);
    addTearDown(() async {
      source.dispose();
      await fixture.close();
    });
    final second = source.refresh();
    await Future<void>.delayed(Duration.zero);
    fixture.current = {'active': true, 'reason': 'schedule'};
    await fixture.changed();
    await Future<void>.delayed(Duration.zero);
    expect(source.value.active, isTrue);
    fixture.current = {'active': false, 'reason': 'none'};
    await fixture.respond(fixture.requests[0]);
    await fixture.respond(fixture.requests[1]);
    await second;
    expect(source.value.active, isTrue);
  });

  test('reading value after a wall clock jump expires and rereads', () async {
    final fixture = _Fixture();
    var now = DateTime.utc(2026, 11, 26, 12);
    final end = now.add(const Duration(hours: 1));
    fixture.current = {
      'active': true,
      'reason': 'manual',
      'untilUtc': end.toIso8601String(),
    };
    final source = GlobalQuietSource(fixture.session, now: () => now);
    addTearDown(() async {
      source.dispose();
      await fixture.close();
    });
    await Future<void>.delayed(Duration.zero);
    expect(source.value.active, isTrue);
    now = end.add(const Duration(seconds: 1));
    expect(source.value.active, isFalse);
    expect(source.value.untilUtc, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(fixture.requests.map((request) => request.name), [
      'notificationDnd.read',
      'notificationDnd.read',
    ]);
  });

  test(
    'reads, applies changed events and turns off at the local deadline',
    () async {
      final fixture = _Fixture();
      var now = DateTime.utc(2026, 11, 26, 12);
      final end = now.add(const Duration(seconds: 1));
      fixture.current = {
        'active': true,
        'reason': 'manual',
        'untilUtc': end.toIso8601String(),
      };
      final source = GlobalQuietSource(fixture.session, now: () => now);
      addTearDown(() async {
        source.dispose();
        await fixture.close();
      });
      await Future<void>.delayed(Duration.zero);
      expect(fixture.requests.single.name, 'notificationDnd.read');
      expect(fixture.requests.single.payload, {'schemaVersion': 1});
      expect(source.value.active, isTrue);
      expect(source.value.reason, GlobalQuietReason.manual);
      expect(source.value.untilUtc, end);
      expect(source.value.defaultDuration.kind, 'hours1');

      fixture.exception = true;
      fixture.current['reason'] = 'schedule';
      await fixture.changed();
      await Future<void>.delayed(Duration.zero);
      expect(source.value.reason, GlobalQuietReason.schedule);
      expect(source.value.rallyException, isTrue);

      final expired = Completer<void>();
      source.addListener(() {
        if (!source.value.active && !expired.isCompleted) expired.complete();
      });
      now = end;
      await expired.future.timeout(const Duration(seconds: 5));
      await Future<void>.delayed(Duration.zero);
      expect(source.value.active, isFalse);
      expect(source.value.untilUtc, isNull);
      expect(fixture.requests.map((r) => r.name), [
        'notificationDnd.read',
        'notificationDnd.read',
      ]);
    },
  );

  test('older Host stays inactive and sends no requests', () async {
    final fixture = _Fixture(supported: false);
    final source = GlobalQuietSource(fixture.session);
    await fixture.changed();
    await source.refresh();
    await source.turnOn();
    await source.turnOff();
    await source.save(
      expectedRevision: 0,
      defaultDuration: const GlobalQuietDuration.preset('hours2'),
      schedules: [],
      rallyException: true,
    );
    expect(source.value.active, isFalse);
    expect(source.value.allowsRally, isTrue);
    expect(fixture.requests, isEmpty);
    source.dispose();
    await fixture.close();
  });

  test('writes use exact Host fields and no account context', () async {
    final fixture = _Fixture();
    final source = GlobalQuietSource(fixture.session);
    await source.turnOn();
    await source.turnOn(const GlobalQuietDuration.minutes(45));
    await source.turnOff();
    final schedule = GlobalQuietSchedule(
      id: 'night',
      start: '23:00',
      end: '07:00',
      days: [1, 7],
    );
    await source.save(
      expectedRevision: source.value.revision,
      defaultDuration: const GlobalQuietDuration.until(
        time: '08:00',
        day: 'tomorrow',
      ),
      schedules: [schedule],
      rallyException: true,
    );
    expect(fixture.requests.map((r) => r.name), [
      'notificationDnd.read',
      'notificationDnd.turnOn',
      'notificationDnd.turnOn',
      'notificationDnd.turnOff',
      'notificationDnd.save',
    ]);
    expect(fixture.requests.map((r) => r.accountContext), everyElement(isNull));
    expect(fixture.requests.map((r) => r.payload), [
      {'schemaVersion': 1},
      {'schemaVersion': 1},
      {
        'schemaVersion': 1,
        'duration': {'kind': 'minutes', 'minutes': 45},
      },
      {'schemaVersion': 1},
      {
        'schemaVersion': 1,
        'expectedRevision': 3,
        'defaultDuration': {
          'kind': 'until',
          'time': '08:00',
          'day': 'tomorrow',
        },
        'schedules': [
          {
            'id': 'night',
            'start': '23:00',
            'end': '07:00',
            'days': [1, 7],
          },
        ],
        'rallyException': true,
      },
    ]);
    expect(source.value.schedules.single.days, [1, 7]);
    expect(source.value.defaultDuration.time, '08:00');
    expect(source.value.rallyException, isTrue);

    fixture.defaultDuration = {'kind': 'hours2'};
    fixture.revision++;
    await fixture.changed();
    await Future<void>.delayed(Duration.zero);
    expect(source.value.defaultDuration.kind, 'hours2');
    expect(source.value.revision, 5);
    fixture.session.acceptHostCapabilities([]);
    expect(source.value.active, isFalse);
    expect(source.value.schedules, isEmpty);
    source.dispose();
    await fixture.close();
  });
}

final class _TaskbarQuietFixture {
  _TaskbarQuietFixture() {
    host.current = {
      'active': true,
      'reason': 'schedule',
      'untilUtc': now.add(const Duration(hours: 1)).toIso8601String(),
    };
    source = GlobalQuietSource(
      host.session,
      now: () => now,
      elapsed: () => elapsed,
    );
    addTearDown(() async {
      binding?.dispose();
      source.dispose();
      arrivals.dispose();
      unread.dispose();
      work.dispose();
      await host.close();
    });
  }

  final host = _Fixture();
  final scope = TaskbarAttentionScope();
  final arrivals = ValueNotifier(0);
  final unread = ValueNotifier(0);
  final work = ValueNotifier(0);
  final publications = <Map<String, Object?>>[];
  DateTime now = DateTime.utc(2026, 11, 26, 12);
  Duration elapsed = Duration.zero;
  late final GlobalQuietSource source;
  TaskbarAttentionBinding? binding;
  int chatFlashes = 0;

  Future<void> expireQuiet() async {
    await Future<void>.delayed(Duration.zero);
    expect(source.value.active, isTrue);
    advance(const Duration(hours: 1));
    source.checkExpiry();
    await Future<void>.delayed(Duration.zero);
    expect(source.value.active, isFalse);
  }

  void advance(Duration duration) {
    now = now.add(duration);
    elapsed += duration;
  }

  void bind() {
    binding?.dispose();
    binding = TaskbarAttentionBinding(
      scope: scope,
      changes: [source, unread, work],
      pending: () => unread.value > 0 || work.value > 0,
      reduceMotion: () => false,
      chatFlash: TaskbarChatFlash(
        flashPending: () => work.value > 0,
        messagesPending: () => unread.value > 0,
        workCounts: () => [work.value],
        mode: () => 'always',
        arrivals: arrivals,
        quiet: () => source.value.active,
        postQuietBaselineActive: () => source.postQuietBaselineActive,
        startupQuietPending: () => source.value.awaitingInitialEvaluation,
      ),
      publish: (value) async => publications.add(value),
      publishArrival: () async {
        chatFlashes++;
      },
    );
  }

  Future<void> expectGrowth({required bool flashes}) async {
    final previousFlashes = chatFlashes;
    arrivals.value++;
    unread.value++;
    work.value++;
    await Future<void>.delayed(Duration.zero);
    expect(publications.last['quiet'], isFalse);
    expect(publications.last['pending'], isTrue);
    expect(publications.last['flashPending'], flashes);
    expect(publications.last['messagesPending'], flashes);
    expect(chatFlashes - previousFlashes, flashes ? 1 : 0);
  }
}

final class _Fixture {
  _Fixture({bool supported = true, bool deferReads = false}) {
    if (supported) {
      session.acceptHostCapabilities([
        'notificationDnd.read',
        'notificationDnd.turnOn',
        'notificationDnd.turnOff',
        'notificationDnd.save',
      ]);
    }
    subscription = pair.host.incoming.listen((request) {
      requests.add(request);
      if (request.name != 'notificationDnd.read') revision++;
      if (request.name == 'notificationDnd.save') {
        defaultDuration = request.payload['defaultDuration']!;
        schedules = request.payload['schedules']!;
        exception = request.payload['rallyException'] == true;
      }
      if (!deferReads || request.name != 'notificationDnd.read') {
        unawaited(respond(request));
      }
    });
  }

  Future<void> respond(
    BridgeEnvelope request, {
    Map<String, Object?>? evaluation,
  }) => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'response',
      name: request.name,
      correlationId: request.correlationId,
      sessionGeneration: request.sessionGeneration,
      status: 'ok',
      payload: {
        'schemaVersion': 1,
        'revision': revision,
        'current': evaluation ?? current,
        'rallyException': exception,
        'defaultDuration': defaultDuration,
        'schedules': schedules,
      },
    ),
  );
  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 1,
  );
  late final StreamSubscription<BridgeEnvelope> subscription;
  final requests = <BridgeEnvelope>[];
  var revision = 0, sequence = 0;
  var exception = false;
  Map<String, Object?> current = {'active': false, 'reason': 'none'};
  Object defaultDuration = {'kind': 'hours1'};
  Object schedules = [];

  Future<void> changed() => pair.host.send(
    BridgeEnvelope(
      protocolVersion: 1,
      messageType: 'event',
      name: 'notificationDnd.changed',
      sequence: ++sequence,
      sessionGeneration: session.activeGeneration,
      payload: {
        'schemaVersion': 1,
        'revision': revision,
        ...current,
        'rallyException': exception,
      },
    ),
  );

  Future<void> close() async {
    await subscription.cancel();
    await session.close();
    await pair.host.close();
  }
}
