import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';

const _channel = MethodChannel('test/menu-hello-reconnect');

String _reply(int generation) => jsonEncode({
  'relay': 1,
  'generation': generation,
  'capabilities': <String>[],
});

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late MenuPageRelay relay;
  late List<int> openings;

  void snapshot(int opening, {bool wanted = true, int epoch = 1}) {
    relay.fromSnapshot(opening, wanted, {
      'pageRelay': true,
      'localToolsEpoch': epoch,
    });
  }

  void handleHello(FutureOr<String?> Function(int opening) hello) {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      // no expect() here: the handler can run inside tester.pump (a retry timer), where expect() is a guarded-call conflict
      if (call.method != 'bridgeRelay') {
        throw StateError('unexpected ${call.method}');
      }
      final arguments = call.arguments as Map;
      if (arguments['action'] == 'exited') return null;
      if (arguments['action'] != 'hello') {
        throw StateError('unexpected ${arguments['action']}');
      }
      final opening = arguments['opening'] as int;
      openings.add(opening);
      return hello(opening);
    });
  }

  setUp(() {
    // binding.clock exists only inside a test body: start counting at the first read.
    DateTime? started;
    Duration since() {
      final now = binding.clock.now();
      return now.difference(started ??= now);
    }
    relay = MenuPageRelay(
      _channel,
      greetingElapsed: () => since(),
    );
    openings = [];
  });

  tearDown(() {
    relay.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
  });

  testWidgets('hiding cancels the retry and settles the waiting greeting', (
    tester,
  ) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    final waiting = relay.connect();
    await tester.pump();
    expect(openings, [1]);
    // the retry really is scheduled before the menu folds
    await tester.pump(const Duration(seconds: 1));
    expect(openings, [1, 1]);

    snapshot(1, wanted: false);
    await tester.pump();
    expect(await waiting, isNull);
    await tester.pump(const Duration(seconds: 60));
    expect(openings, [1, 1]);
    // Leave fake time before the retry would run. The binding checks for
    // outstanding timers at the end of the widget test.
  });

  testWidgets('a replacement opening cancels a scheduled retry', (
    tester,
  ) async {
    handleHello((opening) {
      if (opening == 1) throw PlatformException(code: 'menu.closed');
      return _reply(2);
    });
    snapshot(1);
    final previous = relay.connect();
    await tester.pump();

    snapshot(2);
    final current = relay.connect();
    await tester.pump();
    expect(await previous, isNull);
    expect((await current)?.activeGeneration, 2);
    expect(openings, [1, 2]);
  });

  testWidgets('a late retry reply cannot replace the new opening session', (
    tester,
  ) async {
    final oldReply = Completer<String>();
    handleHello((opening) {
      if (opening == 2) return _reply(2);
      if (openings.length == 1) throw PlatformException(code: 'menu.closed');
      return oldReply.future;
    });
    snapshot(1);
    final previous = relay.connect();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(openings, [1, 1]);

    snapshot(2);
    final current = relay.connect();
    await tester.pump();
    expect(await previous, isNull);
    final session = (await current)!;
    oldReply.complete(_reply(3));
    await tester.pump();
    expect(session.activeGeneration, 2);
    expect(openings, [1, 1, 2]);
  });

  testWidgets('a native tools epoch change cancels the current retry', (
    tester,
  ) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    final waiting = relay.connect();
    await tester.pump();
    snapshot(1, epoch: 2);
    await tester.pump();
    expect(await waiting, isNull);
    expect(openings, [1]);
  });

  testWidgets(
    'a tools epoch change during an in-flight hello discards its reply',
    (tester) async {
      final held = Completer<String>();
      handleHello((_) => held.future);
      snapshot(1);
      final waiting = relay.connect();
      await tester.pump();
      expect(openings, [1]);
      snapshot(1, epoch: 2);
      await tester.pump();
      expect(await waiting, isNull);
      held.complete(_reply(1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(openings, [1]);
    },
  );

  testWidgets('a generation change while a second greeting waits restarts it', (
    tester,
  ) async {
    final replies = <Completer<String>>[];
    handleHello((_) {
      if (openings.length == 1) return _reply(1);
      final held = Completer<String>();
      replies.add(held);
      return held.future;
    });
    snapshot(1);
    final first = (await relay.connect())!;
    final second = relay.connect();
    await tester.pump();
    expect(openings, [1, 1]);
    // an account change on the shared session: the waiting greeting goes again instead of failing
    first.advanceGeneration(2);
    await tester.pump();
    expect(openings, [1, 1, 1]);
    replies[0].complete(_reply(2)); // the stale reply is ignored
    await tester.pump();
    replies[1].complete(_reply(2));
    await tester.pump();
    expect(identical(await second, first), isTrue);
  });

  // 12-03 feedback 15: these used to end the greeting for good ("reopen the
  // menu"). They now retry with back-off and say why meanwhile.
  testWidgets('another platform error retries and says the client refused', (
    tester,
  ) async {
    handleHello((_) => throw PlatformException(code: 'menu.invalidRelay'));
    snapshot(1);
    var settled = false;
    unawaited(relay.connect().then((_) => settled = true));
    await tester.pump();
    expect(relay.greetingProblem, 'refused');
    await tester.pump(const Duration(seconds: 1));
    expect(openings, [1, 1]);
    handleHello((_) => _reply(1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(settled, isTrue);
    expect(relay.greetingProblem, isNull);
  });

  testWidgets('a missing plugin or empty reply retries with a reason', (
    tester,
  ) async {
    handleHello((_) => throw MissingPluginException());
    snapshot(1);
    unawaited(relay.connect());
    await tester.pump();
    expect(relay.greetingProblem, 'clientStarting');

    handleHello((_) => null);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(relay.greetingProblem, 'refused');
    expect(openings, [1, 1]);
    handleHello((_) => _reply(1));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(relay.greetingProblem, isNull);
  });

  testWidgets('a reply without a generation fails even with a cached session', (
    tester,
  ) async {
    // 12-03 review: ??= skipped the check when a session was cached.
    handleHello((_) => _reply(1));
    snapshot(1);
    expect(await relay.connect(), isNotNull);
    handleHello((_) => jsonEncode({'relay': 1, 'capabilities': <String>[]}));
    snapshot(2);
    final reopened = relay.connect();
    final failed = expectLater(reopened, throwsFormatException);
    await tester.pump();
    await failed;
  });

  testWidgets('retry delays double up to thirty seconds', (tester) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    final waiting = relay.connect();
    await tester.pump();
    var count = 1;
    for (final seconds in [1, 2, 4, 8, 16, 30, 30]) {
      await tester.pump(Duration(milliseconds: seconds * 1000 - 1));
      expect(openings, hasLength(count));
      await tester.pump(const Duration(milliseconds: 1));
      expect(openings, hasLength(++count));
    }

    snapshot(1, wanted: false);
    await tester.pump();
    expect(await waiting, isNull);
  });

  testWidgets('a timed-out attempt cannot answer during its retry', (
    tester,
  ) async {
    final first = Completer<String>(), second = Completer<String>();
    handleHello((_) => (openings.length == 1 ? first : second).future);
    snapshot(1);
    final waiting = relay.connect();
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(openings, [1]);
    await tester.pump(const Duration(seconds: 1));
    expect(openings, [1, 1]);

    first.complete(_reply(3));
    second.complete(_reply(2));
    await tester.pump();
    expect((await waiting)?.activeGeneration, 2);
  });

  testWidgets('retries stop five minutes after the first retry', (
    tester,
  ) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    var settled = false;
    unawaited(relay.connect().then((_) => settled = true));
    await tester.pump();
    expect(openings, [1]);
    // Flush each failed call before advancing to the next retry. A single
    // large pump would defer its async failure until the end of that pump.
    for (var second = 0; second < 269; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final beforeLastRetry = openings.length;
    for (var second = 0; second < 30; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(openings.length, greaterThan(beforeLastRetry));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(relay.greetingStopped, isTrue);
    expect(relay.greetingProblem, 'noAnswer');
    expect(settled, isFalse);
    final stoppedCalls = openings.length;
    await tester.pump(const Duration(minutes: 10));
    expect(openings, hasLength(stoppedCalls));
    expect(relay.greetingProblem, 'noAnswer');
    expect(settled, isFalse);
  });

  testWidgets('the limit counts from the first retry, not the first hello', (
    tester,
  ) async {
    final first = Completer<String>();
    handleHello((_) {
      if (openings.length == 1) return first.future;
      throw PlatformException(code: 'menu.closed');
    });
    snapshot(1);
    unawaited(relay.connect());
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(openings, [1]);
    expect(relay.greetingProblem, 'noAnswer');
    for (var second = 0; second < 295; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    // First automatic retry was sent at 6s, not scheduled at 5s.
    expect(openings.length, greaterThan(1));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(milliseconds: 5999));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(relay.greetingStopped, isTrue);
    expect(relay.greetingProblem, 'noAnswer');
  });

  testWidgets('a late reply after stopping is ignored', (tester) async {
    final timedOut = Completer<String>();
    handleHello((_) {
      // Five timed-out attempts shift the final attempt to 296s, so the
      // overall limit and that attempt's own deadline are both at 301s.
      if (openings.length > 1 && openings.length <= 6) {
        return timedOut.future;
      }
      throw PlatformException(code: 'menu.closed');
    });
    snapshot(1);
    var settled = false;
    unawaited(relay.connect().then((_) => settled = true));
    await tester.pump();
    for (var second = 0; second < 295; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    // Hold the final call across the overall limit while it is in flight.
    final held = Completer<String>();
    handleHello((_) => held.future);
    final beforeHeld = openings.length;
    await tester.pump(const Duration(seconds: 1));
    expect(openings, hasLength(beforeHeld + 1));
    await tester.pump(const Duration(seconds: 5));
    expect(relay.greetingStopped, isTrue);
    expect(settled, isFalse);
    final stoppedCalls = openings.length;
    held.complete(_reply(1));
    await tester.pump();
    expect(relay.greetingStopped, isTrue);
    expect(relay.greetingProblem, 'noAnswer');
    expect(settled, isFalse);
    await tester.pump(const Duration(minutes: 10));
    expect(openings, hasLength(stoppedCalls));
    expect(settled, isFalse);
  });

  testWidgets('try again restarts the attempts and the clock', (tester) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    final waiting = relay.connect();
    var settled = false;
    unawaited(waiting.then((_) => settled = true));
    await tester.pump();
    for (var second = 0; second < 301; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.greetingStopped, isTrue);
    expect(settled, isFalse);
    final stoppedCalls = openings.length;
    relay.retryGreeting();
    expect(relay.greetingStopped, isFalse);
    await tester.pump();
    expect(openings, hasLength(stoppedCalls + 1));
    expect(relay.greetingProblem, 'noAnswer');
    await tester.pump(const Duration(milliseconds: 999));
    expect(openings, hasLength(stoppedCalls + 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(openings, hasLength(stoppedCalls + 2));
    for (var second = 0; second < 298; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.greetingStopped, isFalse);
    expect(settled, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(relay.greetingStopped, isTrue);
    expect(settled, isFalse);

    handleHello((_) => _reply(1));
    final beforeSuccess = openings.length;
    relay.retryGreeting();
    await tester.pump();
    final session = await waiting;
    expect(session, isNotNull);
    expect(session?.activeGeneration, 1);
    expect(settled, isTrue);
    expect(relay.greetingStopped, isFalse);
    expect(relay.greetingProblem, isNull);
    expect(openings, hasLength(beforeSuccess + 1));
    await tester.pump(const Duration(minutes: 10));
    expect(openings, hasLength(beforeSuccess + 1));
  });

  testWidgets('a generation change while retrying resets the clock', (
    tester,
  ) async {
    handleHello((_) {
      if (openings.length == 1) return _reply(1);
      throw PlatformException(code: 'menu.closed');
    });
    snapshot(1);
    final first = (await relay.connect())!;
    final second = relay.connect();
    var settled = false;
    unawaited(second.then((_) => settled = true));
    await tester.pump();
    for (var second = 0; second < 240; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.greetingStopped, isFalse);
    final beforeGenerationChange = openings.length;
    first.advanceGeneration(2);
    await tester.pump();
    expect(openings, hasLength(beforeGenerationChange + 1));
    await tester.pump(const Duration(seconds: 1));
    expect(openings, hasLength(beforeGenerationChange + 2));
    for (var second = 0; second < 239; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    // Eight minutes overall: the old five-minute limit must be cancelled.
    expect(relay.greetingStopped, isFalse);
    expect(settled, isFalse);
    for (var second = 0; second < 59; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(seconds: 2));
    expect(relay.greetingStopped, isTrue);
    expect(relay.greetingProblem, 'noAnswer');
    expect(settled, isFalse);
    final stoppedCalls = openings.length;
    await tester.pump(const Duration(minutes: 10));
    expect(openings, hasLength(stoppedCalls));
  });

  testWidgets('hiding a stopped greeting leaves no timers', (tester) async {
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
    snapshot(1);
    final waiting = relay.connect();
    await tester.pump();
    for (var second = 0; second < 301; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(relay.greetingStopped, isTrue);
    expect(relay.greetingProblem, 'noAnswer');
    final stoppedCalls = openings.length;
    snapshot(1, wanted: false);
    await tester.pump();
    expect(await waiting, isNull);
    expect(relay.greetingProblem, isNull);
    await tester.pump(const Duration(minutes: 10));
    expect(openings, hasLength(stoppedCalls));
  });
}
