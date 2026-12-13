import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_compact_controls.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_locale.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_external_browser_preferences.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_external_browser_mode_field.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';

import '../../features/friends/social_layout_test.dart' show app;

const _modeKey = ValueKey('menu-browser-open-mode');
const _reasonKey = ValueKey('menu-browser-open-mode-reason');
const _retryKey = ValueKey('menu-browser-open-mode-retry');
const _oldReason = '暂时读不到这项设置，稍后再试';
const _defaults = <String, Object?>{
  'schemaVersion': 1,
  'mode': 'unset',
  'fallbackNoticeShown': false,
  'bounds': null,
};

String _zh(String key) =>
    AppStrings.resolve(const Locale('zh', 'CN')).text(key);
String _setting(String key) => _zh('menu.overlay.externalBrowser.$key');

enum _HostReply { defaults, refused, invalid, silent }

// Adapted from menu_external_browser_relay_e2e_test.dart:22-53, 62-119.
// Both engines and the Host are local fakes; no platform or network call escapes.
final class _RelayHost {
  _RelayHost(WidgetTester tester, {this.refuseHello = false, this.helloGate})
    : messenger = tester.binding.defaultBinaryMessenger {
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {
        'applicationPreferences.menu.externalBrowser',
      });
    primary = MenuBridgeRelay(
      session,
      mode: () => null,
      channel: primaryChannel,
    );
    hostWork = pair.host.incoming.listen((request) {
      seen.add(request);
      if (request.name != 'applicationPreferences.menu.externalBrowser.get' ||
          reply == _HostReply.silent) {
        return;
      }
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            payload: reply == _HostReply.invalid
                ? const {
                    'schemaVersion': 1,
                    'mode': 'unset',
                    'fallbackNoticeShown': false,
                  }
                : _defaults,
            status: reply == _HostReply.refused ? 'error' : 'ok',
            error: reply == _HostReply.refused
                ? const BridgeErrorBody(
                    code: 'test.read_refused',
                    message: 'test.read_refused',
                    retryable: false,
                  )
                : null,
          ),
        ),
      );
    });
    messenger.setMockMethodCallHandler(primaryChannel, (_) async => null);
    messenger.setMockMethodCallHandler(menuChannel, (call) async {
      expect(call.method, 'bridgeRelay');
      final args = call.arguments as Map;
      if (args['action'] == 'hello') {
        hellos++;
        if (helloGate != null) await helloGate;
        if (refuseHello) throw PlatformException(code: 'x');
      }
      final answer = await primary.handle(
        args,
        opening: 1,
        isCurrent: () => true,
      );
      return answer is String ? answer : jsonEncode(answer);
    });
    final started = tester.binding.clock.now();
    page = MenuPageRelay(
      menuChannel,
      greetingElapsed: () => tester.binding.clock.now().difference(started),
    )
      ..update(opening: 1, wanted: true, enabled: true);
    port = MenuRelayExternalBrowserPreferences(page);
    // A real page keeps the greeting alive between settings reads. Without
    // this holder, releaseFor() correctly drops the last reader's greeting.
    unawaited(page.connect(holder: holder));
    addTearDown(dispose);
  }

  static const menuChannel = MethodChannel('starbridge/menu-surface');
  static const primaryChannel = MethodChannel('test/browser-reason-primary');
  final TestDefaultBinaryMessenger messenger;
  final pair = InMemoryBridgeConnection.createPair();
  final holder = Object();
  final seen = <BridgeEnvelope>[];
  late final BridgeClientSession session;
  late final MenuBridgeRelay primary;
  late final StreamSubscription<BridgeEnvelope> hostWork;
  late final MenuPageRelay page;
  late final MenuRelayExternalBrowserPreferences port;
  bool refuseHello;
  final Future<void>? helloGate;
  int hellos = 0;
  _HostReply reply = _HostReply.defaults;
  bool _disposed = false;

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    page.dispose();
    primary.dispose();
    await session.close();
    await hostWork.cancel();
    await pair.host.close();
    messenger.setMockMethodCallHandler(menuChannel, null);
    messenger.setMockMethodCallHandler(primaryChannel, null);
  }
}

// Reuses the retry test's app(MenuExternalBrowserModeField(...)) setup.
// Mirror _OpenModeRow's builder in menu_browser_settings_section.dart,
// exercising the real field, segments, captions and retry action together.
Widget _row(MenuRelayExternalBrowserPreferences port) => app(
  MenuExternalBrowserModeField(
    port: port,
    builder: (context, value, onChanged, reason, retry) {
      String text(String key) =>
          menuText(context, 'menu.overlay.externalBrowser.$key');
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BridgeCaption(text('settingLabel')),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: MenuCompactSegments<MenuExternalBrowserMode>(
              key: _modeKey,
              label: text('settingLabel'),
              value: value,
              options: [
                (MenuExternalBrowserMode.unset, text('settingAsk')),
                (MenuExternalBrowserMode.builtin, text('choiceBuiltin')),
                (MenuExternalBrowserMode.external, text('choiceExternal')),
              ],
              onChanged: onChanged,
            ),
          ),
          if (reason != null) BridgeCaption(reason, key: _reasonKey),
          if (retry != null)
            BridgeMenuAction(
              key: _retryKey,
              label: menuText(context, 'menu.overlay.relay.retry'),
              onPressed: retry,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(menuText(context, 'menu.overlay.relay.retry')),
            ),
        ],
      );
    },
  ),
);

Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

MenuCompactSegments<MenuExternalBrowserMode> _segments(WidgetTester tester) =>
    tester.widget<MenuCompactSegments<MenuExternalBrowserMode>>(
      find.byKey(_modeKey),
    );

void _expectReason(WidgetTester tester, String text) {
  expect(find.byKey(_reasonKey), findsOneWidget);
  expect(
    find.descendant(of: find.byKey(_reasonKey), matching: find.text(text)),
    findsOneWidget,
  );
  expect(find.text(_oldReason), findsNothing);
}

void _expectGrey(WidgetTester tester) {
  expect(_segments(tester).onChanged, isNull);
  final texts = tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(_modeKey), matching: find.byType(Text)),
      )
      .toList();
  expect(texts.map((text) => text.data), [
    _setting('settingAsk'),
    _setting('choiceBuiltin'),
    _setting('choiceExternal'),
  ]);
  for (final text in texts) {
    expect(text.style?.color, isNotNull);
    expect(text.style!.color!.a, closeTo(.45, .01), reason: text.data);
  }
}

void main() {
  testWidgets('a stopped relay fails the read at once', (tester) async {
    final host = _RelayHost(tester, refuseHello: true);
    await _flush(tester);
    await tester.pump(MenuPageRelay.retryLimit + const Duration(seconds: 1));
    await _flush(tester);
    expect(host.page.greetingStopped, isTrue);

    var completed = false;
    MenuExternalBrowserPreferences? result;
    final read = host.port.readSaved().then((value) {
      result = value;
      completed = true;
    });
    await tester.pump(const Duration(milliseconds: 999));
    expect(completed, isTrue, reason: 'must not wait the 10 s connectTimeout');
    await read;
    expect(result, isNull);
    expect(host.port.problem, 'refused');
  });

  testWidgets(
    'the in-game row names the relay reason and offers retry once stopped',
    (tester) async {
      final host = _RelayHost(tester, refuseHello: true);
      await tester.pumpWidget(_row(host.port));
      await _flush(tester);
      await tester.pump(host.port.connectTimeout);
      await _flush(tester);
      expect(host.page.greetingStopped, isFalse);
      _expectReason(tester, _zh('menu.overlay.relay.refused'));
      expect(find.byKey(_retryKey), findsNothing);

      // Past the 5-minute stop (read retries fire on the way).
      for (var i = 0; i < 11; i++) {
        await tester.pump(const Duration(seconds: 30));
      }
      await _flush(tester);
      expect(host.page.greetingStopped, isTrue);
      _expectReason(tester, _zh('menu.overlay.relay.stopped.refused'));
      expect(find.byKey(_retryKey), findsOneWidget);
      final action = tester.widget<BridgeMenuAction>(find.byKey(_retryKey));
      expect(action.label, _zh('menu.overlay.relay.retry'));
      final hellos = host.hellos;
      await tester.tap(find.byKey(_retryKey));
      await _flush(tester);
      expect(host.page.greetingStopped, isFalse);
      expect(host.hellos, greaterThan(hellos));
      expect(find.text(_oldReason), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(host.dispose);
      // Drain timeout futures as well as the cancelled retry timers.
      await tester.pump(const Duration(minutes: 6));
    },
  );

  for (final (reply, problem, label) in [
    (_HostReply.refused, 'readRefused', 'settingReadRefused'),
    (_HostReply.invalid, 'readInvalid', 'settingReadInvalid'),
    (_HostReply.silent, 'readTimeout', 'settingReadTimeout'),
  ]) {
    testWidgets('Host errors read as specific reasons: $problem', (
      tester,
    ) async {
      final host = _RelayHost(tester)..reply = reply;
      await tester.pumpWidget(_row(host.port));
      await _flush(tester);
      expect(host.seen.map((request) => request.name), [
        'applicationPreferences.menu.externalBrowser.get',
      ]);
      if (reply == _HostReply.silent) {
        expect(host.port.problem, isNull);
        await tester.pump(host.port.timeout);
        await _flush(tester);
      }
      expect(host.page.greetingStopped, isFalse);
      expect(host.port.problem, problem);
      _expectReason(tester, _setting(label));
      expect(find.byKey(_retryKey), findsNothing);
      expect(_segments(tester).onChanged, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(host.dispose);
      await tester.pump(const Duration(minutes: 6));
    });
  }

  testWidgets(
    'a missing saved choice shows Ask me the first time and no reason',
    (tester) async {
      final greeting = Completer<void>();
      final host = _RelayHost(tester, helloGate: greeting.future);
      await tester.pumpWidget(_row(host.port));
      await tester.pump();
      // Also protect the disabled loading state, including its selected text.
      // This assertion fails against the old, fully opaque selected segment.
      _expectGrey(tester);
      greeting.complete();
      await _flush(tester);
      expect(host.seen.map((request) => request.name), [
        'applicationPreferences.menu.externalBrowser.get',
      ]);
      expect(host.port.problem, isNull);
      final segments = _segments(tester);
      expect(segments.value, MenuExternalBrowserMode.unset);
      expect(segments.options.first, (
        MenuExternalBrowserMode.unset,
        _setting('settingAsk'),
      ));
      expect(segments.onChanged, isNotNull);
      expect(segments.disabled, isEmpty);
      final actions = tester
          .widgetList<BridgeMenuAction>(
            find.descendant(
              of: find.byKey(_modeKey),
              matching: find.byType(BridgeMenuAction),
            ),
          )
          .toList();
      expect(
        actions.where((action) => action.selected).single.label,
        '${_setting('settingLabel')} · ${_setting('settingAsk')}',
      );
      expect(actions.where((action) => action.onPressed != null), hasLength(2));
      expect(find.byKey(_reasonKey), findsNothing);
      expect(find.byKey(_retryKey), findsNothing);
      expect(find.text(_oldReason), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('an unreadable row is greyed', (tester) async {
    final host = _RelayHost(tester)..reply = _HostReply.refused;
    await tester.pumpWidget(_row(host.port));
    await _flush(tester);
    _expectGrey(tester);
    expect(host.port.problem, 'readRefused');
    _expectReason(tester, _setting('settingReadRefused'));
    await tester.pumpWidget(const SizedBox());
  });
}
