import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/bridge_communities.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/community_admissions_port.dart';
import 'package:starbridge_flutter/features/communities/community_invite_port.dart';
import 'package:starbridge_flutter/features/communities/community_member_removal_port.dart';
import 'package:starbridge_flutter/features/communities/community_member_role_port.dart';
import 'package:starbridge_flutter/features/communities/community_ownership_transfer_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../personal_profile/profile_polish_regression_test.dart' show app;
import 'bridge_communities_test.dart' show CommunityHarness;
import 'community_leave_test.dart' show LeavePort, member;

const _refusals = ['identityRequired', 'identityAmbiguous'];

void main() {
  test('only a rejected leave reports ownerTransferRequired', () async {
    final host = CommunityHarness(
      responses: {
        'communities.execute': {
          'schemaVersion': 1,
          'status': 'rejected',
          'error': 'ownerTransferRequired',
        },
      },
    );
    addTearDown(host.close);
    final result = await host.adapter.executeDetailed('leave', 'a' * 32);
    expect(result, ('ownerTransferRequired', null));
    expect(await host.adapter.execute('join', 'b' * 32), 'rejected');
  });

  group('owner leave notice', () {
    setUpAll(loadFonts);
    final owner = CommunityCard(
      targetRef: member.targetRef,
      organizationRef: member.organizationRef,
      name: member.name,
      relationship: 'owner',
      actions: const ['leave'],
    );
    for (final (locale, expected, hint) in const [
      (
        Locale('zh', 'CN'),
        '负责人不能直接退出。可以在成员管理里先转让负责人。',
        '负责人退出需要先完成转让或解散。管理入口将在后续接入。',
      ),
      (
        Locale('zh', 'TW'),
        '負責人不能直接退出。可以在成員管理裡先轉讓負責人。',
        '負責人退出需要先完成轉讓或解散。管理入口將在後續接入。',
      ),
      (
        Locale('en', 'US'),
        "An owner can't leave directly. You can transfer ownership from member management first.",
        'Owners must transfer ownership or disband before leaving. Management will be available in a later update.',
      ),
    ]) {
      testWidgets('selected owner fallback omits the hint in $locale', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final port = LeavePort()..cards = [owner];
        final model = CommunitiesModule(port);
        addTearDown(model.dispose);
        await model.refresh(newView: 'discover');
        model.open(owner);
        await tester.pumpWidget(
          app(
            CommunitiesPage(createPort: () => port, module: model),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(ValueKey('community-fallback-${owner.key}-leave')),
          findsOneWidget,
        );
        expect(find.textContaining(hint), findsNothing);
      });

      testWidgets('explains refusal in $locale', (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final port = LeavePort()
          ..cards = [owner]
          ..status = 'ownerTransferRequired';
        final model = CommunitiesModule(port);
        addTearDown(model.dispose);
        await model.refresh(newView: 'discover');
        await tester.pumpWidget(
          app(
            CommunitiesPage(createPort: () => port, module: model),
            locale: locale,
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('community-card-open-${owner.key}')));
        await tester.pumpAndSettle();
        final details = find.byKey(const Key('community-directory-details'));
        expect(details, findsOneWidget);
        expect(find.textContaining(hint), findsNothing);
        await tester.tap(find.byKey(const Key('community-details-action-leave')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('community-command-confirm')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: details, matching: find.text(expected)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('community-details-footer')),
            matching: find.text(expected),
          ),
          findsOneWidget,
        );
        expect(find.textContaining(hint), findsNothing);
        expect(find.textContaining('ownerTransferRequired'), findsNothing);
        expect(model.joined.single, owner);
        expect(port.writes, 1);
      });
    }
  });

  for (final reason in _refusals) {
    test(
      'ordinary exit refused with $reason is explained, not uncertain',
      () async {
        final port = LeavePort()..status = reason;
        final model = CommunitiesModule(port);
        await model.refresh();
        await model.execute(member, 'leave');
        expect(model.message, reason);
        expect(port.writes, 1);
        await model.refreshJoined();
        expect(port.writes, 1, reason: 'a refused write is never replayed');
        expect(model.joined.single.targetRef, member.targetRef);
        model.dispose();
      },
    );

    test('execute passes the Host refusal $reason through', () async {
      final host = CommunityHarness(
        responses: {
          'communities.execute': {
            'schemaVersion': 1,
            'status': 'rejected',
            'error': reason,
          },
        },
      );
      addTearDown(host.close);
      expect(await host.adapter.execute('join', 'a' * 32), reason);
    });

    test('write outcomes accept the refusal $reason', () {
      final value = <String, Object?>{
        'schemaVersion': 1,
        'status': 'rejected',
        'error': reason,
      };
      expect(CommunityAdmissionOutcome.parse(value).error, reason);
      expect(CommunityMemberRemovalOutcome.parse(value).error, reason);
      expect(CommunityMemberRoleOutcome.parse(value).error, reason);
      expect(CommunityOwnershipTransferOutcome.parse(value).error, reason);
      expect(CommunityInviteOutcome.parse(value).error, reason);
    });
  }

  for (final (status, error, expected) in [
    ('rejected', 'notAllowed', 'rejected'),
    ('unknown', 'identityAmbiguous', 'unknown'),
    ('rejected', 'somethingElse', 'rejected'),
  ]) {
    test('execute keeps $status/$error as $expected', () async {
      final host = CommunityHarness(
        responses: {
          'communities.execute': {
            'schemaVersion': 1,
            'status': status,
            'error': error,
          },
        },
      );
      addTearDown(host.close);
      expect(await host.adapter.execute('join', 'a' * 32), expected);
    });
  }

  for (final scmOnly in [true, false]) {
    test(
      'disband ${scmOnly ? 'is not' : 'is'} offered ${scmOnly ? 'to' : 'without'} '
      'a blocked SCM-only account; invitation delivery always is (relay r49)',
      () async {
        final pair = InMemoryBridgeConnection.createPair();
        final session =
            BridgeClientSession(connection: pair.client, sessionGeneration: 1)
              ..acceptHostCapabilities([
                'communities.read',
                'communities.disbandPreview',
                'communities.disband',
                'communities.sendInvite',
              ]);
        final adapter = BridgeCommunities(session, scmOnly: () => scmOnly);
        expect(adapter.disbandAvailable, !scmOnly);
        expect(adapter.invitationSendingAvailable, isTrue);
        await adapter.close();
        await session.close();
        await pair.host.close();
      },
    );
  }
}
