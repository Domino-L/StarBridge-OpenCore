import 'dart:convert';
import 'dart:io';

typedef CopyRow = (String location, String text);

final _han = RegExp('[一-龥]');
final _traditional = RegExp(
  r"""\b(?:traditional|isTraditional|hant|isHant|tw|isTw|zhTw|zhHant)\b|['"](?:TW|Hant|zh-TW|zh-Hant)['"]""",
  caseSensitive: false,
);

// Consume comments and quoted strings together so quotes inside comments
// and comment delimiters inside strings do not affect field positions.
final _tokens = RegExp(
  r'''//[^\n]*|/\*[\s\S]*?\*/|r?"""[\s\S]*?"""|'''
  r"""r?'''[\s\S]*?'''|"""
  r'''r'[^'\n]*'|r"[^"\n]*"|'(?:\$\{(?:[^{}\n]|\{[^{}\n]*\})*\}|\\.|[^'\\\n])*'|"(?:\$\{(?:[^{}\n]|\{[^{}\n]*\})*\}|\\.|[^"\\\n])*"''',
);
final _escape = RegExp(r'\\(u[0-9a-fA-F]{4}|.)');

String _value(String token) {
  final raw = token.startsWith('r');
  final quoted = raw ? token.substring(1) : token;
  final width = quoted.startsWith("'''") || quoted.startsWith('"""') ? 3 : 1;
  final body = quoted.substring(width, quoted.length - width);
  if (raw) return body;
  // Keep source spelling for interpolations, which have no constant value.
  final interpolated = RegExp(r'(?<!\\)\$(?:\w|\{)').hasMatch(body);
  return (interpolated ? quoted : body).replaceAllMapped(_escape, (m) {
    final part = m[1]!;
    if (part.length == 5) {
      return String.fromCharCode(int.parse(part.substring(1), radix: 16));
    }
    if (interpolated) return m[0]!;
    return const {'n': '\n', 'r': '\r', 't': '\t'}[part] ?? part;
  });
}

// Private tables expose lookups but no enumerable keys. Let the Flutter
// test exercise those lookups with the very same input as the scanner.
typedef ResourceVisitor = void Function(String path, String name, String data);

List<CopyRow> traditionalSourceCopy({
  ResourceVisitor? visit,
  void Function(String, String)? english,
}) {
  final rows = <CopyRow>[];
  for (final file in Directory(
    'lib',
  ).listSync(recursive: true, followLinks: false).whereType<File>()) {
    final path = file.path.replaceAll('\\', '/');
    if (!path.endsWith('.dart') ||
        RegExp('secret|credential', caseSensitive: false).hasMatch(path)) {
      continue;
    }
    final source = file.readAsStringSync();
    if (_han.hasMatch(source) || source.contains(r'\u')) {
      rows.addAll(scanCopy(path, source, visit: visit, english: english));
    }
  }
  return rows;
}

final _interpolation = RegExp(r'\$\{((?:[^{}\n]|\{[^{}\n]*\})*)\}');
final _label = RegExp(
  r"""(?:\b(?:traditional|isTraditional|hant|isHant|tw|isTw|zhTw|zhHant)|['"](?:TW|Hant|zh-TW|zh-Hant|zhHant)['"]|_traditional)\s*(?:=>|:|=)\s*$""",
  caseSensitive: false,
);
final _condition = RegExp(
  r'''(?:^|[;?:,{])((?:[^;?:,{}]|\{[^{}]*\})*?)(?:\?|=>|\)\s*(?:\{\s*)?return)\s*$''',
);
final _negative = RegExp(
  r'!\s*(?:is)?(?:traditional|hant|tw|zhTw)\b|!=',
  caseSensitive: false,
);

bool _marked(String prefix) {
  if (_label.hasMatch(prefix)) return true;

  final condition = _condition.firstMatch(prefix)?[1];
  return condition != null &&
      _traditional.hasMatch(condition) &&
      !_negative.hasMatch(condition);
}

final _table = RegExp(r'\b_traditional\s*=\s*<String,\s*String>\s*\{[^}]*\}');
final _recordKeyEnd = RegExp(r'\s*:\s*\(');
final _end = RegExp(r'\s*,?\s*[\])]');

List<CopyRow> scanCopy(
  String path,
  String source, {
  int firstLine = 1,
  ResourceVisitor? visit,
  void Function(String, String)? english,
}) {
  final rows = <CopyRow>[];
  final tables = _table.allMatches(source).toList();
  final fields = <(int, String)>[];
  var offset = 0;
  var commentEnd = 0;
  var line = firstLine;
  for (final match in _tokens.allMatches(source)) {
    final gap = source.substring(offset, match.start);
    line += '\n'.allMatches(gap).length;
    final start = line;
    final token = match[0]!;
    line += '\n'.allMatches(token).length;
    offset = match.end;
    if (token.startsWith('/')) {
      commentEnd = offset;
      continue;
    }
    final text = _value(token);
    final location = '$path:$start';
    if (path.endsWith('/achievement_scm_names.dart') &&
        gap.trimRight().endsWith('_table =')) {
      visit?.call(path, '_table', text);
      jsonDecode(
        text,
        reviver: (key, value) {
          if (key == 'zh-TW' && value is String && _han.hasMatch(value)) {
            rows.add((location, value));
          }
          return value;
        },
      );
      continue;
    }
    if (path.endsWith('/key_bindings_names.dart') ||
        path.endsWith('/key_bindings_caps.dart')) {
      final name = RegExp(r'(_\w+Rows)\s*=\s*$').firstMatch(gap)?[1];
      if (name != null) {
        visit?.call(path, name, text);
        for (final row in const LineSplitter().convert(text.trim())) {
          final columns = row.split('|');
          rows.add(('$path:$name:${columns.first}', columns[2]));
        }
        continue;
      }
    }

    if (source.startsWith(_recordKeyEnd, offset) && !_han.hasMatch(text)) {
      visit?.call(path, 'recordKey', text);
    }
    if (!token.startsWith('r') && token.contains(r'${')) {
      for (final expression in _interpolation.allMatches(token)) {
        final nestedLine =
            start +
            '\n'.allMatches(token.substring(0, expression.start)).length;
        rows.addAll(
          scanCopy(
            path,
            expression[1]!,
            firstLine: nestedLine,
            english: english,
          ),
        );
      }
    }
    if (gap.trim().isEmpty && fields.isNotEmpty) {
      final (number, previous) = fields.removeLast();
      fields.add((number, previous + text));
    } else {
      if (gap.trim() != ',') fields.clear();
      fields.add((start, text));
    }
    // Lists have exactly three fields. Calls and records can have leading arguments.
    final closing = _end.matchAsPrefix(source, offset)?[0];
    if (closing != null) {
      final n = fields.length;
      final triple =
          (n == 3 || (n > 3 && closing.endsWith(')'))) &&
          _han.hasMatch(fields[n - 3].$2);
      // Only a Han-free last field is an English column; three Chinese
      // list items (e.g. setup steps) only look like a (zh, tw, en) triple.
      if (triple &&
          _han.hasMatch(fields[n - 2].$2) &&
          !_han.hasMatch(fields.last.$2)) {
        english?.call(location, fields.last.$2);
      }
      if (triple && !_han.hasMatch(text)) {
        final (number, value) = fields[n - 2];
        if (_han.hasMatch(value)) rows.add(('$path:$number', value));
      } else if (n == 2 &&
          path.endsWith('/catalog_names.dart') &&
          _han.hasMatch(text)) {
        rows.add((location, text));
      }
    }
    if (!_han.hasMatch(text)) continue;
    final newline = source.lastIndexOf('\n', match.start);
    final previous = newline <= 0 ? -1 : source.lastIndexOf('\n', newline - 1);
    final prefix = source.substring(
      commentEnd > previous ? commentEnd : previous + 1,
      match.start,
    );
    if ((gap.trim() == ':' &&
            tables.any((t) => t.start < match.start && match.start < t.end)) ||
        _marked(prefix)) {
      rows.add((location, text));
    }
  }
  return rows;
}
