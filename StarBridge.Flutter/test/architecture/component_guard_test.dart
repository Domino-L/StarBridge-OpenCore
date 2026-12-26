import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'outline_field_guard.dart';
import '../_support/restricted_files.dart';

typedef GuardHit = ({int line, String text});

final _patterns = <String, RegExp>{
  'g1_avatar': RegExp(r'\b(?:CircleAvatar|ClipOval)\s*\('),
  'g2_native_buttons': RegExp(
    r'\b(?:TextButton(?:\.icon)?|OutlinedButton(?:\.icon)?|FilledButton(?:\.(?:icon|tonal))?)\s*\(',
  ),
  'g3_search': RegExp(r'\bTextField\s*\('),
  'g4_pagination': RegExp(r'\bclass\s+\w*(?:Pagination|Pager)\w*\b'),
  'g6_quiet': RegExp(r'\bStarBridgeActionKind\.quiet\b'),
};

const _advice = {
  'g1_avatar': 'use StarBridgeAvatar',
  'g2_native_buttons': 'use bordered StarBridgeActionButton',
  'g3_search': 'use StarBridgeSearchField',
  'g4_pagination': 'use StarBridgePaginationBar',
  'g6_quiet': 'use secondary / primary / danger bordered buttons',
};

/// Deliberately textual gates, matching the agreed G1–G6 inventory. Search
/// looks at the 40 lines AFTER the TextField start, plus its own line.
/// Counts are per occurrence, not per line. Do not regenerate baselines to
/// accept additions; only lower them as existing uses are removed.
List<GuardHit> componentHits(String source, String guard) {
  final lines = source.split('\n');
  return [
    for (final match in _patterns[guard]!.allMatches(source))
      if (guard != 'g3_search' ||
          lines
              .skip('\n'.allMatches(source.substring(0, match.start)).length)
              .take(41)
              .join('\n')
              .contains(RegExp(r'\b(?:StandardIconSemantic|Icons)\.search\b')))
        (
          line: '\n'.allMatches(source.substring(0, match.start)).length + 1,
          text: match.group(0)!,
        ),
  ];
}

Map<String, int> _baseline(String guard) {
  final result = <String, int>{};
  for (final row in File(
    'test/architecture/component_guard_baseline/$guard.tsv',
  ).readAsLinesSync()) {
    if (row.isEmpty || row.startsWith('#')) continue;
    final fields = row.split('\t');
    expect(fields, hasLength(2), reason: 'invalid baseline row: $row');
    expect(result, isNot(contains(fields[0])), reason: 'duplicate path: $row');
    final count = int.parse(fields[1]);
    expect(count, greaterThan(0));
    result[fields[0]] = count;
  }
  return result;
}

List<String> baselineProblems(
  Map<String, List<GuardHit>> found,
  Map<String, int> baseline,
) => [
  for (final path in {...found.keys, ...baseline.keys}.toList()..sort())
    if ((found[path]?.length ?? 0) > (baseline[path] ?? 0))
      '$path: added uses (allowed ${baseline[path] ?? 0})\n'
          '${found[path]!.map((h) => '$path:${h.line} ${h.text}').join('\n')}'
    else if ((found[path]?.length ?? 0) < (baseline[path] ?? 0))
      '$path:1 lower baseline to ${found[path]?.length ?? 0} '
          '(was ${baseline[path]}); remove the row if zero',
];

/// Extract literals without treating apostrophes in comments as delimiters.
/// Supports raw / escaped / multiline literals and preserves source offsets.
Iterable<({int offset, String text})> _literals(String source) sync* {
  var i = 0;
  while (i < source.length) {
    if (source.startsWith('//', i)) {
      final end = source.indexOf('\n', i);
      i = end < 0 ? source.length : end + 1;
      continue;
    }
    if (source.startsWith('/*', i)) {
      var depth = 1;
      i += 2;
      while (i < source.length && depth > 0) {
        if (source.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (source.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      }
      continue;
    }
    final quote = source[i];
    if (quote != "'" && quote != '"') {
      i++;
      continue;
    }
    final start = i;
    final raw = i > 0 && source[i - 1] == 'r';
    final delimiter = source.startsWith(quote * 3, i) ? quote * 3 : quote;
    i += delimiter.length;
    final content = i;
    while (i < source.length && !source.startsWith(delimiter, i)) {
      i += !raw && source[i] == r'\' ? 2 : 1;
    }
    yield (
      offset: start,
      text: source.substring(content, i.clamp(0, source.length)),
    );
    i += delimiter.length;
  }
}

List<GuardHit> chineseBrandHits(String path, String source) {
  final installer = path == '../installer/InstallerCustomMessages.iss';
  final literals = installer
      ? <({int offset, String text})>[
          for (final match in RegExp(
            r'^(?:chinesesimplified|chinesetraditional)\.[^\r\n]*',
            multiLine: true,
          ).allMatches(source))
            (offset: match.start, text: match.group(0)!),
        ]
      : _literals(source);
  final hits = <GuardHit>[];
  for (final literal in literals) {
    if (!RegExp(r'[\u4e00-\u9fff]').hasMatch(literal.text)) continue;
    var text = literal.text;
    if (path == 'lib/app/localization/startup_strings.dart') {
      // Real process name: users must find this exact executable.
      text = text.replaceAll('StarBridge.NativeHost.exe', '');
    }
    if (installer) {
      // Sample path matches the real default directory name.
      text = text.replaceAll(r'D:\StarBridge', '');
      // Quoted names identify the real on-disk subfolder, not the UI brand.
      text = text.replaceAll('「StarBridge」子文件夹', '');
      text = text.replaceAll('「StarBridge」子資料夾', '');
    }
    if (text.contains('StarBridge')) {
      hits.add((
        line: '\n'.allMatches(source.substring(0, literal.offset)).length + 1,
        text: literal.text,
      ));
    }
  }
  return hits;
}

void main() {
  test('G7 custom TextField outlines only decrease in app and features', () {
    final sources = <String, String>{};
    for (final root in ['lib/app', 'lib/features']) {
      for (final file in Directory(root).listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        if (source.contains('TextField') ||
            source.contains('OutlineInputBorder')) {
          sources[file.path.replaceAll(r'\', '/')] = source;
        }
      }
    }
    expect(
      baselineProblems(
        outlineFieldHits(sources),
        _baseline('g7_text_field_outline'),
      ),
      isEmpty,
      reason: 'Inherit the shared input theme. Only lower stale TSV counts.',
    );
  });

  test(
    'G7 follows decorations without counting nearby controls or literals',
    () {
      final hits = outlineFieldHits({
        'helpers.dart': 'InputDecoration custom() => const InputDecoration(border: OutlineInputBorder());',
        'fields.dart': '''
        // TextField(decoration: InputDecoration(border: OutlineInputBorder()))
        const sample = "TextField(decoration: custom())";
        final edge = const OutlineInputBorder();
        final decorated = InputDecoration(enabledBorder: edge);
        TextField(decoration: decorated);
        TextField(decoration: custom().copyWith(isDense: true));
        TextField(
          controller: makeController(')'),
          decoration: const InputDecoration(
            focusedBorder: OutlineInputBorder(),
          ),
        );
        TextField(decoration: InputDecoration(border: InputBorder.none));
        TextField(decoration: const InputDecoration(isDense: true));
        TextFormField(decoration: custom());
        StarBridgeSelectFormField(decoration: InputDecoration(border: edge));
      ''',
      });
      expect(hits.keys, ['fields.dart']);
      expect(hits['fields.dart']!.map((hit) => hit.line), [5, 6, 7]);
    },
  );

  for (final guard in _patterns.keys) {
    test('$guard only decreases from its checked-in baseline', () {
      final found = <String, List<GuardHit>>{};
      final root = guard == 'g6_quiet' ? 'lib' : 'lib/features';
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final path = entity.path.replaceAll(r'\', '/');
        final hits = componentHits(entity.readAsStringSync(), guard);
        if (hits.isNotEmpty) found[path] = hits;
      }
      expect(
        baselineProblems(found, _baseline(guard)),
        isEmpty,
        reason: '${_advice[guard]}; lower stale TSV counts, never raise them',
      );
    });
  }

  const installerPath = '../installer/InstallerCustomMessages.iss';
  const installerCheck = 'G5 Chinese installer copy uses the Chinese name';
  test(
    installerCheck,
    () {
      expect(
        chineseBrandHits(installerPath, File(installerPath).readAsStringSync()),
        isEmpty,
        reason: 'use 星海舰桥 (zh-CN) / 星海艦橋 (zh-TW)',
      );
    },
    skip: restrictedFileSkip(installerCheck, 'installer', installerPath),
  );

  test('G5 Chinese product copy uses the Chinese name', () {
    final paths = <String>[];
    for (final root in [
      'lib/app/localization',
      'lib/features/onboarding',
      'lib/shared/guide',
    ]) {
      for (final file in Directory(root).listSync(recursive: true)) {
        if (file is! File || !file.path.endsWith('.dart')) continue;
        if (root != 'lib/app/localization' &&
            !file.uri.pathSegments.last.contains('copy')) {
          continue;
        }
        paths.add(file.path.replaceAll(r'\', '/'));
      }
    }
    expect(
      [
        for (final path in paths)
          for (final hit in chineseBrandHits(
            path,
            File(path).readAsStringSync(),
          ))
            '$path:${hit.line} ${hit.text}',
      ],
      isEmpty,
      reason: 'use 星海舰桥 (zh-CN) / 星海艦橋 (zh-TW)',
    );
  });

  test('text gates recognize constructors, pagination and search window', () {
    expect(
      componentHits('CircleAvatar(\nClipOval(', 'g1_avatar'),
      hasLength(2),
    );
    expect(componentHits('BoxShape.circle', 'g1_avatar'), isEmpty);
    expect(
      componentHits('''
TextButton( TextButton.icon( OutlinedButton( OutlinedButton.icon(
FilledButton( FilledButton.icon( FilledButton.tonal(
TextButton.styleFrom( StarBridgeActionButton(
''', 'g2_native_buttons'),
      hasLength(7),
    );
    expect(
      componentHits(
        'class _PagerState {} class MyPagination {} class Page {}',
        'g4_pagination',
      ),
      hasLength(2),
    );
    expect(
      componentHits('TextField(\n${'\n' * 39}Icons.search', 'g3_search'),
      hasLength(1),
    );
    expect(
      componentHits('TextField(\n${'\n' * 40}Icons.search', 'g3_search'),
      isEmpty,
    );
    expect(
      componentHits('TextField( StandardIconSemantic.search', 'g3_search'),
      hasLength(1),
    );
    expect(
      componentHits(
        'StarBridgeActionKind.quiet StarBridgeActionKind.secondary',
        'g6_quiet',
      ),
      hasLength(1),
    );
  });

  test(
    'baseline rejects new files, increases, decreases and deleted files',
    () {
      const hit = (line: 7, text: 'ClipOval(');
      expect(
        baselineProblems(
          {
            'a': [hit],
          },
          {'a': 1},
        ),
        isEmpty,
      );
      expect(
        baselineProblems({
          'a': [hit],
        }, {}),
        hasLength(1),
      );
      expect(
        baselineProblems(
          {
            'a': [hit, hit],
          },
          {'a': 1},
        ),
        hasLength(1),
      );
      expect(
        baselineProblems(
          {
            'a': [hit],
          },
          {'a': 2},
        ),
        hasLength(1),
      );
      expect(baselineProblems({}, {'a': 1}), hasLength(1));
    },
  );

  test('G5 exceptions are exact and restricted to their owning files', () {
    const startup = 'lib/app/localization/startup_strings.dart';
    const installer = '../installer/InstallerCustomMessages.iss';
    expect(
      chineseBrandHits(startup, "'检查 StarBridge.NativeHost.exe。'"),
      isEmpty,
    );
    expect(
      chineseBrandHits('other.dart', "'检查 StarBridge.NativeHost.exe。'"),
      hasLength(1),
    );
    expect(
      chineseBrandHits(startup, "'StarBridge 检查 StarBridge.NativeHost.exe。'"),
      hasLength(1),
    );
    expect(
      chineseBrandHits(installer, r'''
chinesesimplified.DataInvalid=例如 D:\StarBridge。
chinesesimplified.DataOccupied=「StarBridge」子文件夹已有内容
chinesetraditional.DataOccupied=「StarBridge」子資料夾已有內容
english.Test=StarBridge example
'''),
      isEmpty,
    );
    expect(
      chineseBrandHits(installer, 'chinesesimplified.Test=StarBridge 子文件夹'),
      hasLength(1),
    );
    expect(
      chineseBrandHits('copy.dart', '''
// 'StarBridge 中文'
/* nested /* 'StarBridge 中文' */ */
'English StarBridge'; '星海舰桥'; "StarBridge 中文";
'''),
      hasLength(1),
    );
  });
}
