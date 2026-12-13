import 'package:flutter_test/flutter_test.dart';

/// Uses each page test's existing in-memory Host and real page relay.
final class MenuRetryPageCase {
  MenuRetryPageCase({
    required this.reads,
    required this.pending,
    required this.failed,
    required this.recovered,
    required this.clearFailure,
    required this.hide,
    required this.show,
    required this.dispose,
  });
  final int Function() reads;
  final bool Function() pending, failed, recovered;
  final void Function() clearFailure, hide, show;
  final Future<void> Function() dispose;
}

void menuRetryPageCases(
  String page, {
  required Future<MenuRetryPageCase> Function(WidgetTester) mount,
  required Future<void> Function(WidgetTester, Duration) pump,
}) {
  testWidgets('$page first transient read recovers after first backoff', (
    tester,
  ) async {
    final c = await mount(tester);
    try {
      expect(c.failed(), isTrue);
      expect(c.pending(), isTrue);
      c.clearFailure();
      final before = c.reads();
      await pump(tester, const Duration(seconds: 2));
      expect(c.reads(), greaterThan(before));
      expect(c.recovered(), isTrue);
      expect(c.pending(), isFalse);
    } finally {
      await c.dispose();
    }
  });

  testWidgets('$page hidden has no retry timer and reopening resets to 2s', (
    tester,
  ) async {
    final c = await mount(tester);
    try {
      expect(c.failed(), isTrue);
      // First failure retried once: the next step would normally be 4s.
      await pump(tester, const Duration(seconds: 2));
      c.hide();
      await pump(tester, const Duration(milliseconds: 100));
      expect(c.pending(), isFalse);
      final hiddenReads = c.reads();
      await pump(tester, const Duration(seconds: 95));
      expect(c.reads(), hiddenReads);
      expect(c.pending(), isFalse);
      c.show();
      // Reopening may reread immediately; leave that read failing, then verify
      // that recovery's next automatic attempt uses the first backoff again.
      await pump(tester, const Duration(milliseconds: 500));
      expect(c.failed(), isTrue);
      expect(c.pending(), isTrue);
      c.clearFailure();
      final shownReads = c.reads();
      await pump(tester, const Duration(seconds: 1));
      expect(c.reads(), shownReads);
      await pump(tester, const Duration(seconds: 1));
      expect(c.reads(), greaterThan(shownReads));
      expect(c.recovered(), isTrue);
    } finally {
      await c.dispose();
    }
  });
}
