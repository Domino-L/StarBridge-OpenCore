import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_motion.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_strip.dart';

import 'daily_sign_fakes.dart';
import 'daily_sign_motion_wordbook_test.dart' show signFrom;
import 'daily_sign_widget_test.dart' show signFixture;

double? stripPosition(WidgetTester tester) => tester
    .widget<DailySignStrip>(find.byType(DailySignStrip).first)
    .frame
    ?.position;

Iterable<Object?> draws(DailySignTestHost host) =>
    host.seen.where((frame) => frame.name == 'dailySign.draw');

void main() {
  group('spin', () {
    test('wraps without changing the card under the marker', () {
      final spin = DailySignSpin(start: 2.2);
      double? last;
      for (var ms = 0; ms < 6000; ms += 16) {
        final position = spin.positionAt(ms);
        expect(position, lessThan(2.0 * DailySignSpin.period));
        if (last != null && position < last) {
          // A wrap: the same card stays centred.
          expect(
            spin.cards[position.round()],
            spin.cards[(position + DailySignSpin.period).round()],
          );
        }
        last = position;
      }
      expect(spin.velocityAt(0), 0);
      expect(spin.velocityAt(DailySignSpin.spinUp), DailySignSpin.velocity);
    });

    test('a failed draw slows down to rest on a card', () {
      final spin = DailySignSpin(start: 2.2);
      for (final ms in [40, 200, 900, 5000]) {
        final settle = spin.settle(ms);
        expect(settle.at(0), closeTo(spin.positionAt(ms), 1e-9));
        expect(settle.to, settle.to.roundToDouble());
        expect(settle.at(settle.duration), settle.to);
        expect(settle.duration, lessThan(900));
      }
    });
  });

  group('hand-off', () {
    for (final performance in [
      null,
      'disconnect-30000',
      'extra-step',
      'overshoot',
      'half-reveal',
    ]) {
      test(
        '${performance ?? 'normal'} continues in place and keeps the result',
        () {
          final base = DailySignMotion(signFrom(performance: performance), .5);
          final spin = DailySignSpin(start: 2.2);
          for (var ms = 1200; ms < 4000; ms += 137) {
            final position = spin.positionAt(ms);
            final run = base.continueFrom(spin, position, spin.velocityAt(ms));
            final start = run.at(0).position;
            // Same card under the marker (positions repeat every period).
            expect(run.cards[start.round()], spin.cards[position.round()]);
            expect(run.cards[DailySignMotion.target], base.cards[49]);
            expect(run.at(1).position, 49);
            expect(run.at(1).engraving, 1);
            // Leaves at the roll's speed (within the leg's limit), never backwards.
            final step = run.endAt / 4000;
            final first = (run.at(step).position - start) / (step * run.endAt);
            expect(first, greaterThan(0));
            expect(
              first / run.speed,
              lessThanOrEqualTo(DailySignSpin.velocity * 1.05),
            );
            var previous = start;
            for (var i = 1; i <= 100; i++) {
              final t = run.stopAt * i / 100 / run.endAt;
              final now = run.at(t).position;
              if (performance == null) {
                expect(now, greaterThanOrEqualTo(previous - 1e-9));
              }
              previous = now;
            }
            expect(run.duration, lessThanOrEqualTo(base.duration));
          }
        },
      );
    }
  });

  testWithSignWords('the strip rolls at once and reveals only after the minimum', (
    tester,
  ) async {
    final reply = Completer<Map<String, Object?>>();
    final harness = DailySignHarness(
      (request) =>
          request.name == 'dailySign.draw' ? reply.future : fakeReply(),
    );
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 300)));
      await tester.pumpAndSettle();
      expect(stripPosition(tester), isNull);
      await tester.tap(find.text('Draw a sign'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final early = stripPosition(tester)!;
      await tester.pump(const Duration(milliseconds: 100));
      expect(stripPosition(tester), greaterThan(early));
      expect(draws(harness), hasLength(1));
      expect(find.text('Drawing…'), findsOneWidget);
      // A second tap and a flick while rolling start nothing.
      await tester.tap(find.text('Draw a sign'), warnIfMissed: false);
      await tester.fling(
        find.byType(DailySignStrip),
        const Offset(-300, 0),
        900,
      );
      await tester.pump();
      expect(draws(harness), hasLength(1));
      // The host answers quickly: the roll still runs its minimum first.
      reply.complete(fakeReply(sign: fakeSign()));
      await tester.pump();
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.revealing);
      final atReply = stripPosition(tester)!;
      await tester.pump(const Duration(milliseconds: 300));
      expect(harness.controller.motion, isNotNull);
      expect(stripPosition(tester), isNot(atReply));
      await tester.pumpAndSettle();
      expect(harness.controller.phase, DailySignPhase.shown);
      expect(harness.home.value?.drawn, isTrue);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });

  testWithSignWords('a slow host keeps the roll going and says so', (tester) async {
    final reply = Completer<Map<String, Object?>>();
    final harness = DailySignHarness(
      (request) =>
          request.name == 'dailySign.draw' ? reply.future : fakeReply(),
    );
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 300)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw a sign'));
      for (var i = 0; i < 90; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('The network is slow. Still waiting…'), findsOneWidget);
      expect(harness.controller.phase, DailySignPhase.drawing);
      reply.complete(fakeReply(sign: fakeSign()));
      await tester.pumpAndSettle();
      expect(harness.controller.phase, DailySignPhase.shown);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });

  for (final status in ['unavailable', 'failed']) {
    testWithSignWords('a $status draw stops calmly, uses nothing and can retry', (
      tester,
    ) async {
      var attempts = 0;
      final harness = DailySignHarness((request) {
        if (request.name != 'dailySign.draw') return fakeReply();
        return attempts++ == 0
            ? fakeReply(status: status)
            : fakeReply(sign: fakeSign());
      });
      try {
        await tester.pumpWidget(
          signFixture(harness.home, const Size(420, 300)),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Draw a sign'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(harness.controller.phase, DailySignPhase.ready);
        expect(harness.controller.sign, isNull);
        expect(harness.controller.motion, isNull);
        // Still slowing down: no retry yet, no result shown.
        expect(
          tester.widget<TextButton>(find.byType(TextButton).first).onPressed,
          isNull,
        );
        await tester.pumpAndSettle();
        final rest = stripPosition(tester)!;
        expect(rest, rest.roundToDouble());
        expect(
          find.textContaining('It doesn’t count, so try again.'),
          findsOneWidget,
        );
        expect(find.text('Could not read today’s sign'), findsNothing);
        await tester.tap(find.text('Try again'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(stripPosition(tester), isNot(rest));
        await tester.pumpAndSettle();
        expect(harness.controller.phase, DailySignPhase.shown);
        expect(draws(harness), hasLength(2));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
      }
    });
  }

  for (final still in [false, true]) {
    testWithSignWords('a second tap right after an instant failure is refused '
        '(still: $still)', (tester) async {
      final harness = DailySignHarness(
        (request) => request.name == 'dailySign.draw'
            ? fakeReply(status: 'unavailable')
            : fakeReply(),
      );
      try {
        await tester.pumpWidget(
          signFixture(harness.home, const Size(420, 300), still: still),
        );
        await tester.pumpAndSettle();
        final button = find.text('Draw a sign');
        await tester.tap(button);
        // Let the failure come back without drawing a frame, so the old
        // button callback is still live when the second tap lands.
        await tester.idle();
        expect(harness.controller.phase, DailySignPhase.ready);
        expect(harness.controller.drawError, isNotNull);
        await tester.tap(button, warnIfMissed: false);
        await tester.pump();
        expect(draws(harness), hasLength(1));
        await tester.pumpAndSettle();
        expect(find.text('Try again'), findsOneWidget);
        await tester.tap(find.text('Try again'));
        await tester.pump();
        expect(draws(harness), hasLength(2));
        await tester.pumpAndSettle();
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
      }
    });
  }

  testWithSignWords('a lost reply read back as "no sign today" says it did not '
      'count', (tester) async {
    final harness = DailySignHarness(
      (request) => request.name == 'dailySign.draw'
          ? fakeReply(
              status: 'unavailable',
              code: 'ACTIVITY_WRITE_RESULT_UNKNOWN',
            )
          : fakeReply(),
    );
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 300)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw a sign'));
      await tester.pumpAndSettle();
      expect(
        harness.seen.where((frame) => frame.name == 'dailySign.read'),
        hasLength(2),
      );
      expect(harness.controller.phase, DailySignPhase.ready);
      expect(harness.controller.drawError, DailySignDrawError.network);
      expect(find.text('Try again'), findsOneWidget);
      expect(
        find.textContaining('It doesn’t count, so try again.'),
        findsOneWidget,
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });

  testWithSignWords('reduced motion waits without moving and shows the result', (
    tester,
  ) async {
    final reply = Completer<Map<String, Object?>>();
    final harness = DailySignHarness(
      (request) =>
          request.name == 'dailySign.draw' ? reply.future : fakeReply(),
    );
    try {
      await tester.pumpWidget(
        signFixture(harness.home, const Size(420, 300), still: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw a sign'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Drawing…'), findsOneWidget);
      expect(stripPosition(tester), isNull);
      reply.complete(fakeReply(sign: fakeSign()));
      await tester.pump();
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.shown);
      expect(harness.controller.motion, isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });
}
