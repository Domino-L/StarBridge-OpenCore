import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/startup/startup_failure_details.dart';
import 'package:starbridge_flutter/app/startup/startup_native_window_binding.dart';
import 'package:starbridge_flutter/app/startup/startup_session.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/home/home_scene.dart';
import 'package:starbridge_flutter/platform/host/native_host_connector.dart';
import 'package:starbridge_flutter/platform/lifecycle/startup_native_window_port.dart';

void main() {
  test('host pipe timeout keeps its diagnostic code and connection reason', () {
    final details = StartupFailureDetails(
      language: 'en',
      host: true,
      failure: const StartupFailure('host.pipe.connect_timeout'),
      totalSeconds: 45,
      failureSeconds: 45,
      automaticRetries: 0,
      manualRetries: 0,
    );
    final connectionFailure = StartupFailureDetails(
      language: 'en',
      host: true,
      failure: const StartupFailure('host.pipe.connect_failed'),
      totalSeconds: 45,
      failureSeconds: 45,
      automaticRetries: 0,
      manualRetries: 0,
    );
    expect(details.body, contains('host.pipe.connect_timeout'));
    expect(details.body, isNot(contains('host.start_failed')));
    expect(
      details.body.replaceAll(
        'host.pipe.connect_timeout',
        'host.pipe.connect_failed',
      ),
      connectionFailure.body,
    );
  });

  test(
    'reports the phases and completes on an actionable account state',
    () async {
      final port = _Port();
      final session = StartupSession();
      final frames = <void Function()>[];
      final binding = _binding(session, port, afterFrame: frames.add);
      await binding.refreshWindow();
      session.markPresented();
      session.readingPreferences();
      session.readingAccount();
      final account = const AccountProjection.loading().copyWith(
        operation: AccountOperation.none,
        sessionState: AccountSessionState.signedIn,
      );
      session.resolveAccount(account, firstContentSettled: false);
      session.resolveAccount(
        account.copyWith(
          sessionState: AccountSessionState.credentialTemporarilyUnavailable,
        ),
      );
      expect(session.value, StartupPhase.complete);
      expect(port.phases, [
        'connecting',
        'preferences',
        'account',
        'content',
        'complete',
      ]);
      expect(port.updates.last['shellFrameRequested'], isFalse);
      frames.single();
      expect(port.phases.last, 'complete');
      expect(port.updates.last['shellFrameRequested'], isTrue);
      expect(port.phases, isNot(contains('ready')));
      expect(port.phases, isNot(contains('accountUnavailable')));
    },
  );

  test(
    'native success skips handoff motion even after prior presentation',
    () async {
      final port = _Port();
      final session = StartupSession()..markPresented();
      final binding = _binding(session, port);
      await binding.refreshWindow();
      session.resolveAccount(
        const AccountProjection.loading().copyWith(
          operation: AccountOperation.none,
          sessionState: AccountSessionState.signedOut,
        ),
      );
      expect(session.complete, isTrue);
      expect(port.phases, ['connecting', 'complete', 'complete']);
    },
  );

  testWidgets('sends timed host updates and immediate settings details', (
    tester,
  ) async {
    final port = _Port();
    final session = StartupSession();
    final clock = tester.binding.clock;
    final started = clock.now();
    var attempts = 0;
    final binding = _binding(
      session,
      port,
      elapsed: () => clock.now().difference(started),
      onRetry: () async {
        attempts++;
      },
    );
    await binding.refreshWindow();
    binding.hostFailure(const StartupFailure('host.pipe.connect_failed'));
    session.hostUnavailable();
    expect(port.updates.last['retryInSeconds'], 2);
    final updateCount = port.updates.length;
    await tester.pump(const Duration(milliseconds: 999));
    expect(port.updates.length, updateCount);
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.updates.length, updateCount + 1);
    expect(port.updates.last['retryInSeconds'], 1);
    await tester.pump(const Duration(seconds: 28));
    expect(port.updates.last['detailsAvailable'], isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(port.updates.last['detailsAvailable'], isTrue);
    expect(
      port.updates.last['detailsText'],
      contains('30 s since the first failure'),
    );
    port.retry.add(null);
    expect(attempts, 1);
    binding.retryAttempt(automatic: false);
    binding.retryAttempt(automatic: true);
    binding.settingsFailure(
      const StartupFailure('applicationPreferences.read_failed'),
    );
    session.preferencesUnavailable();
    expect(port.updates.last['detailsAvailable'], isTrue);
    expect(
      port.updates.last['detailsText'],
      contains('applicationPreferences.read_failed'),
    );
    expect(port.updates.last['retryInSeconds'], isNull);
    expect(
      port.updates.last['detailsText'],
      contains('Automatic retries: 1. Manual retries: 1.'),
    );
    binding.dispose();
  });

  for (final (language, labels, done, failed, waiting, retries, missing) in [
    (
      'zh-Hans',
      ['本机服务', '应用设置', '账号状态', '首页'],
      '已完成',
      '失败',
      '还没开始',
      '自动重试 3 次，手动重试 2 次。',
      '找不到随附的本机服务程序。',
    ),
    (
      'zh-Hant',
      ['本機服務', '應用程式設定', '帳號狀態', '首頁'],
      '已完成',
      '失敗',
      '尚未開始',
      '自動重試 3 次，手動重試 2 次。',
      '找不到隨附的本機服務程式。',
    ),
    (
      'en',
      ['Local service', 'App settings', 'Account status', 'Home'],
      'Complete',
      'Failed',
      'Not started',
      'Automatic retries: 3. Manual retries: 2.',
      'The bundled local service executable could not be found.',
    ),
  ]) {
    test('diagnostic states and retry counts in $language', () {
      for (final host in [true, false]) {
        final details = StartupFailureDetails(
          language: language,
          host: host,
          failure: host
              ? const StartupFailure('host.executable_missing')
              : const StartupFailure('applicationPreferences.read_failed', 5),
          totalSeconds: 37,
          failureSeconds: 31,
          automaticRetries: 3,
          manualRetries: 2,
          now: DateTime.utc(2026, 11, 22),
        );
        for (final text in [details.body, details.diagnostics]) {
          final states = [
            host ? failed : done,
            host ? waiting : failed,
            waiting,
            waiting,
          ];
          for (var i = 0; i < labels.length; i++) {
            expect(
              text.split('\n'),
              contains('${i + 1}. ${labels[i]} — ${states[i]}'),
            );
          }
          expect(text, contains(retries));
          if (host) expect(text, contains(missing));
          if (!host) {
            final (cause, code) = switch (language) {
              'zh-Hans' => ('原因： 无法读取应用设置。', '系统错误码： 5'),
              'zh-Hant' => ('原因： 無法讀取應用程式設定。', '系統錯誤碼： 5'),
              _ => (
                'Cause: Could not read app settings.',
                'System error code: 5',
              ),
            };
            expect(text.split('\n'), containsAll([cause, code]));
          }
          expect(
            text,
            contains(
              host
                  ? 'host.executable_missing'
                  : 'applicationPreferences.read_failed',
            ),
          );
        }
        expect(details.diagnostics, contains('2026-11-22T00:00:00.000Z'));
      }
    });
  }

  for (final (kind, input, marker) in [
    (
      'drive path',
      r'C:\Users\Example Person\AppData\Local\StarBridge',
      '<path>',
    ),
    (
      'UNC with spaces',
      r'\\fixture\Home Share\Fixture User\StarBridge\NativeHost.exe',
      '<path>',
    ),
    (
      'environment path',
      r'%USERPROFILE%\Fixture Person\StarBridge',
      '%USERPROFILE%\\<redacted> ',
    ),
    ('URL', 'https://example.test/fixture', '<redacted>'),
    (
      'authorization header',
      'authorization: Bearer fixture-value',
      '<redacted>',
    ),
    ('bearer value', 'Bearer fixture-value', '<redacted>'),
    ('labelled token', 'token=fixture-value', '<redacted>'),
    ('cookie', 'Cookie: fixture-value', '<redacted>'),
    ('account ID', 'account_id=fixture-account', '<redacted>'),
    ('bare identity field', 'username fixture-user', '<redacted>'),
    ('email', 'fixture@example.test', '<redacted>'),
    ('JWT shape', 'eyJheader.encodedPayload.encodedSignature', '<redacted>'),
    ('UUID', '12345678-1234-1234-1234-1234567890ab', '<redacted>'),
    ('opaque value', '1234567890abcdef1234567890abcdef', '<redacted>'),
  ]) {
    test('redacts $kind independently and excludes untrusted diagnostics', () {
      expect(sanitizeStartupError(input), marker);
      for (final (code, raw, expected) in [
        ('host.executable_missing', input, 'host.executable_missing'),
        (input, null, 'host.start_failed'),
      ]) {
        final details = StartupFailureDetails(
          language: 'en',
          host: true,
          failure: StartupFailure.fromError(
            NativeHostConnectionException(code, raw),
            'host.start_failed',
          ),
          totalSeconds: 31,
          failureSeconds: 30,
          automaticRetries: 1,
          manualRetries: 0,
        );
        for (final text in [details.body, details.diagnostics]) {
          expect(text, contains(expected));
          expect(text, isNot(contains(input)));
        }
      }
    });
  }

  test('writes confirmed preferences through the injected store and tolerates failure', () async {
    final port = _Port()..failSave = true;
    final session = StartupSession();
    final binding = _binding(session, port);
    await binding.refreshWindow();
    binding.preferencesConfirmed('zh-Hans', false);
    await Future<void>.delayed(Duration.zero);
    expect(session.value, StartupPhase.connecting);
    port.failSave = false;
    binding.preferencesConfirmed('zh-Hans', false);
    await Future<void>.delayed(Duration.zero);
    binding.preferencesConfirmed('en', true);
    await Future<void>.delayed(Duration.zero);
    expect(port.records, [('zh-Hans', false), ('en', true)]);
  });

  test(
    'valid launch scene wins and an invalid scene uses the normal selection',
    () {
      expect(
        HomeScenes.resolveLaunch(['--home-scene=area18-dusk']),
        HomeScenes.area18Dusk,
      );
      expect(
        HomeScenes.resolveLaunch(['--home-scene=missing'], Random(12)),
        HomeScenes.choose(Random(12)),
      );
    },
  );

  test('diagnostics keep the client and Windows version, numbers only', () {
    StartupFailureDetails details(String? client, String system) =>
        StartupFailureDetails(
          language: 'en',
          host: true,
          failure: const StartupFailure('host.executable_missing'),
          totalSeconds: 31,
          failureSeconds: 31,
          automaticRetries: 0,
          manualRetries: 0,
          clientVersion: client,
          systemVersion: system,
          now: DateTime.utc(2026, 11, 23),
        );
    final ok = details('0.7.4.109', '"Windows 11 Home" 10.0 (Build 26200)');
    expect(ok.diagnostics, contains('Client version: 0.7.4.109'));
    expect(ok.diagnostics, contains('Windows version: 10.0.26200'));
    // Compare the two version lines whole; the edition name is dropped.
    final lines = ok.diagnostics.split('\n');
    expect(lines, contains('Client version: 0.7.4.109'));
    expect(lines, contains('Windows version: 10.0.26200'));
    for (final bad in [
      r'C:\Users\Example\StarBridge',
      r'\\fixture\Home Share\Fixture User',
      // A valid-looking version inside other text is still rejected.
      r'\\fixture\Home Share\10.0 (Build 26200)',
      '0.7.4 beta',
      '',
    ]) {
      final text = details(bad, bad).diagnostics;
      expect(text, contains('Client version: —'), reason: bad);
      expect(text, contains('Windows version: —'), reason: bad);
      expect(text, isNot(contains(r'Users\Example')));
      expect(text, isNot(contains('Fixture User')));
    }
    expect(details(null, '').diagnostics, contains('Client version: —'));
  });
}

StartupNativeWindowBinding _binding(
  StartupSession session,
  _Port port, {
  void Function(void Function())? afterFrame,
  Duration Function()? elapsed,
  Future<void> Function()? onRetry,
}) {
  final binding = StartupNativeWindowBinding(
    session: session,
    port: port,
    onRetry: onRetry ?? () async {},
    onWindowChanged: () {},
    retryDelay: const Duration(seconds: 2),
    elapsed: elapsed,
    afterFrame: afterFrame ?? (callback) => callback(),
  );
  addTearDown(() async {
    binding.dispose();
    session.dispose();
    await port.retry.close();
    await port.unavailable.close();
  });
  return binding;
}

final class _Port implements StartupNativeWindowPort {
  final retry = StreamController<void>.broadcast(sync: true);
  final unavailable = StreamController<void>.broadcast(sync: true);
  final updates = <Map<String, Object?>>[];
  final records = <(String, bool)>[];
  bool failSave = false;
  List<Object?> get phases => updates.map((value) => value['phase']).toList();

  @override
  Stream<void> get startupRetryRequests => retry.stream;
  @override
  Stream<void> get startupWindowUnavailable => unavailable.stream;
  @override
  Future<StartupNativeWindowState> startupWindowState() async =>
      const StartupNativeWindowState(
        active: true,
        language: 'en',
        firstPaintMs: 12,
      );
  @override
  Future<void> startupProgress(Map<String, Object?> progress) async {
    updates.add(progress);
  }

  @override
  Future<bool> saveStartupWindowRecord(
    String language,
    bool startMinimized,
  ) async {
    if (failSave) return false;
    records.add((language, startMinimized));
    return true;
  }
}
