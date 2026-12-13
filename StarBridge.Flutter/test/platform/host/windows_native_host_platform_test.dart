import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/host/native_host_connector.dart';
import 'package:starbridge_flutter/platform/host/windows_native_host_platform.dart';

void main() {
  late Directory directory;
  late File executable;
  late _FakeProcess process;
  late _FakeConnection connection;
  late WindowsNativeHostPlatformPort port;
  late int starts;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('host-connect-test-');
    executable = await File('${directory.path}/host.exe').create();
    process = _FakeProcess();
    connection = _FakeConnection();
    starts = 0;
    port = WindowsNativeHostPlatformPort(
      executablePath: executable.path,
      processStarter: (path, arguments) async {
        starts++;
        expect(path, executable.path);
        expect(arguments, ['--pipe-name=test-pipe', '--parent-pid=$pid']);
        return process;
      },
      connectionFactory: () => connection,
    );
  });

  tearDown(() async {
    await directory.delete(recursive: true);
  });

  test('cold start connects after 10 seconds without killing the host', () async {
    final starting = port.start(pipeName: 'test-pipe');
    // Let real file I/O finish before advancing the fake connection clock.
    await connection.started.future;
    expect(connection.timeout, const Duration(seconds: 45));

    fakeAsync((clock) {
      // Model the native timeout as well as a cold pipe becoming ready at 11 s.
      final timeout = Timer(connection.timeout!, () {
        connection.connected.completeError(
          const NativeHostConnectionException('host.pipe.connect_timeout'),
        );
      });
      Timer(const Duration(seconds: 11), () {
        timeout.cancel();
        connection.connected.complete();
      });
      clock.elapse(const Duration(seconds: 10));
      expect(connection.connected.isCompleted, isFalse);
      expect(process.kills, isEmpty);
      clock.elapse(const Duration(seconds: 1));
    });

    final lease = await starting;
    expect(lease.connection, same(connection));
    expect(starts, 1);
    expect(process.kills, isEmpty);
    expect(connection.closeCalls, 0);
    process.exited.complete(0);
    expect((await lease.terminated).exitCode, 0);
    await connection.close();
    expect(process.kills, isEmpty);
  }, skip: !Platform.isWindows);

  test(
    'early exit closes pending connect and consumes its late error',
    () async {
      final starting = port.start(pipeName: 'test-pipe');
      await connection.started.future;
      final watch = Stopwatch()..start();
      final failure = expectLater(
        starting,
        throwsA(
          isA<NativeHostConnectionException>()
              .having((error) => error.code, 'code', 'host.process_exited')
              .having((error) => error.detail, 'detail', '1'),
        ),
      );
      process.exited.complete(1);
      await failure.timeout(const Duration(seconds: 2));
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(connection.closeCalls, 1);
      expect(starts, 1);
      expect(process.kills, isEmpty);

      // Native cancellation can fail connect after start has already thrown.
      // The test runner reports any unhandled asynchronous error as a failure.
      connection.connected.completeError(
        const NativeHostConnectionException('host.pipe.connect_failed'),
      );
      await Future<void>.delayed(Duration.zero);
    },
    skip: !Platform.isWindows,
  );

  test('connect failure preserves close and process cleanup', () async {
    final starting = port.start(pipeName: 'test-pipe');
    await connection.started.future;
    const error = NativeHostConnectionException('host.pipe.connect_timeout');
    final failure = expectLater(starting, throwsA(same(error)));
    connection.connected.completeError(error);
    await failure;
    expect(connection.closeCalls, 1);
    expect(process.kills, [ProcessSignal.sigterm]);
    expect(starts, 1);
  }, skip: !Platform.isWindows);
}

class _FakeProcess implements Process {
  final exited = Completer<int>();
  final kills = <ProcessSignal>[];

  @override
  Future<int> get exitCode => exited.future;

  @override
  Stream<List<int>> get stdout => const Stream<List<int>>.empty();

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    kills.add(signal);
    if (!exited.isCompleted) {
      exited.complete(0);
    }
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnection implements WindowsNativeHostConnection {
  final started = Completer<void>();
  final connected = Completer<void>();
  final termination = Completer<NativeHostTermination>();
  Duration? timeout;
  int closeCalls = 0;

  @override
  Future<void> connect(String pipeName, Duration timeout) {
    expect(pipeName, 'test-pipe');
    this.timeout = timeout;
    started.complete();
    return connected.future;
  }

  @override
  Future<NativeHostTermination> get terminated => termination.future;

  @override
  Stream<BridgeEnvelope> get incoming => const Stream<BridgeEnvelope>.empty();

  @override
  Future<void> send(BridgeEnvelope envelope) async {}

  @override
  Future<void> close() async {
    closeCalls++;
    if (!termination.isCompleted) {
      termination.complete(
        const NativeHostTermination(code: 'host.connection_closed'),
      );
    }
  }
}
