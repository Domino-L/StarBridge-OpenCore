import 'material_control_rule_test.dart' show controlTokens;

typedef OutlineFieldHit = ({int line, String text});

/// Count constructor sites, including borders supplied by local variables and
/// InputDecoration helpers. Like the Material gate this is a lexical check,
/// without import resolution or type inference.
Map<String, List<OutlineFieldHit>> outlineFieldHits(
  Map<String, String> sources,
) {
  final files = sources.map((path, source) => MapEntry(path, _Scan(source)));
  final publicHelpers = <String>{};
  for (final file in files.values) {
    file.collectHelpers(publicHelpers);
  }
  final found = <String, List<OutlineFieldHit>>{};
  for (final entry in files.entries) {
    final hits = entry.value.fields(publicHelpers);
    if (hits.isNotEmpty) found[entry.key] = hits;
  }
  return found;
}

class _Scan {
  _Scan(String source) : code = controlTokens(source);

  final ({List<({String text, int line})> tokens, Map<int, int> closing}) code;
  final _local = <String>{'OutlineInputBorder'};

  String _at(int i) =>
      i < 0 || i >= code.tokens.length ? '' : code.tokens[i].text;

  // Stop at a sibling argument or statement, skipping nested calls, lists
  // and closures. Comments and literal parentheses were removed by the lexer.
  int _end(int start) {
    var i = start;
    while (i < code.tokens.length &&
        !const {',', ';', ')', '}'}.contains(_at(i))) {
      i = (code.closing[i] ?? i) + 1;
    }
    return i;
  }

  bool _uses(int start, int end, Set<String> names) {
    for (var i = start; i < end; i++) {
      if (_at(i + 1) == ':') continue;
      if (_at(i - 1) == '.' && _at(i + 1) != '(') continue;
      if (names.contains(_at(i))) return true;
    }
    return false;
  }

  void collectHelpers(Set<String> publicHelpers) {
    var depth = 0;
    for (var i = 0; i < code.tokens.length; i++) {
      if (_at(i) == '{') depth++;
      if (_at(i) == '}') depth--;
      if (!const {
        'InputDecoration',
        'OutlineInputBorder',
        'InputBorder',
      }.contains(_at(i))) {
        continue;
      }
      final name = _at(i + 1);
      if (_at(i + 2) != '(') continue;
      final body = (code.closing[i + 2] ?? i) + 1;
      if (!const {'{', '=>'}.contains(_at(body))) continue;
      final end = code.closing[body] ?? _end(body);
      if (!_uses(body, end, _local)) continue;
      _local.add(name);
      if (depth == 0 && !name.startsWith('_')) publicHelpers.add(name);
    }
  }

  List<OutlineFieldHit> fields(Set<String> publicHelpers) {
    final names = {..._local, ...publicHelpers};
    final hits = <OutlineFieldHit>[];
    for (var i = 0; i < code.tokens.length; i++) {
      if (_at(i) == '=' && _at(i - 1) != '=' && _at(i + 1) != '=') {
        if (_uses(i + 1, _end(i + 1), names)) names.add(_at(i - 1));
      }
      if (_at(i) != 'TextField' || _at(i + 1) != '(') continue;
      final end = code.closing[i + 1] ?? i;
      for (var j = i + 2; j < end; j = (code.closing[j] ?? j) + 1) {
        if (_at(j) != 'decoration' || _at(j + 1) != ':') continue;
        if (_uses(j + 2, _end(j + 2), names)) {
          hits.add((
            line: code.tokens[i].line,
            text: 'TextField with custom outline',
          ));
        }
        break;
      }
    }
    return hits;
  }
}
