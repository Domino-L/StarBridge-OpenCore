import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('menu chat handoff preserves detached-window foreground ownership', () {
    final runner = File('windows/runner/menu_overlay_bridge.cpp')
        .readAsStringSync();
    final start = runner.indexOf('const bool chat_window =');
    expect(start, greaterThanOrEqualTo(0));
    final handoff = runner.substring(
      start,
      runner.indexOf('call.method_name() == "bridgeRelay"', start),
    );
    expect(handoff, contains('window_.Hide(!chat_window, "tool")'));
    expect(
      handoff,
      contains('if (!chat_window && client_ && IsWindow(client_))'),
    );
  });

  test('chat entries never navigate to a main-window messages page', () {
    final violations = <String>[];
    // Route lookup in the shell resolves the page-less window descriptor.
    // Window content may retain its loading/guide surface identifier.
    final navigation = RegExp(
      r'''(?:OpenDestinationIntent|openPage|openDestination|navigate|pushNamed|go|selectRoute)\s*\(\s*['"]/messages(?:\?[^'"]*)?['"]''',
    );
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((file) => file.path.endsWith('.dart'))) {
      final path = file.path.replaceAll('\\', '/');
      if (path.startsWith('lib/app/social_windows/')) continue;
      final source = file.readAsStringSync();
      for (final match in navigation.allMatches(source)) {
        final line =
            '\n'.allMatches(source.substring(0, match.start)).length + 1;
        violations.add('$path:$line ${match.group(0)}');
      }
      if (source.contains('messagePage:') ||
          source.contains('requestConversation(') ||
          source.contains('openMessagesPage')) {
        violations.add('$path retains retired main-window chat plumbing');
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
