import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/communities/bridge_communities.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';
import 'package:starbridge_flutter/shared/remote_image_loader.dart';

import '../../support/remote_image_fixture.dart';
import '../friends/social_layout_test.dart' show app, size;

const _ship = 'https://img.flowcld.com/synthetic.png';
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jSioAAAAASUVORK5CYII=';

void main() {
  testWidgets(
    'signed-out ship image arrives on the public route and displays',
    (tester) async {
      final host = _Host();
      final mode = ImageMode(scope: 4)..change(ConnectionModeState.local);
      final loader = RemoteImageLoader(mode: mode, session: host.session)
        ..selectPrivateImageOwner(false);
      addTearDown(() async {
        loader.dispose();
        mode.dispose();
        await host.close();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: RemoteImageScope(
            loader: loader,
            child: const RemoteImage(
              _ship,
              kind: RemoteImageResourceKind.ship,
              width: 32,
              height: 32,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(host.requests.single.name, 'publicImages.open');
      expect(host.requests.single.accountContext, isNull);
      expect(await loader.load('https://example.invalid/private.png'), isNull);
      expect(
        await loader.load(_ship, kind: RemoteImageResourceKind.accountAvatar),
        isNull,
      );
      mode.change(ConnectionModeState.switching);
      expect(await loader.load(_ship), isNull);
      expect(host.requests, hasLength(1));
    },
  );

  testWidgets('public visitor profile renders with disabled social actions', (
    tester,
  ) async {
    final host = _Host();
    final users = BridgeUserInteraction(host.session);
    addTearDown(() async {
      await users.close();
      await host.close();
    });
    size(tester, const Size(1500, 1000));
    await tester.pumpWidget(
      app(
        UserProfilePage(
          port: users,
          target: const UserTarget.publicRsi('Fixture'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fixture Pilot'), findsWidgets);
    expect(find.textContaining('Fixture Fleet'), findsWidgets);
    expect(find.textContaining('共同好友 · 登录后可用'), findsOneWidget);
    for (final key in ['profile-visitor-message', 'profile-visitor-send']) {
      final finder = find.byKey(ValueKey(key));
      expect(finder, findsOneWidget);
      expect(tester.widget<StarBridgeActionButton>(finder).onActivate, isNull);
    }
    expect(host.requests.map((request) => request.name), [
      'users.publicRsiProfile',
      'officialFleet.publicOrganization',
    ]);
    expect(
      host.requests.every((request) => request.accountContext == null),
      isTrue,
    );
  });

  test('public organization detail reads by SID without account', () async {
    final host = _Host();
    final adapter = BridgeCommunities(host.session);
    addTearDown(() async {
      await adapter.close();
      await host.close();
    });
    expect(await adapter.readPublicOrganizationBySid('FIXTURE'), {
      'name': 'Fixture Fleet',
      'rsiDescription': 'Public organization summary',
    });
    expect(host.requests.single.accountContext, isNull);
  });
}

class _Host {
  _Host() {
    session.acceptHostCapabilities(const [
      'users.publicRsiProfile',
      'officialFleet.publicOrganization',
      'publicImages.open',
      'publicImages.read',
    ]);
    subscription = pair.host.incoming.listen((request) {
      requests.add(request);
      final payload = switch (request.name) {
        'publicImages.open' => {
          'schemaVersion': 1,
          'transfer': '0123456789abcdef0123456789abcdef',
          'length': 68,
          'offset': 0,
          'chunk': _png,
        },
        'users.publicRsiProfile' => {
          'schemaVersion': 1,
          'handle': 'Fixture',
          'displayName': 'Fixture Pilot',
          'organizationSid': 'FIXTURE',
        },
        'officialFleet.publicOrganization' => {
          'schemaVersion': 1,
          'sid': 'FIXTURE',
          'name': 'Fixture Fleet',
          'profile': {'rsiDescription': 'Public organization summary'},
        },
        _ => throw StateError('Unexpected bridge request ${request.name}'),
      };
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            status: 'ok',
            payload: payload,
          ),
        ),
      );
    });
  }

  final pair = InMemoryBridgeConnection.createPair();
  late final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 4,
  );
  final requests = <BridgeEnvelope>[];
  late final StreamSubscription<BridgeEnvelope> subscription;

  Future<void> close() async {
    await subscription.cancel();
    await session.close();
    await pair.host.close();
  }
}
