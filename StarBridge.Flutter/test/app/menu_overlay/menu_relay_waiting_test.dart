import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/menu_relay_retry_strings.dart';
import 'package:starbridge_flutter/app/localization/overlay_settings_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_loading.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_waiting.dart';

const _channel = MethodChannel('test/menu-relay-waiting');
const _retryKey = Key('menu-relay-retry');

// Localization and theme harness from menu_marketplace_page_test.dart:25-40.
Widget _app(MenuPageRelay relay) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildMenuOverlayTheme(const Locale('zh', 'CN')),
  home: Center(
    child: ListenableBuilder(
      listenable: relay,
      builder: (context, _) => MenuRelayWaiting(relay: relay),
    ),
  ),
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late MenuPageRelay relay;
  late List<int> openings;

  // Keep the real relay and channel setup used by menu_hello_reconnect_test.
  void snapshot(int opening, {bool wanted = true, int epoch = 1}) {
    relay.fromSnapshot(opening, wanted, {
      'pageRelay': true,
      'localToolsEpoch': epoch,
    });
  }

  void handleHello(FutureOr<String?> Function(int opening) hello) {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      // No expect() here: this handler can run inside a retry timer's pump.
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
    handleHello((_) => throw PlatformException(code: 'menu.closed'));
  });

  tearDown(() {
    relay.dispose();
    messenger.setMockMethodCallHandler(_channel, null);
  });

  Future<void> startWaiting(WidgetTester tester) async {
    snapshot(1);
    unawaited(relay.connect());
    await tester.pumpWidget(_app(relay));
    await tester.pump();
    expect(openings, [1]);
  }

  Future<void> stopRetrying(WidgetTester tester) async {
    await startWaiting(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(openings, [1, 1]);
    // Advance the full limit past the first retry, including a rebuild after
    // the deadline timer notifies the ListenableBuilder.
    await tester.pump(MenuPageRelay.retryLimit);
    await tester.pump();
    expect(relay.greetingStopped, isTrue);
  }

  Future<void> hide(WidgetTester tester) async {
    snapshot(1, wanted: false);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }

  testWidgets('retrying shows the simplified Chinese no-answer notice', (
    tester,
  ) async {
    await startWaiting(tester);

    expect(find.byType(MenuLoading), findsOneWidget);
    expect(
      find.text(overlaySettingsZhCn['menu.overlay.relay.noAnswer']!),
      findsOneWidget,
    );
    expect(find.byKey(_retryKey), findsNothing);

    await hide(tester);
  });

  testWidgets(
    'the retry limit replaces loading with a notice and retry button',
    (tester) async {
      await stopRetrying(tester);

      expect(find.byType(MenuLoading), findsNothing);
      expect(
        find.text(menuRelayRetryZhCn['menu.overlay.relay.stopped.noAnswer']!),
        findsOneWidget,
      );
      expect(find.byKey(_retryKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(_retryKey),
          matching: find.text(menuRelayRetryZhCn['menu.overlay.relay.retry']!),
        ),
        findsOneWidget,
      );

      await hide(tester);
    },
  );

  testWidgets('tapping retry immediately greets again and restores loading', (
    tester,
  ) async {
    await stopRetrying(tester);
    final beforeRetry = openings.length;

    await tester.tap(find.byKey(_retryKey));
    // A zero-duration pump delivers the channel call without advancing to an
    // automatic retry, so this extra hello must come from the button.
    await tester.pump();
    expect(openings, hasLength(beforeRetry + 1));
    expect(openings.last, 1);
    expect(relay.greetingStopped, isFalse);
    expect(find.byType(MenuLoading), findsOneWidget);
    expect(find.byKey(_retryKey), findsNothing);

    await hide(tester);
  });

  test('stopped-retry copy exists in all three product string maps', () {
    const maps = {
      'zh-Hans': menuRelayRetryZhCn,
      'zh-Hant': menuRelayRetryZhTw,
      'en': menuRelayRetryEn,
    };
    const keys = [
      'menu.overlay.relay.stopped.clientStarting',
      'menu.overlay.relay.stopped.refused',
      'menu.overlay.relay.stopped.noAnswer',
      'menu.overlay.relay.retry',
    ];
    for (final entry in maps.entries) {
      for (final key in keys) {
        expect(entry.value, contains(key), reason: '${entry.key}: $key');
        expect(entry.value[key], isNotEmpty, reason: '${entry.key}: $key');
      }
    }
  });
}
