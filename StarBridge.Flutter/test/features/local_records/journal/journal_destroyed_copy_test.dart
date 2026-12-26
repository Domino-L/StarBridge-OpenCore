import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';

void main() {
  // D1427: the journal says 炸船 for a ship the player's own account lost.
  test('ship-loss labels use the chosen wording in every language', () {
    final expected = {
      Locale('zh', 'CN'): ['炸船', '炸船 {count} 次', '炸船 {count}'],
      Locale('zh', 'TW'): ['炸船', '炸船 {count} 次', '炸船 {count}'],
      Locale('en', 'US'): [
        'Ships blown up',
        'Blown up ×{count}',
        'Ships blown up: {count}',
      ],
    };
    for (final entry in expected.entries) {
      final strings = AppStrings.resolve(entry.key);
      expect([
        strings.text('journal.stat.shipsDestroyed'),
        strings.text('journal.destroyed'),
        strings.text('journal.day.destroyed'),
      ], entry.value, reason: '${entry.key}');
      for (final key in ['journal.stat.shipsDestroyed', 'journal.destroyed', 'journal.day.destroyed']) {
        final text = strings.text(key);
        expect(text.contains('被毁') || text.contains('遭摧毀') || text.contains('lost'), isFalse, reason: '$key $text');
      }
    }
  });
}
