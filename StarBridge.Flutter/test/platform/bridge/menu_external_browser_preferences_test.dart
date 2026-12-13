import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_account_agnostic_requests.dart';
import 'package:starbridge_flutter/platform/window/menu_external_browser_preferences.dart';

void main() {
  const valid = <String, Object?>{
    'schemaVersion': 1,
    'mode': 'external',
    'fallbackNoticeShown': true,
    'bounds': {'x': -1200, 'y': 40, 'width': 820, 'height': 600},
  };

  test('parses a saved choice', () {
    expect(
      MenuExternalBrowserPreferences.parse(valid),
      const MenuExternalBrowserPreferences(
        mode: MenuExternalBrowserMode.external,
        fallbackNoticeShown: true,
        bounds: MenuExternalBrowserBounds(-1200, 40, 820, 600),
      ),
    );
    expect(
      MenuExternalBrowserPreferences.parse({...valid, 'bounds': null}).bounds,
      isNull,
    );
  });

  test('anything malformed reads as unset, never an error', () {
    for (final raw in <Object?>[
      null,
      'external',
      const <String, Object?>{},
      {...valid, 'schemaVersion': 2},
      {...valid, 'mode': 'edge'},
      {...valid, 'mode': null},
      {...valid, 'fallbackNoticeShown': 'yes'},
      {...valid}..remove('bounds'),
      {...valid, 'extra': 1},
      {
        ...valid,
        'bounds': {'x': 0, 'y': 0, 'width': 100, 'height': 600},
      },
      {
        ...valid,
        'bounds': {'x': 40000, 'y': 0, 'width': 800, 'height': 600},
      },
      {
        ...valid,
        'bounds': {'x': 0.5, 'y': 0, 'width': 800, 'height': 600},
      },
      {
        ...valid,
        'bounds': {'x': 0, 'y': 0, 'width': 800, 'height': 600, 'z': 1},
      },
    ]) {
      expect(
        MenuExternalBrowserPreferences.parse(raw),
        MenuExternalBrowserPreferences.defaults,
        reason: '$raw',
      );
    }
    expect(
      MenuExternalBrowserPreferences.defaults.mode,
      MenuExternalBrowserMode.unset,
    );
  });

  test('routes are account-free', () {
    expect(
      accountAgnosticRequests,
      containsAll([
        'applicationPreferences.menu.externalBrowser.get',
        'applicationPreferences.menu.externalBrowser.update',
      ]),
    );
  });

  test('bridge reads, patches and treats a failed read as unset', () async {
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    final requests = <BridgeEnvelope>[];
    BridgeErrorBody? failure;
    Map<String, Object?> reply = valid;
    final subscription = pair.host.incoming.listen((request) async {
      requests.add(request);
      await pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          payload: failure == null ? reply : const {},
          status: failure == null ? 'ok' : 'error',
          error: failure,
        ),
      );
    });
    try {
      final bridge = BridgeMenuExternalBrowserPreferences(session);
      final saved = await bridge.read();
      expect(saved.mode, MenuExternalBrowserMode.external);
      expect(
        requests.single.name,
        'applicationPreferences.menu.externalBrowser.get',
      );
      expect(requests.single.payload, {'schemaVersion': 1});

      await bridge.update(
        mode: MenuExternalBrowserMode.builtin,
        bounds: const MenuExternalBrowserBounds(10, 20, 900, 640),
      );
      expect(
        requests.last.name,
        'applicationPreferences.menu.externalBrowser.update',
      );
      expect(requests.last.payload, {
        'schemaVersion': 1,
        'patch': {
          'mode': 'builtin',
          'bounds': {'x': 10, 'y': 20, 'width': 900, 'height': 640},
        },
      });
      await bridge.update(fallbackNoticeShown: true, clearBounds: true);
      expect(requests.last.payload, {
        'schemaVersion': 1,
        'patch': {'fallbackNoticeShown': true, 'bounds': null},
      });
      expect(() => bridge.update(), throwsArgumentError);
      for (final request in requests) {
        expect(request.accountContext, isNull);
        expect(request.sessionGeneration, 4);
      }

      failure = const BridgeErrorBody(
        code: 'bridge.disconnected',
        message: 'Synthetic failure',
        retryable: false,
      );
      expect(await bridge.read(), MenuExternalBrowserPreferences.defaults);
      failure = null;
      reply = {...valid, 'mode': 'firefox'};
      expect(await bridge.read(), MenuExternalBrowserPreferences.defaults);
      // A save never reports "not chosen yet" for a malformed reply.
      await expectLater(
        bridge.update(mode: MenuExternalBrowserMode.external),
        throwsFormatException,
      );
    } finally {
      await subscription.cancel();
      await session.close();
      await pair.host.close();
    }
  });
}
