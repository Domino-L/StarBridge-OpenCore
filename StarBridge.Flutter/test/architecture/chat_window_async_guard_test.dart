import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Balanced call ranges, independent of line breaks, comments and strings.
List<String> unguardedWindowCalls(String source) {
  final tokens = <({String text, int offset})>[];
  final lexer = RegExp(
    r'''//[^\n]*|/\*[\s\S]*?\*/|r?'(?:\\.|[^'\\])*'|r?"(?:\\.|[^"\\])*"|[A-Za-z_$][\w$]*|=>|\?\.|[^\s]''',
  );
  for (final match in lexer.allMatches(source)) {
    final text = match[0]!;
    if (text.startsWith('//') ||
        text.startsWith('/*') ||
        text.startsWith("'") ||
        text.startsWith('"') ||
        text.startsWith("r'") ||
        text.startsWith('r"')) {
      continue;
    }
    tokens.add((text: text, offset: match.start));
  }
  final pairs = <int, int>{};
  final stack = <int>[];
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i].text == '(') stack.add(i);
    if (tokens[i].text == ')' && stack.isNotEmpty) {
      pairs[stack.removeLast()] = i;
    }
  }
  int? arguments(int i) {
    var next = i + 1;
    if (next < tokens.length && tokens[next].text == '<') {
      var depth = 1;
      next++;
      while (next < tokens.length && depth > 0) {
        if (tokens[next].text == '<') depth++;
        if (tokens[next].text == '>') depth--;
        next++;
      }
    }
    if (next < tokens.length && tokens[next].text == '!') next++;
    return next < tokens.length && tokens[next].text == '(' ? next : null;
  }

  final guards = <(int, int)>[];
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i].text != 'guarded') continue;
    final start = arguments(i);
    if (start != null && pairs[start] != null) {
      guards.add((start, pairs[start]!));
    }
  }
  bool guarded(int i) => guards.any((r) => r.$1 < i && i < r.$2);
  final failures = <String>[];
  void reject(int i) {
    final line =
        '\n'.allMatches(source.substring(0, tokens[i].offset)).length + 1;
    failures.add('$line: ${tokens[i].text}');
  }

  for (var i = 0; i < tokens.length; i++) {
    final name = tokens[i].text;
    final start = arguments(i);
    if (start != null &&
        (name == 'request' ||
            name.startsWith('invoke') && name.endsWith('Method'))) {
      final end = pairs[start];
      final after = end == null || end + 1 >= tokens.length
          ? ''
          : tokens[end + 1].text;
      if (after != '=>' && after != '{' && after != 'async' && !guarded(i)) {
        reject(i);
      }
    }
    if (start != null &&
        i >= 2 &&
        tokens[i - 2].text == 'channel' &&
        tokens[i - 1].text == '.' &&
        name != 'setMethodCallHandler' &&
        !guarded(i)) {
      reject(i);
    }
    if (name != 'await' || guarded(i)) continue;
    // New awaited receiver operations are RPCs regardless of method name.
    // close/cancel only dispose local streams and lifecycle subscriptions.
    var j = i + 1;
    while (j < tokens.length &&
        !const {';', ',', '}', '?'}.contains(tokens[j].text)) {
      if (tokens[j].text == '.' || tokens[j].text == '?.') {
        if (j + 1 < tokens.length) {
          final method = tokens[j + 1].text;
          if (arguments(j + 1) != null &&
              !const {'close', 'cancel', 'guarded'}.contains(method)) {
            reject(j + 1);
          }
        }
        break;
      }
      j++;
    }
  }
  return failures;
}

void main() {
  test('new unguarded RPCs fail, including multiline and generic calls', () {
    for (final source in [
      "Future f() async { return await request('newRpc', {}); }",
      "Future f() async { await channel.invokeMethod<Object?>('rpc'); }",
      'Future f() async { await port.newOperation(); }',
      "void f() { channel.send('rpc'); }",
      'Future f() async { await (port as Port).newOperation(); }',
      "void f() { request('fireAndForget', {}); }",
      '// generation.guarded(() =>\nFuture f() async { await port.history(); }',
    ]) {
      expect(unguardedWindowCalls(source), isNotEmpty, reason: source);
    }
    expect(
      unguardedWindowCalls('''
      Future f() async {
        await generation.guarded(
          () => channel.invokeMethod<Object?>('rpc'));
        await generation.guarded(() async {
          return await port.newOperation();
        });
      }
    '''),
      isEmpty,
    );
  });

  test('all chat window RPCs use the shared generation guard', () {
    final failures = <String>[];
    for (final file
        in Directory('lib/app/social_windows')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      // The transport is guarded too; only the utility itself is exempt.
      if (file.uri.pathSegments.last == 'window_generation.dart') continue;
      failures.addAll(
        unguardedWindowCalls(file.readAsStringSync())
            .map((failure) => '${file.path}:$failure'),
      );
    }
    expect(failures, isEmpty, reason: failures.join('\n'));
  });
}
