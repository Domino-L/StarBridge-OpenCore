import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import 'daily_sign_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final status in DailySignStatus.values) {
    test('decodes bridge status ${status.name}', () {
      final reply = DailySignReply.decode(fakeReply(status: status.name));
      expect(reply.status, status);
      expect(reply.sign, isNull);
      expect(reply.time?.day, status == DailySignStatus.ok ? day : null);
    });
  }

  test('decodes point balances from the draw reply and the sign', () {
    final nested = {
      ...fakeSign(),
      'points': {'balanceAfter': 123},
    };
    expect(
      DailySignReply.decode({...fakeReply(sign: nested), 'balance': 456})
          .pointsBalance,
      456,
    );
    expect(DailySignReply.decode(fakeReply(sign: nested)).pointsBalance, 123);
    expect(
      DailySignReply.decode({...fakeReply(sign: nested), 'balance': 0})
          .pointsBalance,
      0,
    );
    expect(
      DailySignReply.decode(fakeReply(sign: fakeSign())).pointsBalance,
      isNull,
    );
  });

  for (final reconciled in [false, true]) {
    testWithSignWords(
      reconciled
          ? 'a same-day sign read after an unknown write does not notify'
          : 'a confirmed draw notifies exactly once',
      (tester) async {
        var reads = 0;
        final commits = <DailySignReply>[];
        final harness = DailySignHarness((request) {
          if (request.name == 'dailySign.read') {
            return fakeReply(
              sign: reads++ == 0
                  ? null
                  : fakeSign(createdAt: '${day}T00:00:00Z'),
            );
          }
          return reconciled
              ? fakeReply(
                  status: 'unavailable',
                  code: 'ACTIVITY_WRITE_RESULT_UNKNOWN',
                )
              : fakeReply(sign: fakeSign());
        }, onDrawCommitted: commits.add);
        await tester.pump();
        unawaited(harness.controller.draw(.7, still: true));
        await tester.pump();
        expect(harness.controller.sign?.day, day);
        expect(reads, reconciled ? 2 : 1);
        expect(commits, hasLength(reconciled ? 0 : 1));
        await tester.runAsync(harness.close);
      },
    );
  }

  test('preserves the committed sign and cross-day reconciliation marker', () {
    final reply = DailySignReply.decode(
      fakeReply(
        sign: fakeSign(signDay: nextDay),
        timeDay: nextDay,
        code: 'DAILY_SIGN_DAY_MISMATCH',
      ),
    );
    expect(reply.dayMismatch, isTrue);
    expect(reply.sign?.day, nextDay);
    expect(reply.sign?.good.single.roomTag, 'pve_bounty');
    expect(reply.sign?.daysOwned, 192);
    expect(
      DailySignReply.decode({...fakeReply(), 'sign': 'bad'}).status,
      DailySignStatus.failed,
    );
  });

  testWidgets('missing capability, local, legacy and signed out stay hidden', (
    tester,
  ) async {
    for (final (kind, supported) in [
      ('scm', false),
      ('local', true),
      ('legacy', true),
      (null, true),
    ]) {
      final harness = DailySignHarness(
        (_) => fakeReply(),
        kind: kind,
        supported: supported,
      );
      expect(harness.home.value, isNull);
      await tester.pump();
      expect(harness.seen, isEmpty);
      await tester.runAsync(harness.close);
    }
  });

  for (final status in ['unsupported', 'signedOut', 'failed', 'unavailable']) {
    testWithSignWords('loading occupies a full card before $status', (tester) async {
      final pending = Completer<Map<String, Object?>>();
      final harness = DailySignHarness((_) => pending.future);
      expect(harness.home.value?.card.id, 'daily-sign');
      expect(harness.home.value?.drawn, isFalse);
      await tester.pump();
      pending.complete(fakeReply(status: status));
      await tester.pump();
      if (status == 'unsupported' || status == 'signedOut') {
        expect(harness.home.value, isNull);
      } else {
        final entry = harness.home.value!;
        expect(entry.drawn, isTrue);
        expect(
          HomeShelfData.today(
            dailySign: entry.card,
            dailySignDrawn: entry.drawn,
          ).cardHeight,
          252,
        );
      }
      await tester.runAsync(harness.close);
    });
  }

  for (final (label, still, code) in [
    ('normal', false, null),
    ('reduced motion', true, null),
    ('day mismatch', false, 'DAILY_SIGN_DAY_MISMATCH'),
    ('lost response', false, 'ACTIVITY_WRITE_RESULT_UNKNOWN'),
  ]) {
    testWithSignWords('$label commits only the authoritative sign', (tester) async {
      var reads = 0;
      final harness = DailySignHarness((request) {
        if (request.name == 'dailySign.read') {
          return fakeReply(sign: reads++ == 0 ? null : fakeSign());
        }
        if (label == 'lost response') {
          return fakeReply(status: 'unavailable', code: code);
        }
        if (label == 'day mismatch') {
          return fakeReply(
            sign: fakeSign(signDay: nextDay),
            timeDay: nextDay,
            code: code,
          );
        }
        return fakeReply(sign: fakeSign(performance: 'disconnect-30000'));
      });
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.ready);
      unawaited(harness.controller.draw(.7, still: still));
      unawaited(harness.controller.draw(.2, still: false));
      await tester.pump();
      final draws = harness.seen.where((e) => e.name == 'dailySign.draw');
      expect(draws, hasLength(1));
      expect(draws.single.payload, {'schemaVersion': 1, 'expectedDay': day});
      // A lost reply read back with this tap's creation time still reveals:
      // the strip has been rolling for it since the tap.
      if (label == 'normal' || label == 'lost response') {
        expect(harness.home.value?.drawn, isFalse);
        expect(harness.controller.nickname.value, isNull);
        final motion = harness.controller.motion!;
        expect(motion.at(.65).stopped, isFalse);
        harness.controller.finishReveal(motion);
      }
      expect(harness.home.value?.drawn, isTrue);
      expect(harness.controller.motion, isNull);
      expect(
        harness.controller.sign?.day,
        label == 'day mismatch' ? nextDay : day,
      );
      expect(reads, label == 'lost response' ? 2 : 1);
      await tester.runAsync(harness.close);
    });
  }

  testWithSignWords('changes of generation retire a pending old-account response', (
    tester,
  ) async {
    final old = Completer<Map<String, Object?>>();
    var reads = 0;
    final harness = DailySignHarness(
      (_) => reads++ == 0 ? old.future : fakeReply(),
    );
    await tester.pump();
    harness.session.advanceGeneration(2);
    await tester.pump();
    old.complete(fakeReply(sign: fakeSign()));
    await tester.pump();
    expect(harness.controller.phase, DailySignPhase.ready);
    expect(harness.controller.sign, isNull);
    await tester.runAsync(harness.close);
  });

  testWithSignWords('a stored sign and the Beijing reset never play performances', (
    tester,
  ) async {
    var reads = 0;
    final harness = DailySignHarness((request) {
      if (reads++ > 0) return fakeReply(timeDay: nextDay);
      return {
        ...fakeReply(sign: fakeSign(performance: 'half-reveal')),
        'time': {
          'serverTime': '2030-01-01T15:59:59Z',
          'beijingDate': day,
          'nextResetAt': '2030-01-01T16:00:00Z',
        },
      };
    });
    await tester.pump();
    expect(harness.controller.phase, DailySignPhase.shown);
    expect(harness.controller.motion, isNull);
    expect(harness.controller.nickname.value, isNotNull);
    await tester.pump(const Duration(seconds: 1));
    expect(harness.controller.phase, DailySignPhase.ready);
    expect(harness.controller.sign, isNull);
    expect(harness.controller.nickname.value, isNull);
    expect(reads, 2);
    expect(
      harness.seen
          .map((request) => request.name)
          .where((name) => name != 'account.getCurrent'),
      ['dailySign.read', 'dailySign.read'],
    );
    await tester.runAsync(harness.close);
  });

  testWithSignWords('same-day host readback never starts a new reveal', (
    tester,
  ) async {
    final harness = DailySignHarness((request) {
      return fakeReply(
        serverClock: '12:00:00',
        sign: request.name == 'dailySign.draw'
            ? fakeSign(
                performance: 'disconnect-30000',
                createdAt: '${day}T11:59:45Z',
              )
            : null,
      );
    });
    try {
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.ready);
      unawaited(harness.controller.draw(.7, still: false));
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.shown);
      expect(harness.controller.sign?.id, 'synthetic-sign');
      expect(harness.controller.motion, isNull);
      expect(harness.home.value?.drawn, isTrue);
      expect(
        harness.seen.where((e) => e.name == 'dailySign.read'),
        hasLength(1),
      );
    } finally {
      await tester.runAsync(harness.close);
    }
  });

  for (final transport in ['cancelled', 'error']) {
    for (final eventFirst in [false, true]) {
      testWithSignWords('$transport with account event first=$eventFirst', (
        tester,
      ) async {
        final pending = Completer<Map<String, Object?>>();
        final harness = DailySignHarness(
          (request) =>
              request.name == 'dailySign.draw' ? pending.future : fakeReply(),
          drawTransportStatus: transport,
        );
        final phases = <DailySignPhase>[];
        harness.controller.addListener(
          () => phases.add(harness.controller.phase),
        );
        try {
          await tester.pump();
          expect(harness.controller.phase, DailySignPhase.ready);
          unawaited(harness.controller.draw(.7, still: false));
          await tester.pump();
          expect(harness.controller.phase, DailySignPhase.drawing);
          expect(
            harness.seen.where((e) => e.name == 'dailySign.draw'),
            hasLength(1),
          );
          if (eventFirst) {
            unawaited(harness.accountChanged(2));
            await tester.pump();
            expect(harness.session.activeGeneration, 2);
          }
          pending.complete(const {});
          await tester.pump();
          expect(harness.controller.phase, DailySignPhase.ready);
          if (!eventFirst) {
            expect(harness.session.activeGeneration, 1);
            unawaited(harness.accountChanged(2));
            await tester.pump();
          }
          expect(harness.session.activeGeneration, 2);
          expect(harness.controller.phase, DailySignPhase.ready);
          expect(harness.controller.sign, isNull);
          expect(phases, isNot(contains(DailySignPhase.failed)));
          expect(
            harness.seen.where((e) => e.name == 'dailySign.read'),
            hasLength(2),
          );
        } finally {
          await tester.runAsync(harness.close);
        }
      });
    }
  }

  testWithSignWords('failed draw still refreshes at Beijing midnight', (
    tester,
  ) async {
    var reads = 0;
    final harness = DailySignHarness((request) {
      if (request.name == 'dailySign.draw') return fakeReply(status: 'failed');
      return reads++ == 0
          ? fakeReply(serverClock: '15:59:59')
          : fakeReply(timeDay: nextDay);
    });
    try {
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.ready);
      unawaited(harness.controller.draw(.7, still: false));
      await tester.pump();
      // A draw without a sign stays drawable and says why.
      expect(harness.controller.phase, DailySignPhase.ready);
      expect(harness.controller.drawError, DailySignDrawError.failed);
      await tester.pump(const Duration(milliseconds: 999));
      expect(reads, 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(reads, 2);
      expect(harness.controller.phase, DailySignPhase.ready);
      expect(harness.controller.sign, isNull);
      expect(harness.controller.drawError, isNull);
    } finally {
      await tester.runAsync(harness.close);
    }
  });
}
