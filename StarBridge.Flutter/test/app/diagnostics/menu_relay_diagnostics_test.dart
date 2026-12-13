import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/diagnostics/menu_relay_diagnostics.dart';

void main() {
  late Directory dir;

  setUp(() async {
    await MenuRelayDiagnostics.flushForTest();
    dir = await Directory.systemTemp.createTemp('menu-relay-');
  });
  tearDown(() async {
    await MenuRelayDiagnostics.flushForTest();
    await dir.delete(recursive: true);
  });

  test('generations expose relations with the previous logged session', () {
    final generations = MenuRelayGenerationDiagnostics();
    expect(generations.fields(700, 700), {
      'stateGen': 'same',
      'sessionGen': 'same',
    });
    expect(generations.fields(699, 700), {
      'stateGen': 'older',
      'sessionGen': 'same',
    });
    expect(generations.fields(702, 701), {
      'stateGen': 'newer',
      'sessionGen': 'newer',
    });
    expect(generations.fields(600, 600), {
      'stateGen': 'same',
      'sessionGen': 'older',
    });
  });

  test('hello and state call sites record the read capability', () {
    final source = File('lib/app/menu_overlay/menu_page_relay.dart')
        .readAsStringSync();
    final hello = source
        .split("MenuRelayDiagnostics.record('hello', {")
        .last
        .split('});')
        .first;
    final state = source
        .split("MenuRelayDiagnostics.record('state', {")
        .last
        .split('});')
        .first;
    expect(
      hello,
      contains("'read': session.hostCapabilities.contains('communities.read')"),
    );
    expect(state, contains("'read': logged.\$6"));
    expect(
      source,
      contains("session.hostCapabilities.contains('communities.read'),"),
    );
  });

  test('defers disk work and writes formatted lines in order', () async {
    final file = File('${dir.path}/nested/menu-relay.log');
    final generations = MenuRelayGenerationDiagnostics();
    MenuRelayDiagnostics.writeTo(file, 'hello', {
      ...generations.fields(700, 700),
      'caps': 3,
      'read': true,
      'accepted': true,
    });
    MenuRelayDiagnostics.writeTo(file, 'unsafe event', {
      'unsafe key': 'unsafe value',
    });
    // Even directory creation must wait until after the caller returns.
    expect(file.parent.existsSync(), isFalse);
    await MenuRelayDiagnostics.flushForTest();
    final lines = await file.readAsLines();
    expect(lines, hasLength(2));
    expect(
      lines.first,
      endsWith(
        'menu-relay event=hello stateGen=same sessionGen=same '
        'caps=3 read=true accepted=true',
      ),
    );
    expect(
      RegExp(r'(stateGen|sessionGen)=[0-9]').hasMatch(lines.first),
      isFalse,
    );
    expect(lines.last, endsWith('event=other other=other'));
  });

  test('drops oldest pending lines beyond 64', () async {
    final file = File('${dir.path}/menu-relay.log');
    for (var index = 0; index < 70; index++) {
      MenuRelayDiagnostics.writeTo(file, 'state', {'caps': index});
    }
    await MenuRelayDiagnostics.flushForTest();
    final lines = await file.readAsLines();
    expect(lines, hasLength(64));
    for (var index = 0; index < lines.length; index++) {
      expect(lines[index], endsWith('event=state caps=${index + 6}'));
    }
  });

  test('starts a fresh file above 256 KiB', () async {
    final file = File('${dir.path}/menu-relay.log');
    await file.writeAsString('x' * (256 * 1024 + 1));
    MenuRelayDiagnostics.writeTo(file, 'hello', const {});
    await MenuRelayDiagnostics.flushForTest();
    final lines = await file.readAsLines();
    expect(lines, hasLength(1));
    expect(lines.single, endsWith('menu-relay event=hello'));
  });

  test('appends at exactly 256 KiB and rotates on the next line', () async {
    final file = File('${dir.path}/menu-relay.log');
    await file.writeAsString('x' * (256 * 1024));
    MenuRelayDiagnostics.writeTo(file, 'hello', const {});
    await MenuRelayDiagnostics.flushForTest();
    expect(await file.length(), greaterThan(256 * 1024));
    MenuRelayDiagnostics.writeTo(file, 'state', const {});
    await MenuRelayDiagnostics.flushForTest();
    final lines = await file.readAsLines();
    expect(lines, hasLength(1));
    expect(lines.single, endsWith('menu-relay event=state'));
  });

  test('swallows a failed write and continues the queue', () async {
    final blocker = File('${dir.path}/blocker');
    await blocker.writeAsString('not a directory');
    final file = File('${dir.path}/menu-relay.log');
    MenuRelayDiagnostics.writeTo(
      File('${blocker.path}/menu-relay.log'),
      'hello',
      const {},
    );
    MenuRelayDiagnostics.writeTo(file, 'state', const {});
    await MenuRelayDiagnostics.flushForTest();
    expect(await file.readAsLines(), hasLength(1));
  });

  test('restarts the writer after a completed flush', () async {
    final file = File('${dir.path}/menu-relay.log');
    await MenuRelayDiagnostics.flushForTest();
    MenuRelayDiagnostics.writeTo(file, 'hello', const {});
    await MenuRelayDiagnostics.flushForTest();
    MenuRelayDiagnostics.writeTo(file, 'state', const {});
    await MenuRelayDiagnostics.flushForTest();
    expect(await file.readAsLines(), hasLength(2));
  });
}
