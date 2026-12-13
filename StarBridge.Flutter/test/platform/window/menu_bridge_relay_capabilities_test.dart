import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

const _initialCapabilities = {'marketplace.read'};
const _communityCommands = 'communities.commands';

// In-memory primary/session setup adapted from
// test/app/menu_overlay/menu_external_browser_relay_e2e_test.dart:22.
// bridgeEvent capture and delivery adapted from
// test/app/menu_overlay/menu_page_relay_test.dart:163 and :816.
final class _RelayHarness {
  _RelayHarness(WidgetTester tester) {
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 3,
    )..acceptHostCapabilities(_initialCapabilities);
    relay = MenuBridgeRelay(session, mode: () => null, channel: primary);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(primary, (call) async {
      if (call.method == 'bridgeEvent') {
        final arguments = (call.arguments as Map).cast<String, Object?>();
        published.add(arguments);
        page?.accept(arguments);
      }
      return null;
    });
    messenger.setMockMethodCallHandler(menu, (call) async {
      expect(call.method, 'bridgeRelay');
      final arguments = call.arguments as Map;
      if (arguments['action'] == 'hello') hellos++;
      return relay.handle(arguments, opening: 1, isCurrent: () => true);
    });
    addTearDown(() async {
      // Closing streams uses real futures; do not await them in fake time.
      await tester.runAsync(() async {
        relay.dispose();
        await page?.release();
        page?.dispose();
        await session.close();
        await pair.host.close();
      });
      messenger.setMockMethodCallHandler(primary, null);
      messenger.setMockMethodCallHandler(menu, null);
    });
  }

  static const primary = MethodChannel('test/relay-capabilities-primary');
  static const menu = MethodChannel('test/relay-capabilities-menu');
  final pair = InMemoryBridgeConnection.createPair();
  late final BridgeClientSession session;
  late final MenuBridgeRelay relay;
  final published = <Map<String, Object?>>[];
  MenuPageRelay? page;
  int hellos = 0;

  Future<Map<String, Object?>> hello() async {
    final reply = await relay.handle(
      {'opening': 1, 'action': 'hello'},
      opening: 1,
      isCurrent: () => true,
    );
    return (jsonDecode(reply as String) as Map).cast<String, Object?>();
  }

  void addCommunityCommands() => session.acceptHostCapabilities({
    ...session.hostCapabilities,
    _communityCommands,
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a capability change after hello reaches the menu (already true before 12-05; guard)', (
    tester,
  ) async {
    final harness = _RelayHarness(tester);
    final greeting = await harness.hello();
    expect(greeting['capabilities'], contains('marketplace.read'));
    expect(greeting['capabilities'], isNot(contains(_communityCommands)));
    await tester.pump();
    harness.published.clear();

    harness.addCommunityCommands();
    await tester.pump();

    expect(harness.published, isNotEmpty);
    final states = harness.published.map((event) {
      expect(event['opening'], 1);
      expect(event['revision'], isA<int>());
      return jsonDecode(event['payload'] as String) as Map;
    }).where((payload) => payload['kind'] == 'state');
    expect(
      states,
      contains(
        predicate<Map>(
          (state) => (state['capabilities'] as List).contains(_communityCommands),
        ),
      ),
    );
  });

  testWidgets('no publish after the menu hid', (tester) async {
    final harness = _RelayHarness(tester);
    await harness.hello();
    await tester.pump();
    harness.relay.retire();
    await tester.pump();
    harness.published.clear();

    harness.addCommunityCommands();
    await tester.pump();

    expect(harness.session.hostCapabilities, contains(_communityCommands));
    expect(harness.published, isEmpty);
  });

  testWidgets('menu session receives changed capabilities without a new hello', (
    tester,
  ) async {
    final harness = _RelayHarness(tester);
    final page = harness.page = MenuPageRelay(_RelayHarness.menu)
      ..update(opening: 1, wanted: true, enabled: true);
    final connecting = page.connect();
    await tester.pump();
    final menuSession = await connecting;
    expect(menuSession, isNotNull);
    expect(menuSession!.hostCapabilities, contains('marketplace.read'));
    expect(menuSession.hostCapabilities, isNot(contains(_communityCommands)));
    expect(harness.hellos, 1);
    harness.published.clear();

    harness.addCommunityCommands();
    await tester.pump();

    expect(harness.published, isNotEmpty);
    expect(menuSession.isClosed, isFalse);
    expect(menuSession.hostCapabilities, contains(_communityCommands));
    expect(harness.hellos, 1, reason: 'the state push updates the existing session');
  });
}
