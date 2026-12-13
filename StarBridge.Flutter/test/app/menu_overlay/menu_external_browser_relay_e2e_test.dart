// Build124 feedback 11-29: the in-game menu settings row "打开网页用" said it
// could not read the setting. The menu engine reaches the Host only through
// the primary's page relay; this drives both relay ends with a Host fake.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_relay_external_browser_preferences.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_external_browser_mode_field.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';

import '../../features/friends/social_layout_test.dart' show app;

/// A primary relay over a Host fake that answers the window choice reads.
(MenuBridgeRelay, List<BridgeEnvelope>) _primary(MethodChannel channel) {
  final pair = InMemoryBridgeConnection.createPair();
  final session =
      BridgeClientSession(connection: pair.client, sessionGeneration: 3)
        ..acceptHostCapabilities(const {
          'applicationPreferences.menu.externalBrowser',
        });
  final seen = <BridgeEnvelope>[];
  pair.host.incoming.listen((request) {
    seen.add(request);
    pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        payload: const {
          'schemaVersion': 1,
          'mode': 'external',
          'fallbackNoticeShown': false,
          'bounds': null,
        },
        status: 'ok',
      ),
    );
  });
  return (MenuBridgeRelay(session, mode: () => null, channel: channel), seen);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const primaryChannel = MethodChannel('test/eb-primary');
  const menuChannel = MethodChannel('test/eb-menu');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  test(
    'menu engine reads and saves the window choice through the relay',
    () async {
      final pair = InMemoryBridgeConnection.createPair();
      final session =
          BridgeClientSession(connection: pair.client, sessionGeneration: 3)
            ..acceptHostCapabilities(const {
              'applicationPreferences.menu.externalBrowser',
            });
      var saved = <String, Object?>{
        'schemaVersion': 1,
        'mode': 'unset',
        'fallbackNoticeShown': false,
        'bounds': null,
      };
      final seen = <BridgeEnvelope>[];
      pair.host.incoming.listen((request) {
        seen.add(request);
        if (request.name ==
            'applicationPreferences.menu.externalBrowser.update') {
          final patch = request.payload['patch']! as Map;
          saved = {...saved, ...patch.cast<String, Object?>()};
        }
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            payload: saved,
            status: 'ok',
          ),
        );
      });
      messenger.setMockMethodCallHandler(primaryChannel, (_) async => null);
      final relay = MenuBridgeRelay(
        session,
        mode: () => null,
        channel: primaryChannel,
      );
      messenger.setMockMethodCallHandler(menuChannel, (call) async {
        if (call.method != 'bridgeRelay') return null;
        final reply = await relay.handle(
          call.arguments,
          opening: 1,
          isCurrent: () => true,
        );
        return reply is String ? reply : jsonEncode(reply);
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(primaryChannel, null);
        messenger.setMockMethodCallHandler(menuChannel, null);
      });
      final pageRelay = MenuPageRelay(menuChannel)
        ..update(opening: 1, wanted: true, enabled: true);
      addTearDown(pageRelay.dispose);
      final port = MenuRelayExternalBrowserPreferences(pageRelay);

      final read = await port.readSaved();
      expect(
        seen.map((e) => e.name),
        contains('applicationPreferences.menu.externalBrowser.get'),
      );
      expect(read, isNotNull, reason: 'relay read must reach the Host');
      expect(read!.mode, MenuExternalBrowserMode.unset);

      final next = await port.update(mode: MenuExternalBrowserMode.external);
      expect(next.mode, MenuExternalBrowserMode.external);
      expect((await port.readSaved())?.mode, MenuExternalBrowserMode.external);
    },
  );

  testWidgets('a first greeting that fails still ends in a read row', (
    tester,
  ) async {
    const primary = MethodChannel('test/eb-primary-2');
    const menu = MethodChannel('test/eb-menu-2');
    final messenger = tester.binding.defaultBinaryMessenger;
    final (relay, seen) = _primary(primary);
    messenger.setMockMethodCallHandler(primary, (_) async => null);
    var hellos = 0;
    messenger.setMockMethodCallHandler(menu, (call) async {
      final args = call.arguments as Map;
      // The first greeting never answers: the relay waits 5 s for it, then
      // greets again a second later. The old 3 s read limit gave up first.
      if (args['action'] == 'hello' && ++hellos == 1) {
        return Completer<Object?>().future;
      }
      return await relay.handle(args, opening: 1, isCurrent: () => true);
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(primary, null);
      messenger.setMockMethodCallHandler(menu, null);
    });
    final pageRelay = MenuPageRelay(menu)
      ..update(opening: 1, wanted: true, enabled: true);
    addTearDown(pageRelay.dispose);
    final port = MenuRelayExternalBrowserPreferences(pageRelay);
    await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(hellos, 2);
    expect(seen.map((e) => e.name), [
      'applicationPreferences.menu.externalBrowser.get',
    ]);
    expect(find.text('客户端暂时没有回应，正在重新读取'), findsNothing);
    expect(find.text('我的默认浏览器'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  test('only the menu preview is unreachable, not a relay that is off', () {
    final pageRelay = MenuPageRelay(const MethodChannel('test/eb-preview'))
      ..update(opening: 1, wanted: true, enabled: false);
    addTearDown(pageRelay.dispose);
    var preview = true;
    final port = MenuRelayExternalBrowserPreferences(
      pageRelay,
      preview: () => preview,
    );
    expect(port.reachable, isFalse);
    preview = false;
    expect(port.reachable, isTrue, reason: 'in game: reconnecting, retried');
  });

  testWidgets('in game while the relay is off: retried, never "preview"', (
    tester,
  ) async {
    const primary = MethodChannel('test/eb-primary-3');
    const menu = MethodChannel('test/eb-menu-3');
    final messenger = tester.binding.defaultBinaryMessenger;
    final (relay, seen) = _primary(primary);
    messenger.setMockMethodCallHandler(primary, (_) async => null);
    messenger.setMockMethodCallHandler(
      menu,
      (call) async =>
          await relay.handle(call.arguments, opening: 1, isCurrent: () => true),
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(primary, null);
      messenger.setMockMethodCallHandler(menu, null);
    });
    final pageRelay = MenuPageRelay(menu)
      ..update(opening: 1, wanted: true, enabled: false);
    addTearDown(pageRelay.dispose);
    final port = MenuRelayExternalBrowserPreferences(
      pageRelay,
      preview: () => false,
    );
    await tester.pumpWidget(app(MenuExternalBrowserModeField(port: port)));
    await tester.pumpAndSettle();
    expect(find.text('游戏内菜单还没和客户端同步好，正在重新连接'), findsOneWidget);
    expect(find.text('菜单预览里改不了这项，在游戏里打开菜单后再改'), findsNothing);
    expect(seen, isEmpty);

    // The primary's session is back: the relay turns on and the row reads.
    pageRelay.update(opening: 1, wanted: true, enabled: true);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(seen.map((e) => e.name), [
      'applicationPreferences.menu.externalBrowser.get',
    ]);
    expect(find.text('客户端暂时没有回应，正在重新读取'), findsNothing);
    expect(find.text('我的默认浏览器'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
