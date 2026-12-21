import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/app/localization/startup_strings.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy.dart';

void main() {
  // Usage modes were retired (sign-in decides what works); no user copy may
  // describe one, in any of the three languages.
  final forbidden = RegExp(
    r'使用模式|本地模式|本机模式|本機模式|在线模式|線上模式|local mode|^Mode$',
    caseSensitive: false,
  );

  test('onboarding and startup translations do not describe usage modes', () {
    // Discover every copy-table key, including the private main table, so this
    // regression also runs against the previous implementation without a new API.
    final keys = <String>{};
    final entry = RegExp(r"^\s*'([^']+)':", multiLine: true);
    for (final file in Directory(
      'lib/features/onboarding',
    ).listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (!name.startsWith('onboarding_copy') || !name.endsWith('.dart')) {
        continue;
      }
      keys.addAll(
        entry.allMatches(file.readAsStringSync()).map((match) => match[1]!),
      );
    }
    expect(keys, isNotEmpty);
    final values = <String>[
      for (final locale in [
        const Locale('zh', 'CN'),
        const Locale('zh', 'TW'),
        const Locale('en', 'US'),
      ])
        for (final key in keys) OnboardingCopy(locale).text(key),
      ...simplifiedStartupStrings.values,
      ...traditionalStartupStrings.values,
      ...englishStartupStrings.values,
    ];
    for (final value in values) {
      expect(forbidden.hasMatch(value), isFalse, reason: value);
    }
  });

  test('guide copy does not describe usage modes', () {
    // Every guide table, including tips, empty states, tours and notices.
    final keys = {for (final table in GuideCopy.tables) ...table.keys};
    expect(keys, isNotEmpty);
    for (final locale in [
      const Locale('zh', 'CN'),
      const Locale('zh', 'TW'),
      const Locale('en', 'US'),
    ]) {
      final copy = GuideCopy(locale);
      for (final key in keys) {
        final value = copy.text(key);
        expect(forbidden.hasMatch(value), isFalse, reason: '$key: $value');
      }
    }
  });
}
