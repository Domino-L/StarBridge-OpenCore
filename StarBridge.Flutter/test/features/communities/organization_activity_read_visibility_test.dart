import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_read_notice.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

const _target = (type: 'COMMUNITY', id: 'EXAMPLE');

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

OrganizationActivityReader _reader(
  WidgetTester tester,
  ActivityWire wire, {
  DateTime Function()? now,
}) {
  final reader = OrganizationActivityReader(
    wire.session,
    _target,
    now: now ?? tester.binding.clock.now,
  )..setActive(true);
  addTearDown(() async {
    reader.dispose();
    await wire.session.close();
  });
  return reader;
}

void main() {
  testWidgets(
    'hidden main backoff and invalidations merge into one visible read',
    (tester) async {
      final wire = ActivityWire()
        ..readError = 'activities.readBudgetExceeded'
        ..retryAfterSeconds = 2;
      final reader = _reader(tester, wire);
      await _settle(tester);
      expect(wire.reads, hasLength(1));
      reader.setActive(false);
      await tester.pump(const Duration(seconds: 2));
      await _settle(tester);
      expect(
        reader.retryAfterSeconds,
        2,
        reason: 'Hidden countdown timers are cancelled; show reconciles the deadline',
      );
      expect(wire.reads, hasLength(1));
      for (var i = 0; i < 3; i++) {
        wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      }
      await _settle(tester);
      await tester.pump(const Duration(seconds: 60));
      expect(wire.reads, hasLength(1), reason: 'no hidden retry loop');
      wire.readError = null;
      reader.setActive(true);
      await _settle(tester);
      expect(wire.reads, hasLength(2));
      expect(reader.status, OrganizationActivityStatus.ready);
      expect(wire.registrations, hasLength(1));
    },
  );

  testWidgets('hidden invalidations bypass a fresh cache only on return', (
    tester,
  ) async {
    final wire = ActivityWire();
    final reader = _reader(tester, wire);
    await _settle(tester);
    reader.setActive(false);
    for (var i = 0; i < 3; i++) {
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
    }
    await _settle(tester);
    expect(wire.reads, hasLength(1));
    reader.setActive(true);
    await _settle(tester);
    expect(wire.reads, hasLength(2));
    reader.setActive(false);
    reader.setActive(true);
    await _settle(tester);
    expect(wire.reads, hasLength(2));
  });

  testWidgets('returning before the deadline waits for the remaining budget', (
    tester,
  ) async {
    final wire = ActivityWire()
      ..readError = 'activities.readBudgetExceeded'
      ..retryAfterSeconds = 4;
    final reader = _reader(tester, wire);
    await _settle(tester);
    reader.setActive(false);
    await tester.pump(const Duration(seconds: 2));
    reader.setActive(true);
    await _settle(tester);
    expect(reader.retryAfterSeconds, 2);
    expect(wire.reads, hasLength(1));
    wire.readError = null;
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(wire.reads, hasLength(2));
  });

  testWidgets('a hidden limited history retries its cursor once on return', (
    tester,
  ) async {
    final wire = ActivityWire();
    final reader = _reader(tester, wire);
    await _settle(tester);
    const cursor = {'pollId': pollId};
    final opened = reader.stamp;
    wire
      ..readError = 'activities.readBudgetExceeded'
      ..retryAfterSeconds = 2;
    final limited = expectLater(
      reader.history(cursor),
      throwsA(isA<Exception>()),
    );
    await _settle(tester);
    await limited;
    var retries = 0;
    reader.retryPageAfterBudget(opened, () {
      retries++;
      reader.history(cursor);
    });
    reader.setActive(false);
    wire.readError = null;
    await tester.pump(const Duration(seconds: 2));
    await _settle(tester);
    expect(retries, 0);
    expect(wire.reads, hasLength(2));
    reader.setActive(true);
    await _settle(tester);
    expect(retries, 1);
    expect(wire.reads, hasLength(3));
    expect(wire.reads.last.payload['pollHistory'], cursor);
    reader.setActive(false);
    reader.setActive(true);
    await _settle(tester);
    expect(retries, 1);
  });

  for (final afterChange in [false, true]) {
    testWidgets('hidden refresh respects afterChange=$afterChange', (
      tester,
    ) async {
      final wire = ActivityWire()..hold = true;
      final reader = _reader(tester, wire);
      await _settle(tester);
      reader.setActive(false);
      wire.finish(wire.reads.single);
      await _settle(tester);
      expect(
        reader.complete,
        isTrue,
        reason: 'issued reads may complete hidden',
      );
      wire.hold = false;
      final read = reader.refresh(afterChange: afterChange);
      await _settle(tester);
      await read;
      expect(wire.reads, hasLength(afterChange ? 2 : 1));
      reader.setActive(true);
      await _settle(tester);
      expect(wire.reads, hasLength(2));
    });
  }

  for (final fail in [false, true]) {
    testWidgets(
      'vote backoff keeps stale feedback until reply: failure=$fail',
      (tester) async {
        final wire = ActivityWire()
          ..organizations = [
            pollOrganization(_target.type, _target.id, [pollFixture()]),
          ];
        final reader = _reader(tester, wire);
        final actions = PollActions(reader);
        addTearDown(actions.dispose);
        await _settle(tester);
        await tester.pumpWidget(
          scopedApp(
            AnimatedBuilder(
              animation: reader,
              builder: (context, _) => activityWithReadFeedback(
                context,
                reader,
                const Text('Poll body'),
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        wire.other = (request) => wire.reply(request, {
          'refreshError': 'activities.readBudgetExceeded',
          'retryAfterSeconds': 2,
        });
        final vote = actions.submit(activityPollBallot, {
          'pollId': pollId,
          'optionIds': ['option-1'],
        });
        await _settle(tester);
        expect(await vote, isTrue);
        expect(find.text('刚刚读过，2 秒后自动刷新'), findsOneWidget);
        wire.hold = true;
        await tester.pump(const Duration(seconds: 2));
        await _settle(tester);
        expect(reader.retryAfterSeconds, isNull);
        expect(reader.readError, 'activities.readBudgetExceeded');
        expect(reader.polls.polls.single.hasVoted, isFalse);
        expect(find.text('正在刷新，当前显示上次读取的数据'), findsOneWidget);
        wire.organizations = [
          pollOrganization(_target.type, _target.id, [
            pollFixture(voted: true),
          ]),
        ];
        wire.finish(
          wire.reads.last,
          error: fail ? 'activities.unavailable' : null,
        );
        await _settle(tester);
        expect(find.text('正在刷新，当前显示上次读取的数据'), findsNothing);
        if (fail) {
          expect(reader.status, OrganizationActivityStatus.unavailable);
          expect(reader.readError, 'activities.unavailable');
        } else {
          expect(reader.polls.polls.single.hasVoted, isTrue);
          expect(reader.readError, isNull);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  for (final writeVerification in [false, true]) {
    testWidgets(
      'queued refresh hidden behind a read: write=$writeVerification',
      (tester) async {
        final wire = ActivityWire()
          ..organizations = [
            {'scopeType': _target.type, 'scopeId': _target.id},
          ];
        final reader = _reader(tester, wire);
        await _settle(tester);
        wire.hold = true;
        final inFlight = reader.refresh();
        await _settle(tester);
        Future<ActivityReadStamp?>? verification;
        if (writeVerification) {
          verification = reader.refresh(afterChange: true);
        } else {
          wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
          await _settle(tester);
        }
        reader.setActive(false);
        wire.finish(wire.reads.last);
        await _settle(tester);
        await inFlight;
        expect(wire.reads, hasLength(writeVerification ? 3 : 2));
        if (writeVerification) {
          wire.finish(wire.reads.last);
          await _settle(tester);
          expect(await verification, isNotNull);
        }
        wire.hold = false;
        reader.setActive(true);
        await _settle(tester);
        expect(wire.reads, hasLength(3));
      },
    );
  }

  testWidgets(
    'an expired cached projection is marked refreshing until applied',
    (tester) async {
      var now = DateTime.utc(2030);
      final wire = ActivityWire();
      final reader = _reader(tester, wire, now: () => now);
      await _settle(tester);
      await tester.pumpWidget(
        scopedApp(
          AnimatedBuilder(
            animation: reader,
            builder: (context, _) => activityWithReadFeedback(
              context,
              reader,
              const Text('Cached activities'),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      reader.setActive(false);
      now = now.add(OrganizationActivityReader.cacheLifetime);
      wire.hold = true;
      reader.setActive(true);
      await _settle(tester);
      expect(find.text('正在刷新，当前显示上次读取的数据'), findsOneWidget);
      expect(reader.status, OrganizationActivityStatus.ready);
      wire.finish(wire.reads.last);
      await _settle(tester);
      expect(find.text('正在刷新，当前显示上次读取的数据'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final (complete, hasTarget) in [
    (false, false),
    (false, true),
    (true, false),
  ]) {
    testWidgets(
      'cache requires target or complete: full=$complete row=$hasTarget',
      (tester) async {
        final wire = ActivityWire()
          ..complete = complete
          ..organizations = [
            if (hasTarget) {'scopeType': _target.type, 'scopeId': _target.id},
          ];
        final reader = _reader(tester, wire);
        await _settle(tester);
        reader.setActive(false);
        reader.setActive(true);
        await _settle(tester);
        expect(wire.reads, hasLength(complete || hasTarget ? 1 : 2));
      },
    );
  }

  testWidgets(
    'a partial missing row also invalidates an older successful cache',
    (tester) async {
      final wire = ActivityWire();
      final reader = _reader(tester, wire);
      await _settle(tester);
      wire.complete = false;
      final refreshed = reader.refresh();
      await _settle(tester);
      await refreshed;
      reader.setActive(false);
      reader.setActive(true);
      await _settle(tester);
      expect(wire.reads, hasLength(3));
    },
  );
}
