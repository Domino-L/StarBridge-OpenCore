import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../_support/official_fleet_motion_helpers.dart';
import '../../design_system/interaction/interaction_batch3ap_flows_test.dart'
    show Avatar;

void main() {
  testWidgets('Core roster memberRef alone cannot open a profile', (
    tester,
  ) async {
    const spaceName = '训练组队';
    const peerName = '远航者';
    const owner = BridgeAccountContext(
      environment: 'test',
      authority: 'scm',
      subject: 'roster-fixture-viewer',
    );
    const space = {
      'kind': 'PARTY',
      'spaceKey': '00000000000000000000000000000001',
      'name': spaceName,
      'description': '',
      'joinMode': 'INVITE_ONLY',
      'isOwner': false,
      'capacity': 8,
      'expiresAt': '2026-11-27T12:00:00Z',
      'createdAt': '2026-11-26T12:00:00Z',
    };
    const roster = [
      {
        'isSelf': true,
        'isOwner': false,
        'membershipVersion': '0000000000000000000000000000001b',
      },
      {
        'isSelf': false,
        'isOwner': true,
        'name': peerName,
        'memberRef': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        'membershipVersion': '0000000000000000000000000000001c',
      },
    ];
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    )..acceptHostCapabilities([BridgeSocialSpaces.capability]);
    final requests = pair.host.incoming.listen((request) {
      final account = request.name == 'account.getCurrent';
      final data = switch ((
        request.payload['operation'],
        request.payload['kind'],
      )) {
        ('list', 'PARTY') => {
          'items': [space],
          'nextAfter': null,
        },
        ('list' || 'invitations', _) => {'items': const [], 'nextAfter': null},
        ('get', _) => space,
        ('history', _) => {
          'generation': request.sessionGeneration,
          'conversationId': 12,
          'messages': const [],
          'latestSequence': 0,
          'lastReadSequence': 0,
        },
        ('members', _) => roster,
        ('deactivate', _) => true,
        _ when account => null,
        _ => throw StateError('Unexpected fixture frame: ${request.name}'),
      };
      unawaited(
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            accountContext: owner,
            status: 'ok',
            payload: {
              'schemaVersion': 1,
              if (account) 'state': 'signedIn' else 'data': data,
            },
          ),
        ),
      );
    });
    addTearDown(() async {
      await requests.cancel();
      await session.close();
      await pair.host.close();
    });

    var profileOpens = 0;
    final navigation = UserPageNavigation()
      ..open = (_, _, _) async {
        profileOpens++;
      };
    size(tester, const Size(1280, 880));
    await tester.pumpWidget(
      UserInteractionScope(
        navigation: navigation,
        port: Avatar(),
        child: scopedApp(
          NativeViewportScope(
            active: true,
            child: SocialSpacesPage(session: session),
          ),
          InteractionSuite.standard,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(spaceName));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('social-spaces-members')));
    await tester.pumpAndSettle();
    final name = find
        .descendant(of: find.byType(AlertDialog), matching: find.text(peerName))
        .hitTestable();
    expect(name, findsOneWidget);
    await tester.tap(name);
    await tester.pumpAndSettle();

    expect(profileOpens, 0);
    final viewProfile = find.text('查看资料');
    expect(viewProfile, findsOneWidget);
    expect(viewProfile.hitTestable(), findsNothing);
    expect(find.text('暂时无法查看这份资料。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
