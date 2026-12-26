import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'material_control_allowlist.dart';

/// 12-03 (user, achievement hall): "some buttons still use Flutter's default
/// style". Outside lib/design_system, interactive controls come from the
/// StarBridge components, never Flutter's Material defaults:
///
/// | Material                                  | StarBridge                        |
/// |-------------------------------------------|-----------------------------------|
/// | Text/Outlined/Filled/ElevatedButton       | StarBridgeActionButton            |
/// | IconButton                                | StarBridgeIconAction / NativeIconAction |
/// | Filter/Choice/ActionChip                  | StarBridgeChoiceChip              |
/// | InputChip                                 | StarBridgeRemovableChipGroup      |
/// | SegmentedButton, ToggleButtons            | StarBridgeSegmentedControl        |
/// | DropdownButton(FormField), DropdownMenu   | StarBridgeSelectField / FormField / CompactSelect |
/// | PopupMenuButton                           | StarBridgeMenuAnchor              |
/// | Switch(ListTile)                          | StarBridgeSwitch                  |
/// | Checkbox(ListTile)                        | StarBridgeCheckboxTile            |
/// | Radio(ListTile)                           | StarBridgeRadioGroup              |
/// | Slider, RangeSlider                       | StarBridgeSlider                  |
/// | Tooltip                                   | StarBridgeTooltip                 |
/// | SnackBar (shown directly)                 | showStarBridgeSnackBar            |
/// | AlertDialog, SimpleDialog                 | StarBridgeAlertDialog             |
///
/// Uses that existed when the gate was added are counted per file in
/// [materialControlAllowlist]. Replacing one means lowering that count (the
/// test fails on a stale count too). Never rename or wrap to dodge the scan.
/// The merge line lowers counts with `scan_material.py --shrink`, which
/// refuses any increase.
///
/// Known limits: dot shorthand in inferred argument or return positions is
/// skipped. Local variables shadowing an import prefix are not resolved.
/// In a multi-variable declaration, an initializer with a generic type test
/// like `x is Map<int, String> ? a : b` may be cut off at the type argument comma.
/// These are accepted for 0.7.4 (scheduler, 12-03): closing them needs real
/// symbol resolution (an analyzer dependency), reconsidered for 0.8.0.
void main() {
  test('Material default controls stay inside the design system', () {
    final found = <String, List<String>>{};
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/design_system/')) continue;
      for (final hit in materialControlHits(file.readAsStringSync())) {
        (found[path] ??= []).add('$path:${hit.line} ${hit.control}');
      }
    }
    final added = <String>[], stale = <String>[];
    for (final MapEntry(key: path, value: hits) in found.entries) {
      final allowed = materialControlAllowlist[path] ?? 0;
      if (hits.length > allowed) {
        added.add('${hits.join('\n')}\n  (allowed $allowed)');
      } else if (hits.length < allowed) {
        stale.add("'$path': ${hits.length}, (was $allowed)");
      }
    }
    for (final MapEntry(key: path, value: allowed)
        in materialControlAllowlist.entries) {
      if (allowed > 0 && !found.containsKey(path)) {
        stale.add("'$path' removed (was $allowed)");
      }
    }
    expect(
      added,
      isEmpty,
      reason: 'use the StarBridge component instead (table above)',
    );
    expect(
      stale,
      isEmpty,
      reason: 'lower these counts in material_control_allowlist.dart',
    );
  });

  test('SnackBar presenter names are used only in ordinary calls', () {
    final violations = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll(r'\', '/');
      if (path.startsWith('lib/design_system/')) continue;
      for (final token in _invalidPresenterUses(file.readAsStringSync())) {
        violations.add('$path:${token.line} ${token.text}');
      }
    }
    expect(violations, isEmpty);
  });

  test('presenter names are rejected in declarations and references', () {
    const sample = r'''
void showStarBridgeSnackBar() {}
class Example {
  Future<List<int>> showStarBridgeSnackBar() async => [];
  int get starBridgeSnackBarFromContext => 0;
  set starBridgeSnackBarFromContext(int value) {}
}
final starBridgeSnackBarFromContext = 0;
void example(String? showStarBridgeSnackBar, {int? starBridgeSnackBarFromContext}) {}
void run(showStarBridgeSnackBar) {}
dynamic unused, showStarBridgeSnackBar;
void Function(BuildContext, SnackBar) showStarBridgeSnackBar;
void references() {
  use(showStarBridgeSnackBar, starBridgeSnackBarFromContext);
  obj.showStarBridgeSnackBar(context);
  final presenter = starBridgeSnackBarFromContext;
  final description = '$showStarBridgeSnackBar';
}
import 'design_system.dart' show showStarBridgeSnackBar;
''';
    expect(_invalidPresenterUses(sample), [
      (line: 1, text: 'showStarBridgeSnackBar'),
      (line: 3, text: 'showStarBridgeSnackBar'),
      (line: 4, text: 'starBridgeSnackBarFromContext'),
      (line: 5, text: 'starBridgeSnackBarFromContext'),
      (line: 7, text: 'starBridgeSnackBarFromContext'),
      (line: 8, text: 'showStarBridgeSnackBar'),
      (line: 8, text: 'starBridgeSnackBarFromContext'),
      (line: 9, text: 'showStarBridgeSnackBar'),
      (line: 10, text: 'showStarBridgeSnackBar'),
      (line: 11, text: 'showStarBridgeSnackBar'),
      (line: 13, text: 'showStarBridgeSnackBar'),
      (line: 13, text: 'starBridgeSnackBarFromContext'),
      (line: 14, text: 'showStarBridgeSnackBar'),
      (line: 15, text: 'starBridgeSnackBarFromContext'),
      (line: 16, text: 'showStarBridgeSnackBar'),
      (line: 18, text: 'showStarBridgeSnackBar'),
    ]);
  });

  test('presenter names are allowed in ordinary calls', () {
    const sample = '''
import 'design_system.dart' as ds;
void example() {
  // void showStarBridgeSnackBar() {}
  showStarBridgeSnackBar(context);
  use(null, showStarBridgeSnackBar(context));
  do showStarBridgeSnackBar(context, s); while (x);
  final result = cond ? showStarBridgeSnackBar(context) : null;
  ds.showStarBridgeSnackBar(context);
  ds.starBridgeSnackBarFromContext<Map<String, int>>(context);
  return showStarBridgeSnackBar(context);
}
Object exampleArrow() => showStarBridgeSnackBar(context);
''';
    expect(_invalidPresenterUses(sample), isEmpty);
  });

  test('scanner sees aliases, line breaks and generics, not comments', () {
    const sample = '''
// TextButton( in a comment
final a = material.IconButton(onPressed: null, icon: x);
final b = TextButton
    (onPressed: null, child: y);
final c = DropdownButton<Map<String, int>>(items: []);
final d = TextButton.styleFrom(padding: z);
final e = "TextButton(";
final f = showStarBridgeSnackBar(
  context,
  SnackBar(content: w),
);
final g = Switch(value: true, onChanged: null); // trailing note
final h = ['https://x.test', IconButton(onPressed: null, icon: x)];
showStarBridgeSnackBar(context, SnackBar(content: a)); final i = SnackBar(content: b);
starBridgeSnackBarFromContext(context, bar: const material.SnackBar(content: c));
showStarBridgeSnackBar(context, wrap(SnackBar(content: d)));
''';
    expect(
      [for (final h in materialControlHits(sample)) '${h.line} ${h.control}'],
      [
        '2 IconButton',
        '3 TextButton',
        '5 DropdownButton',
        '12 Switch',
        '13 IconButton',
        '14 SnackBar',
        '16 SnackBar',
      ],
    );

    const literals = """
/* IconButton() /* nested */ SnackBar() */
final raw = r'// TextButton('; final button = IconButton.filled();
final multiline = '''
  Switch() // still in the string
''';
final suffix = [ ...DropdownButton<Map<String, int>>.named() ];
""";
    expect(materialControlHits(literals), [
      (line: 2, control: 'IconButton'),
      (line: 6, control: 'DropdownButton'),
    ]);

    const shorthandAndPresenters = '''
import 'design_system.dart' as ds;
IconButton button = .new(onPressed: null, icon: glyph);
final IconButton b = .filled(onPressed: null, icon: glyph);
final IconButton? optional = .filled(onPressed: null, icon: glyph);
obj.showStarBridgeSnackBar(context, SnackBar(content: x));
showStarBridgeSnackBar(context, SnackBar(content: x));
ds.showStarBridgeSnackBar(context, SnackBar(content: x));
obj.ds.showStarBridgeSnackBar(context, SnackBar(content: x));
obj?.showStarBridgeSnackBar(context, SnackBar(content: x));
obj..showStarBridgeSnackBar(context, SnackBar(content: x));
ds.showStarBridgeSnackBar<Object>(context, SnackBar(content: x));
''';
    expect(materialControlHits(shorthandAndPresenters), [
      (line: 2, control: 'IconButton'),
      (line: 3, control: 'IconButton'),
      (line: 4, control: 'IconButton'),
      (line: 5, control: 'SnackBar'),
      (line: 8, control: 'SnackBar'),
      (line: 9, control: 'SnackBar'),
      (line: 10, control: 'SnackBar'),
    ]);
  });

  test('dot shorthand is counted for each variable in one declaration', () {
    const sample = '''
IconButton a = .new(icon: glyph, onPressed: null), b = .filled();
''';
    expect(materialControlHits(sample), [
      (line: 1, control: 'IconButton'),
      (line: 1, control: 'IconButton'),
    ]);
  });
}

typedef MaterialControlHit = ({int line, String control});

/// Shared lexical scan for architecture checks that need balanced arguments.
({List<({String text, int line})> tokens, Map<int, int> closing}) controlTokens(
  String source,
) {
  final tokens = _DartTokenizer(source).scan();
  return (tokens: tokens, closing: _closingTokens(tokens));
}

/// Raw Material control constructions in [source], by line. Comments and
/// literal text do not count. A SnackBar passed directly to a shared presenter
/// is allowed. Dot shorthand is detected in explicitly typed declarations.
/// Shorthand with a type inferred from an argument or return context is skipped.
List<MaterialControlHit> materialControlHits(String source) {
  final (:tokens, closing: closingTokens) = controlTokens(source);
  final importPrefixes = _importPrefixes(tokens);
  final presenterArguments = <int>{};
  final enclosing = <int>[];
  final hits = <MaterialControlHit>[];
  for (var start = 0; start < tokens.length; start++) {
    if (enclosing.isNotEmpty && closingTokens[enclosing.last] == start) {
      enclosing.removeLast();
    }
    if (closingTokens.containsKey(start)) enclosing.add(start);
    if (_presenters.contains(tokens[start].text)) {
      final arguments = _presenterCallArguments(
        tokens,
        closingTokens,
        importPrefixes,
        start,
      );
      if (arguments != null) presenterArguments.add(arguments);
    }
    if (!_isIdentifier(tokens[start].text) ||
        _memberAccessTokens.contains(_tokenAt(tokens, start - 1))) {
      continue;
    }

    var controlIndex = start;
    if (!_controls.contains(tokens[controlIndex].text) &&
        _tokenAt(tokens, start + 1) == '.') {
      controlIndex += 2;
    }
    final control = _tokenAt(tokens, controlIndex);
    if (!_controls.contains(control)) continue;

    var arguments = _afterTypeArguments(tokens, controlIndex + 1);
    for (final line in _shorthandInitializerLines(
      tokens,
      closingTokens,
      arguments,
      tokens[start].line,
    )) {
      hits.add((line: line, control: control));
    }
    if (_tokenAt(tokens, arguments) == '.') {
      final constructor = _tokenAt(tokens, arguments + 1);
      if (!_isIdentifier(constructor) || constructor == 'styleFrom') continue;
      arguments = _afterTypeArguments(tokens, arguments + 2);
    }
    if (_tokenAt(tokens, arguments) != '(') continue;

    if (control == 'SnackBar' &&
        enclosing.isNotEmpty &&
        presenterArguments.contains(enclosing.last) &&
        _isDirectPresenterArgument(
          tokens,
          start,
          closingTokens[arguments],
          enclosing.last,
        )) {
      continue;
    }
    hits.add((line: tokens[start].line, control: control));
  }
  return hits;
}

const _controls = {
  'TextButton',
  'ElevatedButton',
  'OutlinedButton',
  'IconButton',
  'FilledButton',
  'FloatingActionButton',
  'FilterChip',
  'ChoiceChip',
  'ActionChip',
  'InputChip',
  'SegmentedButton',
  'ToggleButtons',
  'DropdownButton',
  'DropdownButtonFormField',
  'DropdownMenu',
  'PopupMenuButton',
  'Switch',
  'SwitchListTile',
  'Checkbox',
  'CheckboxListTile',
  'Radio',
  'RadioListTile',
  'Slider',
  'RangeSlider',
  'Tooltip',
  'AlertDialog',
  'SimpleDialog',
  'SnackBar',
};

const _presenters = {'showStarBridgeSnackBar', 'starBridgeSnackBarFromContext'};
const _memberAccessTokens = {'.', '?.', '..', '?..'};
const _delimiters = {'(': ')', '[': ']', '{': '}'};

typedef _Token = ({String text, int line});

String _tokenAt(List<_Token> tokens, int index) =>
    index >= 0 && index < tokens.length ? tokens[index].text : '';

Set<String> _importPrefixes(List<_Token> tokens) {
  final prefixes = <String>{};
  for (var index = 0; index + 1 < tokens.length; index++) {
    // String literals, including import URIs, emit an empty boundary token.
    if (tokens[index].text != 'import' || tokens[index + 1].text.isNotEmpty) {
      continue;
    }
    for (var part = index + 2; part < tokens.length; part++) {
      if (tokens[part].text == ';') break;
      if (tokens[part].text == 'as') {
        final prefix = _tokenAt(tokens, part + 1);
        if (_isIdentifier(prefix)) prefixes.add(prefix);
        break;
      }
    }
  }
  return prefixes;
}

Iterable<int> _shorthandInitializerLines(
  List<_Token> tokens,
  Map<int, int> closingTokens,
  int afterType,
  int firstLine,
) sync* {
  var variable = _tokenAt(tokens, afterType) == '?' ? afterType + 1 : afterType;
  if (!_isIdentifier(_tokenAt(tokens, variable))) return;
  final continuationLines = <int>[];
  var first = true;
  while (_isIdentifier(_tokenAt(tokens, variable))) {
    var end = variable + 1;
    if (_tokenAt(tokens, end) == '=') {
      final initializer = end + 1;
      if (_tokenAt(tokens, initializer) == '.' &&
          _isIdentifier(_tokenAt(tokens, initializer + 1)) &&
          _tokenAt(tokens, initializer + 2) == '(') {
        if (first) {
          yield firstLine;
        } else {
          continuationLines.add(tokens[variable].line);
        }
      }
      end = _afterInitializer(tokens, closingTokens, initializer);
    }
    final separator = _tokenAt(tokens, end);
    if (separator == ';') {
      // A parameter default can look like the first variable. Only carry the
      // type across commas when the list ends as a variable declaration.
      yield* continuationLines;
      return;
    }
    if (separator != ',') return;
    variable = end + 1;
    first = false;
  }
}

int _afterInitializer(
  List<_Token> tokens,
  Map<int, int> closingTokens,
  int start,
) {
  var index = start;
  while (index < tokens.length) {
    final text = tokens[index].text;
    if (const {',', ';', ')', ']', '}'}.contains(text)) break;
    final closing = closingTokens[index];
    if (closing != null) {
      index = closing + 1;
      continue;
    }
    final afterArguments = _afterTypeArguments(tokens, index);
    if (afterArguments != index &&
        const {'(', '.', '[', '{'}.contains(_tokenAt(tokens, afterArguments))) {
      index = afterArguments;
      continue;
    }
    index++;
  }
  return index;
}

Iterable<_Token> _invalidPresenterUses(String source) sync* {
  final tokens = _DartTokenizer(source).scan();
  final closingTokens = _closingTokens(tokens);
  final importPrefixes = _importPrefixes(tokens);
  for (var index = 0; index < tokens.length; index++) {
    if (_presenters.contains(tokens[index].text) &&
        _presenterCallArguments(tokens, closingTokens, importPrefixes, index) ==
            null) {
      yield tokens[index];
    }
  }
}

int? _presenterCallArguments(
  List<_Token> tokens,
  Map<int, int> closingTokens,
  Set<String> importPrefixes,
  int name,
) {
  final arguments = _afterTypeArguments(tokens, name + 1);
  if (_tokenAt(tokens, arguments) != '(') return null;
  final closing = closingTokens[arguments];
  if (closing == null ||
      const {
        '{',
        '=>',
        'async',
        'sync',
      }.contains(_tokenAt(tokens, closing + 1))) {
    return null;
  }

  final preceding = _tokenAt(tokens, name - 1);
  if (_memberAccessTokens.contains(preceding)) {
    final hasImportPrefix =
        preceding == '.' &&
        importPrefixes.contains(_tokenAt(tokens, name - 2)) &&
        !_memberAccessTokens.contains(_tokenAt(tokens, name - 3));
    return hasImportPrefix ? arguments : null;
  }
  const callKeywords = {
    'return',
    'await',
    'yield',
    'throw',
    'do',
    'else',
    'case',
    'in',
    'is',
    'as',
  };
  if ((_isIdentifier(preceding) && !callKeywords.contains(preceding)) ||
      const {'>', ')', ']'}.contains(preceding)) {
    return null;
  }
  // A preceding '?' can be the conditional operator. The body check above
  // already rejects declarations with a nullable return type.
  return arguments;
}

Map<int, int> _closingTokens(List<_Token> tokens) {
  final closing = <int, int>{};
  final opening = <int>[];
  for (var index = 0; index < tokens.length; index++) {
    final text = tokens[index].text;
    if (_delimiters.containsKey(text)) {
      opening.add(index);
    } else if (opening.isNotEmpty &&
        text == _delimiters[tokens[opening.last].text]) {
      closing[opening.removeLast()] = index;
    }
  }
  return closing;
}

int _afterTypeArguments(List<_Token> tokens, int start) {
  if (_tokenAt(tokens, start) != '<') return start;
  var depth = 1;
  for (var index = start + 1; index < tokens.length; index++) {
    final text = tokens[index].text;
    if (text == '<') depth++;
    if (text == '>') {
      depth--;
      if (depth == 0) return index + 1;
    }
    if (text == ';' || text.isEmpty) break;
  }
  return start;
}

bool _isDirectPresenterArgument(
  List<_Token> tokens,
  int start,
  int? end,
  int owner,
) {
  if (end == null) return false;

  var argumentStart = start;
  if (const {'const', 'new'}.contains(_tokenAt(tokens, argumentStart - 1))) {
    argumentStart--;
  }
  if (_tokenAt(tokens, argumentStart - 1) == ':' &&
      _isIdentifier(_tokenAt(tokens, argumentStart - 2))) {
    argumentStart -= 2;
  }
  return (argumentStart == owner + 1 ||
          _tokenAt(tokens, argumentStart - 1) == ',') &&
      const {',', ')'}.contains(_tokenAt(tokens, end + 1));
}

bool _isIdentifier(String text) =>
    text.isNotEmpty && _isIdentifierStart(text.codeUnitAt(0));

bool _isIdentifierStart(int char) =>
    (char >= 65 && char <= 90) ||
    (char >= 97 && char <= 122) ||
    char == 95 ||
    char == 36 ||
    char >= 128;

class _DartTokenizer {
  _DartTokenizer(this.source);

  final String source;
  final _tokens = <_Token>[];
  var _offset = 0;
  var _line = 1;

  List<_Token> scan() {
    _scanCode();
    return _tokens;
  }

  int _peek([int ahead = 0]) =>
      _offset + ahead < source.length ? source.codeUnitAt(_offset + ahead) : -1;

  void _advance() {
    if (_peek() == 10 || (_peek() == 13 && _peek(1) != 10)) _line++;
    _offset++;
  }

  void _scanCode({bool interpolation = false}) {
    var braces = interpolation ? 1 : 0;
    while (_offset < source.length) {
      final char = _peek();
      final next = _peek(1);
      if (char <= 32) {
        _advance();
      } else if (char == 47 && next == 47) {
        while (_peek() >= 0 && _peek() != 10 && _peek() != 13) {
          _advance();
        }
      } else if (char == 47 && next == 42) {
        _skipBlockComment();
      } else if (_isQuote(char) || (char == 114 && _isQuote(next))) {
        _scanString(raw: char == 114);
      } else {
        final start = _offset;
        _advance();
        if (_isIdentifierStart(char)) {
          while (_isIdentifierStart(_peek()) ||
              (_peek() >= 48 && _peek() <= 57)) {
            _advance();
          }
        } else if (char == 61 && next == 62) {
          _advance();
        } else if (char == 46 || (char == 63 && next == 46)) {
          // A spread starts an expression. Member and cascade dots qualify it.
          while (_offset - start < 3 && _peek() == 46) {
            _advance();
          }
          if (source.startsWith('...', start) && _peek() == 63) _advance();
        }
        _tokens.add((text: source.substring(start, _offset), line: _line));
        if (interpolation && char == 123) braces++;
        if (interpolation && char == 125) {
          braces--;
          if (braces == 0) return;
        }
      }
    }
  }

  void _skipBlockComment() {
    _offset += 2;
    var depth = 1;
    while (_offset < source.length && depth > 0) {
      if (source.startsWith('/*', _offset)) {
        depth++;
        _offset += 2;
      } else if (source.startsWith('*/', _offset)) {
        depth--;
        _offset += 2;
      } else {
        _advance();
      }
    }
  }

  void _scanString({required bool raw}) {
    if (raw) _offset++;
    final quote = source[_offset];
    final triple = quote * 3;
    final delimiter = source.startsWith(triple, _offset) ? triple : quote;
    // Keep a boundary token so code on either side cannot form a call.
    _tokens.add((text: '', line: _line));
    _offset += delimiter.length;
    while (_offset < source.length) {
      if (source.startsWith(delimiter, _offset)) {
        _offset += delimiter.length;
        return;
      }
      if (!raw && _peek() == 92) {
        _advance();
        if (_offset < source.length) _advance();
      } else if (!raw && _peek() == 36 && _peek(1) == 123) {
        _tokens.add((text: '{', line: _line));
        _offset += 2;
        _scanCode(interpolation: true);
      } else if (!raw &&
          _peek() == 36 &&
          _peek(1) != 36 &&
          _isIdentifierStart(_peek(1))) {
        _advance();
        final start = _offset;
        while (_peek() != 36 &&
            (_isIdentifierStart(_peek()) || (_peek() >= 48 && _peek() <= 57))) {
          _advance();
        }
        _tokens.add((text: source.substring(start, _offset), line: _line));
        _tokens.add((text: '', line: _line));
      } else {
        _advance();
      }
    }
  }

  bool _isQuote(int char) => char == 34 || char == 39;
}
