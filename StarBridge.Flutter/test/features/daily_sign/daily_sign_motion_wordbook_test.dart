import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_motion.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_wordbook.dart';
import 'package:starbridge_flutter/platform/bridge/daily_sign_bridge_models.dart';

import 'daily_sign_fakes.dart';

DailySign signFrom({
  String rarity = 'gold',
  String? performance,
  String fortune = 'blessing',
  String seed = '0123456789abcdef',
  bool hour = true,
}) => DailySign.decode(
  fakeSign(
    rarity: rarity,
    performance: performance,
    fortune: fortune,
    seed: seed,
    withHour: hour,
  ),
)!;

const testWords = DailySignWordbook(
  {
    'gold': ['金签', '金籤', 'Gold Slip'],
    'blessing': ['中吉', '中吉', 'Blessing'],
    'blank': ['空白签', '空白籤', 'Blank Slip'],
    'desc.gold.good.001': [
      '{准点} · {座驾} · {天数} · {玩法}',
      '{准点} · {座驾} · {天数} · {玩法}',
      '{准点} · {座驾} · {天数} · {玩法}',
    ],
    'action.001': ['打赏金', '打賞金', 'Hunt ship bounties'],
    'vehicle.firstGameplay': ['正好去{玩法}', '正好去{玩法}', 'Good day to {玩法}'],
    'vehicle.pool': ['换艘船', '換艘船', 'Try another ship'],
    'vehicle.generic': ['今日座驾', '今日座駕', 'Today’s ride'],
  },
  vehicleLines: [
    (key: 'vehicle.firstGameplay', rule: 'firstGameplay'),
    (key: 'vehicle.pool', rule: 'allShipsPool'),
    (key: 'vehicle.generic', rule: 'fallback'),
  ],
  actionRoles: {'action.001': 'combat'},
);

const testShips = DailySignShips(
  {
    'catalog-100i': ['100i', '100i', '100i'],
  },
  {'catalog-100i': 'combat'},
);

void main() {
  test('a ship no longer owned uses the generic vehicle line', () {
    final sign = DailySign.decode(fakeSign(owned: false))!;
    final view = DailySignPresentation(
      sign,
      testWords,
      testWords,
      2,
      ships: testShips,
    );
    expect(view.vehicleLine, 'Today’s ride');
  });
  test('strength changes timing and leaves the result at card 50', () {
    final sign = signFrom();
    final loose = DailySignMotion(sign, 0), hard = DailySignMotion(sign, 1);
    expect(DailySignMotion.target, 49);
    expect(loose.cards[49], 'gold');
    expect(loose.cards, hard.cards);
    expect(loose.duration, greaterThan(hard.duration));
    expect(loose.at(1).position, 49);
    expect(hard.at(1).engraving, 1);
  });

  test(
    'seeded hints replace one neighbour only when the hint outranks the result',
    () {
      var quantum = 0, gold = 0;
      for (var n = 0; n < 1000; n++) {
        final seed = n.toRadixString(16).padLeft(16, '0');
        final low = DailySignMotion(signFrom(rarity: 'iron', seed: seed), .5);
        final middle = DailySignMotion(
          signFrom(rarity: 'platinum', seed: seed),
          .5,
        );
        final high = DailySignMotion(signFrom(rarity: 'gold', seed: seed), .5);
        final top = DailySignMotion(
          signFrom(rarity: 'quantum', seed: seed),
          .5,
        );
        expect(middle.cards.take(48), low.cards.take(48));
        expect(middle.cards.skip(51), low.cards.skip(51));
        for (final i in [48, 50]) {
          expect(middle.cards[i], low.cards[i]);
          if (low.cards[i] != top.cards[i]) {
            if (low.cards[i] == 'quantum') {
              quantum++;
              expect(high.cards[i], 'quantum');
            } else {
              gold++;
              expect(low.cards[i], 'gold');
              expect(high.cards[i], top.cards[i]);
            }
          }
        }
      }
      expect(quantum, inInclusiveRange(65, 130));
      expect(gold, inInclusiveRange(65, 130));
    },
  );

  for (final mode in [
    'disconnect-30000',
    'extra-step',
    'overshoot',
    'half-reveal',
  ]) {
    test('$mode returns to the same committed card', () {
      final motion = DailySignMotion(signFrom(performance: mode), .5);
      DailySignFrame at(int ms) => motion.at(ms / motion.endAt);
      expect(motion.cards[49], 'gold');
      expect(at(motion.stopAt - 1).stopped, isFalse);
      expect(at(motion.revealAt - 1).edge, 0);
      switch (mode) {
        case 'disconnect-30000':
          expect(at(2000).disconnected, isTrue);
          expect(at(4500).reconnecting, isTrue);
        case 'extra-step':
          expect(at(3500).position, lessThan(49));
        case 'overshoot':
          expect(at(3600).position, greaterThan(49));
        case 'half-reveal':
          expect(at(motion.revealAt + 1000).engraving, .5);
      }
      expect(motion.at(1).position, 49);
      expect(motion.at(1).disconnected, isFalse);
      expect(motion.at(1).engraving, 1);
    });
  }

  test('daily-sign source stays silent', () {
    final files = Directory('lib/features/daily_sign')
        .listSync()
        .whereType<File>();
    expect(files, isNotEmpty);
    for (final file in files) {
      expect(
        file.readAsStringSync(),
        isNot(
          matches(
            RegExp(
              r'SystemSound|HapticFeedback|AudioPlayer|audioplayers|just_audio|playSound',
            ),
          ),
        ),
        reason: file.path,
      );
    }
  });

  test(
    'fills the four placeholders and lowercases embedded English gameplay',
    () {
      final view = DailySignPresentation(
        signFrom(),
        testWords,
        testWords,
        2,
        ships: testShips,
      );
      expect(view.description, '09:00 · 100i · 192 · hunt ship bounties');
      expect(view.vehicleLine, 'Good day to hunt ship bounties');
      expect(view.hour, '09:00 – 10:00');
      final withoutHour = DailySignPresentation(
        signFrom(hour: false),
        testWords,
        testWords,
        2,
        ships: testShips,
      );
      expect(withoutHour.hour, isNull);
      expect(withoutHour.description, withoutHour.neutral);
    },
  );

  test(
    'unknown keys keep known fields and blank has no engraving or performance',
    () {
      final view = DailySignPresentation(
        signFrom(),
        DailySignWordbook.empty,
        testWords,
        0,
      );
      expect(view.rarity, '金签');
      expect(view.description, view.neutral);
      expect(view.nickname, isNull);
      expect(view.sign.number, '42');
      final blank = signFrom(fortune: 'blank', performance: 'extra-step');
      final blankView = DailySignPresentation(blank, testWords, testWords, 0);
      expect(blank.performance, isNull);
      expect(blankView.description, isNull);
      expect(blankView.hour, isNull);
      expect(blankView.vehicleName, '随便');
    },
  );
}
