import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/diagnostics/frame_pace_log.dart';
import 'package:starbridge_flutter/app/diagnostics/social_window_open_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late FramePaceLog log;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('social-open-');
    log = FramePaceLog(
      directory,
      name: 'social-window-open.jsonl',
      olderName: 'social-window-open.1.jsonl',
    );
    SocialWindowOpenDiagnostics.testLog.value = log;
  });
  tearDown(() async {
    await log.idle;
    SocialWindowOpenDiagnostics.testLog.value = null;
    for (final kind in ['friends', 'notifications', 'messages']) {
      messenger.setMockMethodCallHandler(
        MethodChannel('starbridge/$kind-primary'),
        null,
      );
    }
    await directory.delete(recursive: true);
  });

  for (final kind in ['friends', 'notifications', 'messages']) {
    test('$kind writes one bounded whitelist line after opening', () async {
      var queries = 0;
      messenger.setMockMethodCallHandler(
        MethodChannel('starbridge/$kind-primary'),
        (call) async {
          expect(call.method, 'diagnose');
          queries++;
          return {
            'sinceStartMs': 1200,
            for (final key in [
              'mainActive',
              'nativeShown',
              'visible',
              'foreground',
              'rectIntersectsMonitor',
              'ownerVisible',
            ])
              key: true,
            'iconic': false, 'ownerForeground': false,
            // A native reply must never be copied wholesale into the log.
            'accountId': 'fixture-only',
            'name': 'fixture-only',
            'message': 'fixture-only',
          };
        },
      );
      final attempt = SocialWindowOpenDiagnostics.begin(kind)
        ..result = 'opened';
      await attempt.finish();
      await attempt.finish();
      final lines = await log.current.readAsLines();
      expect(lines, hasLength(1));
      final line = jsonDecode(lines.single) as Map;
      expect(line.keys.toSet(), {
        'at',
        'kind',
        'source',
        'mainActive',
        'sinceStartMs',
        'result',
        'nativeShown',
        'visible',
        'iconic',
        'foreground',
        'rectIntersectsMonitor',
        'ownerVisible',
        'ownerForeground',
      });
      expect(line['kind'], kind);
      expect(line['result'], 'opened');
      expect(line['nativeShown'], true);
      expect(line['sinceStartMs'], 1200);
      expect(lines.single, isNot(contains('fixture-only')));
      expect(queries, 1);
    });
  }

  test('idle and hidden time do not query native state or write', () async {
    var queries = 0;
    messenger.setMockMethodCallHandler(
      const MethodChannel('starbridge/friends-primary'),
      (_) async {
        queries++;
        return <String, Object?>{};
      },
    );
    // There is no visibility listener or periodic writer to advance.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(await directory.list().toList(), isEmpty);
    expect(queries, 0);
  });

  test('missing native diagnostics still records failed attempt', () async {
    final attempt = SocialWindowOpenDiagnostics.begin('friends');
    await attempt.finish();
    final line = jsonDecode((await log.current.readAsLines()).single) as Map;
    expect(line['result'], 'failed');
    expect(line['nativeShown'], isNull);
  });

  test('disabled reason never reports an old native show reply', () async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('starbridge/friends-primary'),
      (_) async => {'nativeShown': true},
    );
    final attempt = SocialWindowOpenDiagnostics.begin('friends')
      ..result = 'socialWindow.signInRequired';
    await attempt.finish();
    final line = jsonDecode((await log.current.readAsLines()).single) as Map;
    expect(line['result'], 'socialWindow.signInRequired');
    expect(line['nativeShown'], isNull);
  });

  test(
    'activation event uses the same file and excludes arbitrary fields',
    () async {
      await SocialWindowOpenDiagnostics.mainActivation({
        'firstActivateMs': 100,
        'firstMouseDownMs': 800,
        'firstMouseDownActive': false,
        'accountId': 'fixture-only',
      });
      final text = (await log.current.readAsLines()).single;
      final line = jsonDecode(text) as Map;
      expect(line['kind'], 'main-window-activation');
      expect(line['firstMouseDownActive'], false);
      expect(text, isNot(contains('fixture-only')));
    },
  );

  test('custom log rotates with the existing size bound', () async {
    final bounded = FramePaceLog(
      directory,
      maxBytes: 40,
      name: 'social-window-open.jsonl',
      olderName: 'social-window-open.1.jsonl',
    );
    await bounded.append([
      {'n': 1},
      {'n': 2},
      {'n': 3},
      {'n': 4},
      {'n': 5},
      {'n': 6},
    ]);
    expect(await bounded.current.length(), lessThanOrEqualTo(40));
    expect(await bounded.older.length(), lessThanOrEqualTo(40));
    expect(jsonDecode((await bounded.current.readAsLines()).last), {'n': 6});
  });
}
