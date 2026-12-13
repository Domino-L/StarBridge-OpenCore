import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/achievement_scm_names.dart';
import 'package:starbridge_flutter/features/achievements/achievement_points.dart';
import 'package:starbridge_flutter/features/achievements/scm_achievement_key.dart';
import 'package:starbridge_flutter/features/achievements/scm_achievement_wire.dart'
    show scmDisplayText;

import '../../_support/restricted_files.dart';

Directory _repoRoot() {
  var root = Directory.current.absolute;
  while (!File('${root.path}/StarBridge.sln').existsSync()) {
    final parent = root.parent;
    if (parent.path == root.path) {
      fail('StarBridge.sln was not found above the test directory.');
    }
    root = parent;
  }
  return root;
}

void main() {
  const sampleTest = 'SCM lookup matches the Hong Kong and Core samples';
  const samplePath = '../shared/test-fixtures/scm-achievement-title-normalize.json';
  test(sampleTest, () {
    final sampleFile = File(samplePath);
    final samples = (jsonDecode(sampleFile.readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();
    expect(samples, hasLength(44));
    for (final (index, row) in samples.indexed) {
      final title = row['title'];
      final display =
          (title is String ? scmDisplayTitle(title) : null) ??
          (row['name'] as String);
      final key = scmAchievementKey(row['type'] as String, display);
      final match = matchScmAchievementQuality(key);
      final reason = 'sample ${index + 1}: $row';
      expect(key.title, row['key'], reason: reason);
      expect(match.group, row['group'], reason: reason);
      expect(match.quality.name, row['quality'], reason: reason);
      expect(
        match.group == null ? null : achievementQualityPoints(match.quality),
        row['points'],
        reason: reason,
      );
    }
  }, skip: restrictedFileSkip(sampleTest, 'sample', samplePath));

  test('SCM display title cleanup', () {
    expect(scmDisplayTitle(' ×国庆节！× '), '国庆节！');
    expect(scmDisplayTitle('\uFEFF登高望远\u0085'), '登高望远');
  });

  test('all SCM conditions have approved display fingerprints and translations', () {
    final source = File(
      '${_repoRoot().path}/StarBridge.Flutter/lib/app/localization/achievement_scm_names.dart',
    ).readAsStringSync();
    final table = RegExp(
      r"const _table = r'''(.*?)''';",
      dotAll: true,
    ).firstMatch(source);
    expect(table, isNotNull);
    final rows = (jsonDecode(table!.group(1)!) as List)
        .cast<Map<String, dynamic>>();
    expect(rows, hasLength(30));
    for (final row in rows) {
      final title = row['title'] as String;
      final group = row['group'] as String;
      final key = scmAchievementKey(
        group == scmDailyGroup ? 'NORMAL' : group,
        title,
      );
      final condition = row['condition'] as Map<String, dynamic>;
      final display = scmDisplayText(condition['source'] as String);
      expect(
        scmAchievementSourceHash(display),
        condition['sourceHash'],
        reason: title,
      );
      expect(
        scmAchievementCondition(key, display, 'zh-TW'),
        condition['zh-TW'],
        reason: title,
      );
      expect(
        scmAchievementCondition(key, display, 'en'),
        condition['en'],
        reason: title,
      );
      expect(
        scmAchievementCondition(key, display, 'zh-CN'),
        display,
        reason: title,
      );
      expect(row['description'], isNull, reason: title);
    }
  });
}
