import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';

void main() {
  test(
    'transport retirement is discarded before a replacement snapshot',
    () async {
      final guard = WindowGeneration();
      for (final code in ['window.stale', 'window.closed']) {
        await expectLater(
          guard.guarded(() => Future<int>.error(PlatformException(code: code))),
          throwsA(isA<WindowStaleResult>()),
        );
      }
    },
  );
  test(
    'coalesced generation transitions reissue only in the latest one',
    () async {
      final guard = WindowGeneration();
      final reply = Completer<int>();
      final signals = <(int, int)>[];
      final old = expectLater(
        guard.guarded(
          () => reply.future,
          key: 'read',
          reissue: () => signals.add(guard.stamp),
        ),
        throwsA(isA<WindowStaleResult>()),
      );
      guard.update(opening: 1, state: 'recovering');
      guard.update(opening: 2, state: 'signedIn');
      await Future<void>.delayed(Duration.zero);
      reply.complete(1);
      await old;
      expect(signals, [guard.stamp]);
    },
  );

  for (final changeAccount in [false, true]) {
    test('drops late success and failure: account=$changeAccount', () async {
      for (final failure in [false, true]) {
        final guard = WindowGeneration();
        guard.update(opening: 1, state: 'signedIn', scope: 'one');
        final reply = Completer<int>();
        final result = guard.guarded(() => reply.future);
        final expectation = expectLater(
          result,
          throwsA(isA<WindowStaleResult>()),
        );
        guard.update(
          opening: changeAccount ? 1 : 2,
          state: changeAccount ? 'signedOut' : 'signedIn',
          scope: 'one',
        );
        if (failure) {
          reply.completeError(StateError('old identity'));
        } else {
          reply.complete(42);
        }
        await expectation;
      }
    });
  }
  test(
    'one reissue per key and generation, including multiple old results',
    () async {
      final guard = WindowGeneration();
      final replies = [Completer<int>(), Completer<int>()];
      var reissues = 0;
      final results = [
        for (final reply in replies)
          expectLater(
            guard.guarded(
              () => reply.future,
              key: 'read',
              reissue: () => reissues++,
            ),
            throwsA(isA<WindowStaleResult>()),
          ),
      ];
      guard.update(opening: 1);
      await Future<void>.delayed(Duration.zero);
      guard.reissueOnce('read', () => reissues++);
      for (final reply in replies) {
        reply.complete(1);
      }
      await Future.wait(results);
      expect(reissues, 1);
    },
  );
  test('a reissued request never reissues itself in a loop', () async {
    final guard = WindowGeneration();
    final first = Completer<int>(), second = Completer<int>();
    var reissues = 0;
    Future<void>? retry;
    void reissue() {
      reissues++;
      retry = expectLater(
        guard.guarded(() => second.future, key: 'read', reissue: reissue),
        throwsA(isA<WindowStaleResult>()),
      );
    }

    final original = expectLater(
      guard.guarded(() => first.future, key: 'read', reissue: reissue),
      throwsA(isA<WindowStaleResult>()),
    );
    guard.update(opening: 1);
    await Future<void>.delayed(Duration.zero);
    guard.update(opening: 2);
    first.complete(1);
    second.complete(2);
    await original;
    await retry;
    expect(reissues, 1);
  });
  test('current results and errors retain their values', () async {
    final guard = WindowGeneration();
    expect(await guard.guarded(() async => 7), 7);
    await expectLater(
      guard.guarded(() => Future<int>.error(StateError('current'))),
      throwsStateError,
    );
  });
  test('close discards a result and disables recovery', () async {
    final guard = WindowGeneration();
    final reply = Completer<int>();
    var signals = 0;
    final result = expectLater(
      guard.guarded(() => reply.future, key: 'read', reissue: () => signals++),
      throwsA(isA<WindowStaleResult>()),
    );
    guard.close();
    reply.complete(1);
    await result;
    expect(signals, 0);
  });
}
