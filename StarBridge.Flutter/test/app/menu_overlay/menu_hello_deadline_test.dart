import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_external_browser_preferences.dart';

const _channel = MethodChannel('test/menu-hello-deadline');

String _reply(int generation) => jsonEncode({
  'relay': 1,
  'generation': generation,
  'capabilities': <String>[],
});

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late MenuPageRelay relay;
  late List<Duration> sent;
  late Duration Function() elapsed;
  late Duration elapsedOffset;
  late FutureOr<String?> Function() hello;

  void snapshot(int opening, {int epoch = 1}) {
    relay.fromSnapshot(opening, true, {
      'pageRelay': true,
      'localToolsEpoch': epoch,
    });
  }

  Future<void> seconds(WidgetTester tester, int count) async {
    for (var second = 0; second < count; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  setUp(() {
    // binding.clock exists only inside a test body: start counting at the first read.
    DateTime? started;
    Duration since() {
      final now = binding.clock.now();
      return now.difference(started ??= now);
    }
    elapsedOffset = Duration.zero;
    elapsed = () => since() + elapsedOffset;
    relay = MenuPageRelay(_channel, greetingElapsed: elapsed);
    sent = [];
    hello = () => throw PlatformException(code: 'menu.closed');
    messenger.setMockMethodCallHandler(_channel, (call) async {
      final arguments = call.arguments as Map;
      if (arguments['action'] == 'exited') return null;
      if (arguments['action'] != 'hello') {
        throw StateError('unexpected ${arguments['action']}');
      }
      sent.add(elapsed());
      return hello();
    });
    snapshot(1);
  });

  tearDown(() {
    relay.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
  });

  testWidgets('browser-only ten-second reads stop within six minutes', (
    tester,
  ) async {
    final preferences = MenuRelayExternalBrowserPreferences(relay);
    for (var read = 0; read < 36; read++) {
      final result = preferences.readSaved();
      await tester.pump();
      await seconds(tester, 10);
      expect(await result, isNull);
    }
    expect(sent[1], const Duration(seconds: 1));
    final deadline = sent[1] + MenuPageRelay.retryLimit;
    expect(sent.where((time) => time >= deadline), isEmpty);
    expect(relay.greetingStopped, isTrue);
    expect(preferences.stopped, isTrue);
    final count = sent.length;
    await preferences.readSaved();
    await tester.pump();
    expect(sent, hasLength(count));

    // No greeting/holder survives the timed-out read. The explicit action
    // still restarts it, rather than requiring a page to hold the old Future.
    preferences.retry();
    await tester.pump();
    expect(relay.greetingStopped, isFalse);
    expect(sent, hasLength(count + 1));
    await seconds(tester, 1);
    final restarted = sent.last;
    await seconds(tester, 299);
    await tester.pump(const Duration(milliseconds: 999));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(elapsed() - restarted, MenuPageRelay.retryLimit);
    expect(relay.greetingStopped, isTrue);
  });

  testWidgets('last holder leaves at three minutes and rejoins its deadline', (
    tester,
  ) async {
    final firstHolder = Object(), secondHolder = Object();
    final previous = relay.connect(holder: firstHolder);
    await tester.pump();
    await seconds(tester, 181); // Three minutes after the first sent retry.
    await relay.releaseFor(firstHolder);
    expect(await previous, isNull);
    final current = relay.connect(holder: secondHolder);
    await tester.pump();
    await seconds(tester, 119);
    await tester.pump(const Duration(milliseconds: 999));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(elapsed(), const Duration(seconds: 301));
    expect(relay.greetingStopped, isTrue);
    final count = sent.length;
    await seconds(tester, 60);
    expect(sent, hasLength(count));
    await relay.releaseFor(secondHolder);
    expect(await current, isNull);
    expect(relay.greetingStopped, isTrue);
    // Rejoining after expiry must see stopped without sending even one hello.
    final rejoined = relay.connect(holder: secondHolder);
    await tester.pump();
    expect(relay.greetingStopped, isTrue);
    expect(sent, hasLength(count));
    await relay.releaseFor(secondHolder);
    expect(await rejoined, isNull);
  });

  testWidgets('idle expiry survives a cancelled give-up timer', (tester) async {
    final holder = Object();
    final waiting = relay.connect(holder: holder);
    await tester.pump();
    await seconds(tester, 181);
    await relay.releaseFor(holder);
    expect(await waiting, isNull);
    final count = sent.length;
    await seconds(tester, 180);
    final rejoined = relay.connect(holder: holder);
    await tester.pump();
    expect(relay.greetingStopped, isTrue);
    expect(sent, hasLength(count));
    await relay.releaseFor(holder);
    expect(await rejoined, isNull);
  });

  testWidgets('expired monotonic deadline rejects reply before timer runs', (
    tester,
  ) async {
    var settled = false;
    unawaited(relay.connect().then((_) => settled = true));
    await tester.pump();
    await seconds(tester, 1);
    // Put a fresh hello in flight well before the give-up timer. Advance only
    // the injected monotonic clock, leaving the timer queue at fake time 1s.
    final held = Completer<String>();
    hello = () => held.future;
    await seconds(tester, 2);
    final count = sent.length;
    elapsedOffset = const Duration(seconds: 299);
    held.complete(_reply(1));
    await tester.pump();
    expect(relay.greetingStopped, isTrue);
    expect(settled, isFalse);
    expect(relay.greetingProblem, 'noAnswer');
    await seconds(tester, 360);
    expect(sent, hasLength(count));
    expect(settled, isFalse);
  });

  testWidgets('expired monotonic deadline prevents a queued retry send', (
    tester,
  ) async {
    unawaited(relay.connect());
    await tester.pump();
    await seconds(tester, 1);
    final count = sent.length;
    elapsedOffset = const Duration(minutes: 5);
    // The retry at 3s runs before the give-up timer queued at 301s.
    await seconds(tester, 2);
    expect(sent, hasLength(count));
    expect(relay.greetingStopped, isTrue);
  });

  testWidgets('wallpaper wait falls back and releases its sole holder', (
    tester,
  ) async {
    final wallpaper = relay.readOwnerWallpaper('w54');
    // Observe the same greeting without adding a holder. It only settles if
    // wallpaper's finally releases the last holder and drops the greeting.
    var released = false;
    unawaited(relay.connect().then((session) {
      released = session == null;
    }));
    await tester.pump();
    await seconds(tester, 300);
    expect(released, isFalse);
    await seconds(tester, 1);
    expect((await wallpaper).state, 'unknown');
    expect(released, isTrue);
    expect(relay.greetingStopped, isTrue);
    final count = sent.length;
    expect((await relay.readOwnerWallpaper('w54')).state, 'unknown');
    await seconds(tester, 60);
    expect(sent, hasLength(count));
  });

  testWidgets('a stopped greeting held by a page answers wallpaper at once', (
    tester,
  ) async {
    // Another page keeps the stopped greeting pending (12-05 review P2).
    unawaited(relay.connect(holder: Object()));
    await tester.pump();
    await seconds(tester, 301);
    expect(relay.greetingStopped, isTrue);
    for (var i = 0; i < 3; i++) {
      String? state;
      unawaited(relay.readOwnerWallpaper('w54').then((s) => state = s.state));
      await tester.pump();
      expect(state, 'unknown');
    }
  });

  testWidgets('new session generation restarts an already stopped greeting', (
    tester,
  ) async {
    hello = () => _reply(1);
    final session = (await relay.connect())!;
    hello = () => throw PlatformException(code: 'menu.closed');
    unawaited(relay.connect());
    await tester.pump();
    await seconds(tester, 301);
    expect(relay.greetingStopped, isTrue);
    final count = sent.length;
    session.advanceGeneration(2);
    await tester.pump();
    expect(relay.greetingStopped, isFalse);
    expect(sent, hasLength(count + 1));
    await seconds(tester, 300);
    await tester.pump(const Duration(milliseconds: 999));
    expect(relay.greetingStopped, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(relay.greetingStopped, isTrue);
  });

  testWidgets('wallpaper stop subscription survives a generation change', (
    tester,
  ) async {
    hello = () => _reply(1);
    final session = (await relay.connect())!;
    hello = () => throw PlatformException(code: 'menu.closed');
    final wallpaper = relay.readOwnerWallpaper('w54');
    await tester.pump();
    await seconds(tester, 180);
    session.advanceGeneration(2);
    await tester.pump();
    await seconds(tester, 300);
    expect(relay.greetingStopped, isFalse);
    await seconds(tester, 1);
    expect((await wallpaper).state, 'unknown');
    expect(relay.greetingStopped, isTrue);
  });

  testWidgets('a successful retry does not show stopped on a connected page', (
    tester,
  ) async {
    final connected = relay.connect();
    await tester.pump();
    hello = () => _reply(1);
    await seconds(tester, 1);
    expect(await connected, isNotNull);
    final count = sent.length;
    await seconds(tester, 360);
    expect(relay.greetingStopped, isFalse);
    expect(relay.greetingProblem, isNull);
    expect(sent, hasLength(count));
  });

  testWidgets('a recovered retry leaves no stale deadline for a later action', (
    tester,
  ) async {
    // Laptop review P2: retry succeeds, the menu stays open past the old 5
    // minutes, the session is released, then a setting change connects again.
    final connected = relay.connect();
    await tester.pump();
    hello = () => _reply(1);
    await seconds(tester, 1);
    expect(await connected, isNotNull);
    unawaited(relay.release());
    await tester.pump();
    await seconds(tester, 360);
    final count = sent.length;
    final again = relay.connect();
    await tester.pump();
    expect(sent, hasLength(count + 1));
    expect(await again, isNotNull);
    expect(relay.greetingStopped, isFalse);
  });

  testWidgets('a generation learned from hello needs no additional hello', (
    tester,
  ) async {
    hello = () => _reply(1);
    final session = (await relay.connect())!;
    hello = () => _reply(2);
    final connected = relay.connect();
    await tester.pump();
    expect(identical(await connected, session), isTrue);
    expect(session.activeGeneration, 2);
    expect(sent, hasLength(2));
  });

  testWidgets('new opening and native epoch each grant a fresh deadline', (
    tester,
  ) async {
    unawaited(relay.connect());
    await tester.pump();
    await seconds(tester, 301);
    expect(relay.greetingStopped, isTrue);
    for (final (opening, epoch) in [(2, 1), (2, 2)]) {
      snapshot(opening, epoch: epoch);
      final count = sent.length;
      unawaited(relay.connect());
      await tester.pump();
      expect(relay.greetingStopped, isFalse);
      expect(sent, hasLength(count + 1));
      await seconds(tester, 300);
      expect(relay.greetingStopped, isFalse);
      await seconds(tester, 1);
      expect(relay.greetingStopped, isTrue);
    }
  });
}
