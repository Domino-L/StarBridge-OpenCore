import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/game_log/bridge_game_telemetry.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_status.dart';
import 'package:starbridge_flutter/features/home/home_feature.dart';
import 'package:starbridge_flutter/features/home/home_page.dart';
import 'package:starbridge_flutter/features/home/home_scene_video.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../home/home_test_fixture.dart';

enum _Host { silent, unsupported, closed, disconnected }

const _status = 'gameTelemetry.getStatus';

class _Connection implements BridgeConnection {
  _Connection(this.host);

  final _Host host;
  final sent = <String>[];
  final _incoming = StreamController<BridgeEnvelope>();
  final stalled = Completer<void>();

  @override
  Stream<BridgeEnvelope> get incoming => _incoming.stream;

  @override
  Future<void> send(BridgeEnvelope envelope) async {
    sent.add(envelope.name);
    if (envelope.name != _status) return;
    switch (host) {
      case _Host.silent:
        await stalled.future;
      case _Host.unsupported:
        _incoming.add(
          BridgeEnvelope(
            protocolVersion: envelope.protocolVersion,
            messageType: 'response',
            name: envelope.name,
            correlationId: envelope.correlationId,
            sessionGeneration: envelope.sessionGeneration,
            status: 'error',
            error: const BridgeErrorBody(
              code: 'bridge.unknown_request',
              message: 'Unknown request',
              retryable: false,
            ),
            payload: const {},
          ),
        );
      case _Host.closed:
      case _Host.disconnected:
        throw const BridgeDisconnectedException();
    }
  }

  @override
  Future<void> close() async {
    if (host == _Host.silent && !stalled.isCompleted) stalled.complete();
    unawaited(_incoming.close());
  }
}

void main() {
  for (final host in _Host.values) {
    testWidgets('home stays usable with a ${host.name} Host', (tester) async {
      setHomeTestSize(tester, const Size(1600, 900));
      HomeVideoCapability.debugResetPlatformCache();
      addTearDown(HomeVideoCapability.debugResetPlatformCache);
      const channel = MethodChannel('starbridge/window-chrome');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        return call.method == 'videoPlaybackSupported' ? false : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final connection = _Connection(host);
      final session = BridgeClientSession(
        connection: connection,
        sessionGeneration: 1,
      );
      // close marks the session closed synchronously. Drain the in-memory
      // transport with a frame instead of blocking on stream teardown.
      Future<void> closeSession() async {
        unawaited(session.close());
        await tester.pump();
      }

      if (host == _Host.closed) await closeSession();
      final telemetry = BridgeGameTelemetry(session);
      final rooms = PartyRoomsModule(TestHomeRooms());
      final feature = createHomeFeature(
        rooms,
        InMemoryShellChrome(),
        telemetry: telemetry,
      );

      void checkHome() {
        expect(tester.takeException(), isNull);
        expect(telemetry.state.value.status, GameTelemetryStatus.gameNotRunning);
        expect(telemetry.state.value.showHomeNotice, isFalse);
        expect(tester.widget<HomePage>(find.byType(HomePage)).notice, isNull);
        expect(homeKey('home-telemetry-notice'), findsNothing);
      }

      try {
        await tester.pumpWidget(
          homeTestApp(
            Builder(builder: feature.buildDestination),
            reduceMotion: true,
          ),
        );
        await tester.pump(const Duration(seconds: 3));
        checkHome();
        expect(connection.sent, [if (host != _Host.closed) _status]);

        // Exercise the actual scroll control while the silent Host is pending.
        final scroll = homeScroll(tester, 'home-page-scroll', Axis.vertical);
        final before = scroll.position.pixels;
        await tester.tap(homeKey('home-scroll-hint'));
        // Only the scroll matters. Allow its 320 ms animation to finish
        // without waiting for unrelated home frames or the Host timeout.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(scroll.position.pixels, greaterThan(before));
        checkHome();

        // Cross the session timeout and allow another full interval for retries.
        await tester.pump(const Duration(seconds: 15));
        await tester.pump(const Duration(seconds: 15));
        checkHome();
        expect(connection.sent, [
          if (host != _Host.closed) _status,
          if (host == _Host.silent) 'bridge.cancel',
        ]);
        if (host == _Host.silent) expect(connection.stalled.isCompleted, isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        rooms.dispose();
        telemetry.dispose();
        await closeSession();
      }
    });
  }
}
