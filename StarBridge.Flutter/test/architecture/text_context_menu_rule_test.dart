import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Context menu step 6 (user D115): every text field and selectable text in
/// the client names its right-click menu, normally the shared
/// `starBridgeTextContextMenu` / `starBridgeSelectionContextMenu`, so a new
/// field cannot silently fall back to Flutter's own menu. The in-game menu
/// overlay keeps Flutter's menus this version (plan 3.5) and is not checked,
/// except the files the friends window shares with it.
void main() {
  test('text fields and selectable text name their context menu', () {
    final widget = RegExp(
      r'\b(TextField|TextFormField|SelectableText(?:\.rich)?|SelectionArea)\(',
    );
    final missing = <String>[];
    var checked = 0;
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where(
          (f) =>
              !_path(f).startsWith('lib/app/menu_overlay/') ||
              _friendsWindow.contains(_path(f)),
        );
    for (final file in files) {
      final source = file.readAsStringSync();
      for (final match in widget.allMatches(source)) {
        final lineStart = source.lastIndexOf('\n', match.start) + 1;
        final line = source.substring(lineStart, match.start).trimLeft();
        if (line.startsWith('//')) continue;
        final end = _closingParen(source, match.end - 1);
        checked++;
        if (!source.substring(match.end, end).contains('contextMenuBuilder')) {
          final row = '\n'.allMatches(source.substring(0, match.start)).length;
          missing.add('${_path(file)}:${row + 1} ${match.group(1)}');
        }
      }
    }
    expect(checked, greaterThan(100), reason: 'the scan found the fields');
    expect(
      missing,
      isEmpty,
      reason:
          'add contextMenuBuilder: starBridgeTextContextMenu '
          '(SelectionArea: starBridgeSelectionContextMenu)',
    );
  });
}

/// Menu overlay files the standalone friends window also shows (plan 3.5):
/// checked too; inside the overlay its root scope keeps Flutter's menus.
const _friendsWindow = {
  'lib/app/menu_overlay/menu_friends_view.dart',
  'lib/app/menu_overlay/menu_friends_controls.dart',
};

String _path(File file) => file.path.replaceAll(r'\', '/');

/// The index of the parenthesis closing the one at [open], skipping string
/// literals; the end of [source] if unbalanced.
int _closingParen(String source, int open) {
  var depth = 0;
  String? quote;
  for (var i = open; i < source.length; i++) {
    final c = source[i];
    if (quote != null) {
      if (c == r'\') {
        i++;
      } else if (c == quote) {
        quote = null;
      }
      continue;
    }
    if (c == "'" || c == '"') {
      quote = c;
    } else if (c == '(') {
      depth++;
    } else if (c == ')' && --depth == 0) {
      return i;
    }
  }
  return source.length;
}
