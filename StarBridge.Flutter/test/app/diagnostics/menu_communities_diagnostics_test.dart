import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/diagnostics/menu_communities_diagnostics.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('menu-communities-'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes code, stage, reason and elapsed only', () {
    final file = File('${dir.path}/menu-communities.log');
    MenuCommunitiesDiagnostics.writeTo(
      file,
      'bridge.timeout',
      'relay',
      const Duration(milliseconds: 15012),
      'accountError',
    );
    MenuCommunitiesDiagnostics.writeTo(
      file,
      'name with spaces / 组织',
      'host',
      const Duration(milliseconds: 3),
      'name with spaces / 组织',
    );
    final lines = file.readAsLinesSync();
    expect(lines, hasLength(2));
    expect(
      lines[0],
      endsWith(
        'menu-communities code=bridge.timeout stage=relay '
        'reason=accountError elapsedMs=15012',
      ),
    );
    expect(
      lines[1],
      endsWith('code=other stage=host reason=bridge elapsedMs=3'),
    );
    expect(lines.join(), isNot(contains('组织')));
  });

  // The line must be written in release builds too: no build-mode gate and
  // no console-only output in the writer or at the menu call site.
  test('is not gated on the build mode', () {
    const sources = [
      'lib/app/diagnostics/menu_communities_diagnostics.dart',
      'lib/app/menu_overlay/menu_communities_page.dart',
    ];
    for (final path in sources) {
      final text = File(path).readAsStringSync();
      for (final gate in [
        'kDebugMode',
        'kReleaseMode',
        'kProfileMode',
        'debugPrint',
        'assert(',
      ]) {
        expect(text.contains(gate), isFalse, reason: '$path uses $gate');
      }
    }
    expect(
      File(sources[1]).readAsStringSync(),
      contains('onRelayedDirectoryFailure: MenuCommunitiesDiagnostics.record'),
    );
  });
}
