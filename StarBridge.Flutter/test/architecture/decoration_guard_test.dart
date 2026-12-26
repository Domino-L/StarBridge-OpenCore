import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../_support/restricted_files.dart';

const _pendingBaseline = 46;
const _baseline =
    'test/architecture/component_guard_baseline/decoration_painters.tsv';

/// Text scan only: mask comments and literals while preserving line offsets.
/// CustomPainter declarations must not hide in a string or documentation sample.
Iterable<({String name, int line})> painterDeclarations(String source) sync* {
  final masked = _maskNonCode(source);
  for (final match in RegExp(
    r'\bclass\s+(\w+)(?:\s*<[^;{}]*>)?\s+extends\s+(?:\w+\.)?CustomPainter\b',
  ).allMatches(masked)) {
    yield (
      name: match[1]!,
      line: '\n'.allMatches(masked.substring(0, match.start)).length + 1,
    );
  }
}

String _maskNonCode(String source) {
  final output = source.split('');
  var offset = 0;
  void blank(int start, int end) {
    for (var i = start; i < end; i++) {
      if (output[i] != '\n' && output[i] != '\r') output[i] = ' ';
    }
  }

  while (offset < source.length) {
    final start = offset;
    if (source.startsWith('//', offset)) {
      while (offset < source.length && source[offset] != '\n') {
        offset++;
      }
    } else if (source.startsWith('/*', offset)) {
      var depth = 1;
      offset += 2;
      while (offset < source.length && depth > 0) {
        if (source.startsWith('/*', offset)) {
          depth++;
          offset += 2;
        } else if (source.startsWith('*/', offset)) {
          depth--;
          offset += 2;
        } else {
          offset++;
        }
      }
    } else {
      final raw =
          source[offset] == 'r' &&
          offset + 1 < source.length &&
          (source[offset + 1] == '"' || source[offset + 1] == "'");
      final quoteAt = raw ? offset + 1 : offset;
      final quote = source[quoteAt];
      if (quote != '"' && quote != "'") {
        offset++;
        continue;
      }
      final delimiter = source.startsWith(quote * 3, quoteAt)
          ? quote * 3
          : quote;
      offset = quoteAt + delimiter.length;
      while (offset < source.length) {
        if (!raw && source[offset] == r'\') {
          offset += offset + 1 < source.length ? 2 : 1;
        } else if (source.startsWith(delimiter, offset)) {
          offset += delimiter.length;
          break;
        } else {
          offset++;
        }
      }
    }
    blank(start, offset);
  }
  return output.join();
}

void main() {
  test('G7 every CustomPainter is registered and decorations have clearance tests', () {
    final declarations = <String, int>{};
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true, followLinks: false)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      for (final declaration in painterDeclarations(file.readAsStringSync())) {
        declarations['$path\t${declaration.name}'] = declaration.line;
      }
    }
    final registered = <String>{};
    final errors = <String>[];
    var pending = 0;
    final lines = File(_baseline).readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isEmpty || lines[i].startsWith('#')) continue;
      final fields = lines[i].split('\t');
      final location = '$_baseline:${i + 1}';
      if (fields.length != 4 || fields.any((f) => f.trim().isEmpty)) {
        errors.add('$location expected path, class, category, test/reason');
        continue;
      }
      final [path, name, category, evidence] = fields;
      // The telemetry panel is not part of the public source.
      if (path.startsWith('lib/features/game_log/telemetry_panel/') &&
          restrictedFileSkip(name, 'source', path) != null) {
        continue;
      }
      final key = '$path\t$name';
      if (path.startsWith('lib/design_system/appearance/') &&
          category != 'decoration') {
        errors.add(
          '$path:${declarations[key] ?? 1} frame/backdrop painters must be decoration',
        );
      }
      if (!registered.add(key)) {
        errors.add('$location duplicate $name');
      }
      if (!declarations.containsKey(key)) {
        errors.add('$location stale class $path $name');
      }
      if (category == 'decoration') {
        final test = File(evidence);
        if (!evidence.startsWith('test/') ||
            !evidence.endsWith('_test.dart') ||
            !test.existsSync() ||
            !test.readAsStringSync().contains('decoration_clearance.dart')) {
          errors.add(
            '$path:${declarations[key] ?? 1} decoration test must exist and reference decoration_clearance.dart',
          );
        }
      } else if (category == 'pending') {
        pending++;
      } else if (category != 'content') {
        errors.add('$location invalid category $category');
      }
    }
    for (final entry in declarations.entries) {
      if (!registered.contains(entry.key)) {
        final fields = entry.key.split('\t');
        errors.add(
          '${fields[0]}:${entry.value} ${fields[1]} 未登记：新装饰要接入 test/support/decoration_clearance.dart',
        );
      }
    }
    expect(errors, isEmpty, reason: errors.join('\n'));
    expect(
      pending,
      lessThanOrEqualTo(_pendingBaseline),
      reason: 'G7 pending 只许减少；新装饰要接入 test/support/decoration_clearance.dart',
    );
    expect(
      pending,
      greaterThanOrEqualTo(_pendingBaseline),
      reason: 'pending 已减少，请调低 decoration_guard_test.dart 的基线数至 $pending',
    );
  });

  test(
    'G7 scanner ignores comments and strings and preserves source lines',
    () {
      expect(
        painterDeclarations('''
// class Fake extends CustomPainter {}
/* class Fake2 extends CustomPainter {} */
final sample = "class Fake3 extends CustomPainter {}";
final class Real
    extends CustomPainter {}
''').toList(),
        [(name: 'Real', line: 4)],
      );
      expect(
        painterDeclarations('''
/* outer /* inner */ class Fake extends CustomPainter {} */
class Generic<T> extends rendering.CustomPainter {}
''').toList(),
        [(name: 'Generic', line: 2)],
      );
    },
  );
}
