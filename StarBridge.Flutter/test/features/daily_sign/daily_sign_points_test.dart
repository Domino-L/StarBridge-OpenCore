import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_points_copy.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import 'daily_sign_fakes.dart';
import 'daily_sign_widget_test.dart' show signFixture;

DailySignPoints? _decode(Object? points) {
  final sign = fakeSign();
  if (points != null) sign['points'] = points;
  return DailySign.decode(sign)!.points;
}

String Function(String, String, String) _language(int index) =>
    (cn, tw, en) => [cn, tw, en][index];

void main() {
  test('points decode only for a positive base and a known status', () {
    expect(_decode({'base': 32, 'bonus': 150, 'status': 'credited'}), (
      base: 32,
      bonus: 150,
      pending: false,
      highlight: false,
    ));
    expect(_decode({'base': 300, 'status': 'pending', 'highlight': true}), (
      base: 300,
      bonus: 0,
      pending: true,
      highlight: true,
    ));
    // Only the server marks highlights; a large base alone does not.
    expect(_decode({'base': 900, 'status': 'credited'})!.highlight, isFalse);
    expect(
      _decode({'base': 20, 'status': 'credited', 'highlight': 'yes'})!
          .highlight,
      isFalse,
    );
    for (final invalid in <Object?>[
      null,
      'points',
      {'base': 0, 'status': 'credited'},
      {'base': 32, 'bonus': -1, 'status': 'credited'},
      {'base': 32, 'status': 'unknown'},
      {'base': '32', 'status': 'credited'},
    ]) {
      expect(_decode(invalid), isNull, reason: '$invalid');
    }
  });

  test('wording shows the server bonus, never a fixed amount', () {
    const points = (base: 32, bonus: 150, pending: true, highlight: false);
    expect(
      dailySignPointsBadge(points, _language(0)),
      '+32 · 满 7 次 +150 公民点数 · 稍后到账',
    );
    expect(
      dailySignPointsBadge(points, _language(1)),
      '+32 · 滿 7 次 +150 公民點數 · 稍後到帳',
    );
    expect(
      dailySignPointsBadge(points, _language(2)),
      '+32 · 7 draws +150 Citizen points · arriving soon',
    );
    expect(
      dailySignPointsNote(points, _language(0)),
      '本签 +32 · 累计满 7 次奖励 +150 · 稍后到账',
    );
    const plain = (base: 41, bonus: 0, pending: false, highlight: false);
    expect(dailySignPointsBadge(plain, _language(0)), '+41 公民点数');
    expect(dailySignPointsNote(plain, _language(0)), isNull);
    for (final language in [0, 1, 2]) {
      expect(
        dailySignPointsBadge(points, _language(language)),
        isNot(contains('连')),
      );
      expect(
        dailySignPointsNote(points, _language(language)),
        isNot(contains('连')),
      );
    }
  });

  testWithSignWords('card and full sign show points only when the reply has them', (
    tester,
  ) async {
    for (final points in [
      {'base': 32, 'bonus': 150, 'status': 'credited'},
      null,
    ]) {
      final sign = fakeSign();
      if (points != null) sign['points'] = points;
      final harness = DailySignHarness((_) => fakeReply(sign: sign));
      try {
        await tester.pumpWidget(
          signFixture(harness.home, const Size(420, 252), still: true),
        );
        await tester.pumpAndSettle();
        final badge = find.textContaining('Citizen points', findRichText: true);
        expect(badge, points == null ? findsNothing : findsOneWidget);
        await tester.tap(find.text('View full sign ›'));
        await tester.pumpAndSettle();
        expect(
          find.text('+182'),
          points == null ? findsNothing : findsOneWidget,
        );
        expect(
          find.text('This sign +32 · Every 7 draws +150'),
          points == null ? findsNothing : findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
      }
    }
  });
}
