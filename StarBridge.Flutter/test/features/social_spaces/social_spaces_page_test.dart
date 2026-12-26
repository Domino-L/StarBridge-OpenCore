import 'dart:async';

import '../../support/text_fit_assertions.dart';

import 'package:starbridge_flutter/features/social_spaces/social_space_conversation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_room_features.dart';
import 'package:starbridge_flutter/app/composition/core_space_reminders.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/space_avatar.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_controller.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../_support/official_fleet_motion_helpers.dart';
import '../../design_system/interaction/interaction_batch3ap_flows_test.dart'
    show Avatar;

const partyKey = '00000000000000000000000000000001';
const groupKey = '00000000000000000000000000000002';
const newGroupKey = '00000000000000000000000000000003';
const invitationKey = '00000000000000000000000000000004';
const peerRef = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const peerProfileRef = 'cccccccccccccccccccccccccccccccc';
const peerManageRef = 'dddddddddddddddddddddddddddddddd';
const blockedManageRef = 'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
const candidateRef = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const memberVersion = '0000000000000000000000000000001c';
const blockedVersion = '0000000000000000000000000000002d';
const owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'space-fixture-actor',
);

Finder action(String id) => find.byKey(Key('social-spaces-$id'));

Future<void> openPage(
  WidgetTester tester,
  SpaceFixture fixture, {
  UserPageNavigation? navigation,
}) async {
  size(tester, const Size(1280, 880));
  final page = scopedApp(
    NativeViewportScope(
      active: true,
      child: SocialSpacesPage(session: fixture.session),
    ),
    InteractionSuite.standard,
  );
  await tester.pumpWidget(
    navigation == null
        ? page
        : UserInteractionScope(
            navigation: navigation,
            port: Avatar(),
            child: page,
          ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const locales = [Locale('zh', 'CN'), Locale('zh', 'TW'), Locale('en', 'US')];
  for (final (code, admission, key, texts) in [
    (
      'socialSpaces.already_member',
      RoomAdmission.acceptInvitation,
      'alreadyMemberInvite',
      ['你已经在这个房间里了。', '你已經在這個房間裡了。', "You're already in this room."],
    ),
    (
      'socialSpaces.already_member',
      RoomAdmission.approveApplication,
      'alreadyMemberApproval',
      [
        '对方已经在这个房间里了，无需批准。',
        '對方已經在這個房間裡了，不需要核准。',
        "They're already in this room. No approval needed.",
      ],
    ),
    (
      'socialSpaces.invitation_not_pending',
      RoomAdmission.revokeInvitation,
      'invitationNotPending',
      [
        '这条邀请已被处理或已过期，无法撤回。',
        '這則邀請已被處理或已過期，無法撤回。',
        "This invitation was already answered or has expired, so it can't be withdrawn.",
      ],
    ),
  ]) {
    test('PARTY $admission resolves $code in all three locales', () {
      final reason = socialSpaceError(
        BridgeClientException(code),
        write: true,
        admission: admission,
      );
      expect(reason, key);
      for (final (index, locale) in locales.indexed) {
        expect(
          AppStrings.resolve(locale).text('spaces.error.$reason'),
          texts[index],
        );
      }
    });
  }

  test('PARTY conflict copy has no placeholders or service name', () {
    for (final locale in locales) {
      for (final reason in [
        'alreadyMemberInvite',
        'alreadyMemberApproval',
        'invitationNotPending',
      ]) {
        final text = AppStrings.resolve(locale).text('spaces.error.$reason');
        expect(text, isNot(contains(RegExp(r'[{}]|SCM'))));
      }
    }
  });

  test('PARTY conflicts reject unrelated actions', () {
    for (final admission in <RoomAdmission?>[null, ...RoomAdmission.values]) {
      for (final code in ['already_member', 'invitation_not_pending']) {
        if (code == 'already_member' &&
            (admission == RoomAdmission.acceptInvitation ||
                admission == RoomAdmission.approveApplication)) {
          continue;
        }
        if (code == 'invitation_not_pending' &&
            admission == RoomAdmission.revokeInvitation) {
          continue;
        }
        expect(
          socialSpaceError(
            BridgeClientException('socialSpaces.$code'),
            write: true,
            admission: admission,
          ),
          'rejected',
        );
      }
    }
  });

  test('room admission errors resolve in Traditional Chinese and English', () {
    final tw = AppStrings.resolve(const Locale('zh', 'TW'));
    final en = AppStrings.resolve(const Locale('en', 'US'));
    for (final (admission, traditional, english) in [
      (
        RoomAdmission.create,
        '你已在另一個房間裡，請先離開該房間再建立房間。',
        "You're already in another room. Leave it before creating a room.",
      ),
      (
        RoomAdmission.acceptInvitation,
        '你已在另一個房間裡，請先離開該房間再接受邀請。',
        "You're already in another room. Leave it before accepting the invitation.",
      ),
      (
        RoomAdmission.approveApplication,
        '對方已在另一個房間裡，目前無法核准申請。',
        "The applicant is already in another room. You can't approve this request yet.",
      ),
    ]) {
      final reason = socialSpaceError(
        const BridgeClientException('socialSpaces.already_in_room'),
        write: true,
        admission: admission,
      );
      expect(tw.text('spaces.error.$reason'), traditional);
      expect(en.text('spaces.error.$reason'), english);
      final legacy = socialSpaceError(
        const BridgeClientException('socialSpaces.conflict'),
        write: true,
        admission: admission,
      );
      expect(tw.text('spaces.error.$legacy'), 'SCM 拒絕了請求。請檢查目前設定後重試。');
      expect(
        en.text('spaces.error.$legacy'),
        'SCM rejected the request. Check the current settings and try again.',
      );
    }
  });

  for (final (operation, message) in [
    ('create', '你已在另一个房间里，先退出那个房间再建房。'),
    ('decideInvitation', '你已在另一个房间里，先退出那个房间再接受邀请。'),
    ('decideApplication', '对方已在另一个房间里，暂时无法批准。'),
  ]) {
    for (final (code, expected) in [
      ('socialSpaces.already_in_room', message),
      if (operation == 'decideInvitation')
        ('socialSpaces.already_member', '你已经在这个房间里了。'),
      if (operation == 'decideApplication')
        ('socialSpaces.already_member', '对方已经在这个房间里了，无需批准。'),
      if (operation == 'create') ...[
        ('socialSpaces.already_member', 'SCM 拒绝了请求。请检查当前设置后重试。'),
        ('socialSpaces.invitation_not_pending', 'SCM 拒绝了请求。请检查当前设置后重试。'),
      ],
      ('socialSpaces.conflict', 'SCM 拒绝了请求。请检查当前设置后重试。'),
    ]) {
      testWidgets('PARTY $operation shows $code in its dialog', (tester) async {
        final fixture = SpaceFixture(
          failedWrite: (operation: operation, code: code),
        );
        addTearDown(fixture.close);
        await openPage(tester, fixture);
        if (operation == 'create') {
          await tester.tap(action('create'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('space-room-title')),
            '训练小队',
          );
          await tester.tap(find.byKey(const Key('space-room-submit')));
        } else {
          if (operation == 'decideApplication') {
            await tester.tap(find.text('训练组队'));
            await tester.pumpAndSettle();
            await tester.tap(action('applications'));
          } else {
            await tester.tap(action('invitations'));
          }
          await tester.pumpAndSettle();
          await tester.tap(action('accept'));
        }
        await tester.pumpAndSettle();
        final request = fixture.operations(operation).single;
        expect(request.name, 'socialSpaces.write');
        expect(request.payload['kind'], 'PARTY');
        if (operation != 'create') {
          expect(request.payload['decision'], 'ACCEPT');
        }
        expect(find.text(expected), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final long in [true, false]) {
    testWidgets('空间列表说明 long=$long', (tester) async {
      final body = long ? textFitLongBody : textFitShortBody;
      final fixture = SpaceFixture(description: body);
      addTearDown(fixture.close);
      await openPage(tester, fixture);
      await expectTextFitBody(tester, body, collapsedLines: 2, long: long);
      expect(find.byType(SpaceConversation), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets('空间会话说明 long=$long', (tester) async {
      final body = long ? textFitLongBody : textFitShortBody;
      final fixture = SpaceFixture(description: body);
      addTearDown(fixture.close);
      await openPage(tester, fixture);
      await tester.tap(find.text('训练组队'));
      await tester.pumpAndSettle();
      await expectTextFitBody(
        tester,
        body,
        collapsedLines: 2,
        long: long,
        within: find.byType(SpaceConversation),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  test('Core profile and management refs reject malformed values', () {
    for (final value in [
      null,
      123,
      '',
      peerProfileRef.toUpperCase(),
      peerProfileRef.substring(1),
      '${peerProfileRef}0',
      '$peerProfileRef\n',
      'z${peerProfileRef.substring(1)}',
    ]) {
      final member = SocialSpaceMember.fromJson({
        'memberRef': peerRef,
        'membershipVersion': memberVersion,
        'profileRef': value,
        'manageRef': value,
      });
      final message = SocialSpaceMessage.fromJson({
        ..._message(3, '先集合', ref: peerRef),
        'profileRef': value,
      });
      expect(member.profileRef, isNull, reason: 'profileRef: $value');
      expect(member.manageRef, isNull, reason: 'manageRef: $value');
      expect(message.profileRef, isNull, reason: 'chat profileRef: $value');
      expect(member.memberRef, peerRef);
      expect(message.senderRef, peerRef);
    }
  });

  test('old hosts cannot dispatch a Core room request', () async {
    final fixture = SpaceFixture(enabled: false);
    addTearDown(fixture.close);
    final bridge = BridgeSocialSpaces(fixture.session);

    await expectLater(
      bridge.list(SocialSpaceKind.party),
      throwsA(isA<BridgeClientException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test(
    'Core ownership blocks legacy room reads even when a Host advertises both',
    () async {
      final fixture = SpaceFixture();
      addTearDown(fixture.close);
      final legacyPort = createAppRoomsPort(fixture.session);
      addTearDown(legacyPort.close);
      final result = await legacyPort.read();

      // D381: the background room read now reads Core invitations and join
      // requests for the room reminder; it still never reads a Relay room.
      expect(legacyPort, isA<CoreSpaceReminderRoomsPort>());
      expect(result.state, RoomReadState.unavailable);
      expect(fixture.requests.map((request) => request.name).toSet(), {
        'account.getCurrent',
        'socialSpaces.read',
      });
      expect(
        fixture.requests
            .where((request) => request.name == 'socialSpaces.read')
            .map((request) => request.payload['operation'])
            .toSet()
            .difference({'invitations', 'list', 'applications'}),
        isEmpty,
        reason: 'never chat history, presence or any write',
      );
    },
  );

  testWidgets(
    'PARTY history, send and explicit read use scoped Core only; leaving retires the visible poll',
    (tester) async {
      final fixture = SpaceFixture();
      addTearDown(fixture.close);
      await openPage(tester, fixture);
      expect(find.text('训练组队'), findsOneWidget);

      await tester.tap(find.text('训练组队'));
      await tester.pumpAndSettle();
      expect(find.text('先集合'), findsOneWidget);
      expect(find.textContaining('远航者'), findsOneWidget);
      expect(fixture.operations('markRead'), isEmpty);

      await tester.tap(action('markRead'));
      await tester.pumpAndSettle();
      final read = fixture.operations('markRead').single;
      expect(read.accountContext?.toJson(), owner.toJson());
      expect(read.payload, {
        'schemaVersion': 1,
        'operation': 'markRead',
        'kind': 'PARTY',
        'spaceKey': partyKey,
        'through': 3,
      });

      await tester.enterText(action('draft'), '收到');
      await tester.pump();
      await tester.tap(action('send'));
      await tester.pumpAndSettle();
      final sent = fixture.operations('send').single;
      expect(sent.accountContext?.toJson(), owner.toJson());
      expect(sent.payload['body'], '收到');
      expect(sent.payload['clientMessageId'], startsWith('sb-space-'));
      expect(find.text('收到'), findsOneWidget);

      fixture.pausePartyHistory = true;
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(fixture.pending?.payload['after'], 3);

      // User 11-29: this page keeps party rooms only (groups move to chat,
      // so there is no group tab to switch to); the room is left by closing
      // the page.
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(
        fixture.operations('deactivate').single.payload['spaceKey'],
        partyKey,
      );

      fixture.finishPartyHistory();
      await tester.pump();
      expect(find.text('先集合'), findsNothing);
      expect(find.text('过期响应'), findsNothing);
      final previous = fixture.requests.length;
      await tester.pump(const Duration(seconds: 40));
      expect(fixture.requests, hasLength(previous));
      expect(
        fixture.requests.every(
          (request) => !request.name.startsWith('partyRooms.'),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'party create, named invitations and invitee admission use their own scope',
    (tester) async {
      // User 11-29: the rooms page keeps party rooms only; ordinary groups
      // (and their create test) move to the chat window.
      final fixture = SpaceFixture();
      addTearDown(fixture.close);
      await openPage(tester, fixture);

      // D435 (user 11-29): party rooms are created in the old room dialog,
      // with its defaults (6 members, 6 hours to auto-disband).
      await tester.tap(action('create'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('space-room-title')), '新建群聊');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(fixture.operations('create').single.payload, {
        'schemaVersion': 1,
        'operation': 'create',
        'kind': 'PARTY',
        'name': '新建群聊',
        'description': '',
        'capacity': 6,
        'joinMode': 'INVITE_ONLY',
        'ttlHours': 6,
      });
      expect(
        fixture.operations('history').single.payload['spaceKey'],
        newGroupKey,
      );

      await tester.tap(action('invite'));
      await tester.pumpAndSettle();
      expect(find.text('星航好友'), findsOneWidget);
      expect(find.text('已在房间的好友'), findsNothing);
      expect(fixture.operations('inviteCandidates').single.payload, {
        'schemaVersion': 1,
        'operation': 'inviteCandidates',
        'kind': 'PARTY',
        'spaceKey': newGroupKey,
        'limit': 30,
      });
      await tester.tap(action('sendInvite'));
      await tester.pumpAndSettle();
      final invite = fixture.operations('invite').single;
      expect(invite.payload['spaceKey'], newGroupKey);
      expect(invite.payload['candidateRef'], candidateRef);
      expect(invite.payload.containsKey('userId'), isFalse);
      expect(find.text('已发送邀请。'), findsOneWidget);

      await tester.tap(action('invitations'));
      await tester.pumpAndSettle();
      expect(find.text('收到邀请的房间'), findsOneWidget);
      await tester.tap(action('accept'));
      await tester.pumpAndSettle();
      final admit = fixture.operations('decideInvitation').single;
      expect(admit.payload['kind'], 'PARTY');
      expect(admit.payload['spaceKey'], invitationKey);
      expect(admit.payload['decision'], 'ACCEPT');
      expect(
        fixture.operations('history').last.payload['spaceKey'],
        invitationKey,
      );
      expect(
        fixture.requests.every(
          (request) => !request.name.startsWith('partyRooms.'),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
  );

  for (final (operation, blocked) in [
    ('remove', false),
    ('transfer', false),
    ('remove', true),
    ('transfer', true),
  ]) {
    final memberType = blocked ? 'blocked member' : 'member';
    testWidgets('Core $memberType $operation sends manageRef and version', (
      tester,
    ) async {
      final fixture = SpaceFixture(includeBlocked: blocked);
      addTearDown(fixture.close);
      await openPage(tester, fixture);
      await tester.tap(find.text('训练组队'));
      await tester.pumpAndSettle();
      expect(action('invite'), findsOneWidget);

      await tester.tap(action('members'));
      await tester.pumpAndSettle();
      expect(find.text('你'), findsOneWidget);
      final name = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(blocked ? '静音飞行员' : '远航者'),
      );
      final row = find.ancestor(of: name, matching: find.byType(ListTile));
      if (blocked) {
        await tester.tap(name);
        await tester.pumpAndSettle();
        final viewProfile = find.text('查看资料');
        expect(viewProfile, findsOneWidget);
        expect(viewProfile.hitTestable(), findsNothing);
        expect(find.text('暂时无法查看这份资料。'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
      final manage = find.descendant(of: row, matching: find.byTooltip('管理成员'));
      expect(manage, findsOneWidget);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(find.text('移除成员').hitTestable(), findsOneWidget);
      expect(find.text('移交管理权').hitTestable(), findsOneWidget);
      await tester.tap(find.text(operation == 'remove' ? '移除成员' : '移交管理权'));
      await tester.pumpAndSettle();
      await tester.tap(action('confirm'));
      await tester.pumpAndSettle();
      expect(fixture.operations(operation).single.payload, {
        'schemaVersion': 1,
        'operation': operation,
        'kind': 'PARTY',
        'spaceKey': partyKey,
        'manageRef': blocked ? blockedManageRef : peerManageRef,
        'membershipVersion': blocked ? blockedVersion : memberVersion,
      });

      await tester.tap(action('done'));
      await tester.pumpAndSettle();
      expect(
        action('invite'),
        operation == 'remove' ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a stale invitation ref shows the refresh message', (
    tester,
  ) async {
    final fixture = SpaceFixture(targetChangedOperation: 'invite');
    addTearDown(fixture.close);
    await openPage(tester, fixture);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();
    await tester.tap(action('invite'));
    await tester.pumpAndSettle();
    await tester.tap(action('sendInvite'));
    await tester.pumpAndSettle();
    expect(find.text('对方信息已变化，请刷新后再试。'), findsOneWidget);
    expect(find.text('已发送邀请。'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Core chat and roster names respect profile availability', (
    tester,
  ) async {
    final fixture = SpaceFixture(ownsParty: false, includeBlocked: true);
    addTearDown(fixture.close);
    final opened = <UserTarget>[];
    var ownProfileOpens = 0;
    final navigation = UserPageNavigation()
      ..open = (context, page, _) async {
        opened.add((page(context) as UserProfilePage).target);
      }
      ..openSelf = (_) async {
        ownProfileOpens++;
      };
    await openPage(tester, fixture, navigation: navigation);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();
    expect(action('invite'), findsNothing);

    final blockedChatName = find.text('静音飞行员');
    expect(blockedChatName, findsOneWidget);
    await tester.tap(blockedChatName);
    await tester.pumpAndSettle();
    final blockedChatProfile = find.text('查看资料');
    expect(blockedChatProfile, findsOneWidget);
    expect(blockedChatProfile.hitTestable(), findsNothing);
    expect(find.text('暂时无法查看这份资料。'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('远航者'));
    await tester.pumpAndSettle();

    await tester.tap(action('members'));
    await tester.pumpAndSettle();
    Finder rosterName(String name) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(name),
    );
    final blockedName = rosterName('静音飞行员');
    final blockedMenu = find.ancestor(
      of: blockedName,
      matching: find.byType(UserAvatarMenu),
    );
    expect(tester.widget<UserAvatarMenu>(blockedMenu).target, isNull);
    await tester.tap(blockedName);
    await tester.pumpAndSettle();
    final viewProfile = find.text('查看资料');
    expect(viewProfile, findsOneWidget);
    expect(viewProfile.hitTestable(), findsNothing);
    expect(find.text('暂时无法查看这份资料。'), findsOneWidget);
    expect(opened, hasLength(1));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(rosterName('远航者'));
    await tester.pumpAndSettle();
    await tester.tap(rosterName('你'));
    await tester.pumpAndSettle();
    expect(opened.map((target) => (target.source, target.reference)), [
      ('market', peerProfileRef),
      ('market', peerProfileRef),
    ]);
    expect(ownProfileOpens, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Core bubble refs cannot open chat or roster profiles', (
    tester,
  ) async {
    final fixture = SpaceFixture(ownsParty: false, peerHasProfile: false);
    addTearDown(fixture.close);
    final opened = <UserTarget>[];
    final navigation = UserPageNavigation()
      ..open = (context, page, _) async {
        opened.add((page(context) as UserProfilePage).target);
      };
    await openPage(tester, fixture, navigation: navigation);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();

    Future<void> expectDisabledProfile(Finder entry) async {
      await tester.tap(entry);
      await tester.pumpAndSettle();
      final viewProfile = find.text('查看资料');
      expect(viewProfile, findsOneWidget);
      expect(viewProfile.hitTestable(), findsNothing);
      expect(find.text('暂时无法查看这份资料。'), findsOneWidget);
      expect(opened, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }

    final chatName = find.text('远航者');
    await expectDisabledProfile(chatName);
    await expectDisabledProfile(
      find.descendant(
        of: find.ancestor(
          of: chatName,
          matching: find.byType(ChatMessageBubble),
        ),
        matching: find.byType(SpaceAvatar),
      ),
    );
    await tester.tap(action('members'));
    await tester.pumpAndSettle();
    await expectDisabledProfile(
      find.descendant(of: find.byType(AlertDialog), matching: chatName),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Host generation changes clear the selected Core conversation', (
    tester,
  ) async {
    final fixture = SpaceFixture();
    addTearDown(fixture.close);
    await openPage(tester, fixture);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();
    expect(find.text('先集合'), findsOneWidget);
    fixture.session.advanceGeneration(fixture.session.activeGeneration + 1);
    await tester.pumpAndSettle();
    expect(find.text('先集合'), findsNothing);
    expect(action('draft'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Core authorization failure is presented without a Relay retry', (
    tester,
  ) async {
    final fixture = SpaceFixture(deniedOperation: 'list');
    addTearDown(fixture.close);
    await openPage(tester, fixture);
    // Copy changed in package C step 1 (scope update wording, same meaning).
    expect(find.text('群和房间需要更新 SCM 授权后才能使用。'), findsOneWidget);
    expect(fixture.operations('list'), hasLength(1));
    expect(
      fixture.requests.every(
        (request) => !request.name.startsWith('partyRooms.'),
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}

final class SpaceFixture {
  SpaceFixture({
    bool enabled = true,
    this.deniedOperation,
    this.failedWrite,
    this.targetChangedOperation,
    this.ownsParty = true,
    this.includeBlocked = false,
    this.peerHasProfile = true,
    this.peerAvatar,
    this.description = '',
  }) {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      if (enabled) BridgeSocialSpaces.capability,
      'partyRooms.read',
      'partyRooms.chat',
    ]);
    _requests = host.incoming.listen((request) {
      requests.add(request);
      if (request.name == 'bridge.cancel') return;
      final op = request.payload['operation'];
      if (holdSends && op == 'send') {
        pendingSend = request;
        return;
      }
      if (pausePartyHistory &&
          op == 'history' &&
          request.payload['kind'] == 'PARTY') {
        pending = request;
        return;
      }
      if (request.name == 'account.getCurrent') {
        _reply(request, account: true);
      } else if (failedWrite != null && op == failedWrite!.operation) {
        _reply(request, error: failedWrite!.code);
      } else if (op == deniedOperation && deniedOperation != null) {
        _reply(request, error: 'socialSpaces.scope_required');
      } else if (op == targetChangedOperation &&
          targetChangedOperation != null) {
        _reply(request, error: 'spaces.targetChanged');
      } else {
        _reply(request, value: _data(request));
      }
    });
  }

  final String? deniedOperation, targetChangedOperation;
  final ({String operation, String code})? failedWrite;
  bool get hasApplication => failedWrite?.operation == 'decideApplication';
  final bool ownsParty, includeBlocked, peerHasProfile;
  final String? peerAvatar;
  final String description;
  bool transferred = false;
  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final requests = <BridgeEnvelope>[];
  bool pausePartyHistory = false;
  bool holdSends = false;
  BridgeEnvelope? pendingSend;
  void finishSend() {
    final request = pendingSend!;
    pendingSend = null;
    _reply(request, value: _data(request));
  }

  BridgeEnvelope? pending;
  String? createdGroup;
  int lastRead = 0;

  List<BridgeEnvelope> operations(String operation) => requests
      .where((request) => request.payload['operation'] == operation)
      .toList();

  void finishPartyHistory() {
    final current = pending!;
    pending = null;
    _reply(
      current,
      value: {
        'generation': current.sessionGeneration,
        'conversationId': 12,
        'messages': [_message(5, '过期响应', ref: peerRef)],
        'latestSequence': 5,
        'lastReadSequence': lastRead,
      },
    );
  }

  Object? _data(BridgeEnvelope request) {
    final fields = request.payload;
    final party = fields['kind'] == 'PARTY';
    final key =
        (fields['spaceKey'] as String?) ?? (party ? partyKey : groupKey);
    switch (fields['operation']) {
      case 'list':
        return {
          'items': [
            party
                ? _space(
                    true,
                    partyKey,
                    '训练组队',
                    isOwner: ownsParty && !transferred,
                    joinMode: hasApplication ? 'APPROVAL' : 'INVITE_ONLY',
                    description: description,
                  )
                : _space(false, groupKey, '舰船讨论'),
            if (createdGroup != null) _space(party, newGroupKey, createdGroup!),
          ],
          'nextAfter': null,
        };
      case 'get':
        return key == partyKey
            ? _space(true, partyKey, '训练组队', isOwner: ownsParty && !transferred)
            : _space(true, invitationKey, '收到邀请的房间');
      case 'create':
        createdGroup = fields['name'] as String;
        return _space(party, newGroupKey, createdGroup!);
      case 'history':
        return {
          'generation': request.sessionGeneration,
          'conversationId': 12,
          'messages': [
            if (key == partyKey) ...[
              _message(
                3,
                '先集合',
                ref: peerRef,
                profileRef: peerHasProfile ? peerProfileRef : null,
              ),
              if (includeBlocked) _message(4, '旧消息', name: '静音飞行员'),
            ],
          ],
          'latestSequence': key != partyKey
              ? 0
              : includeBlocked
              ? 4
              : 3,
          'lastReadSequence': key == partyKey ? lastRead : 0,
        };
      case 'members':
        return [
          {
            'isSelf': true,
            'membershipVersion': '0000000000000000000000000000000b',
            'isOwner': ownsParty && !transferred,
            'onlineInRoom': party ? true : null,
          },
          {
            'isSelf': false,
            'memberRef': peerRef,
            'avatar': ?peerAvatar,
            if (peerHasProfile) 'profileRef': peerProfileRef,
            if (ownsParty && !transferred) 'manageRef': peerManageRef,
            'membershipVersion': memberVersion,
            'isOwner': !ownsParty || transferred,
            'onlineInRoom': party ? false : null,
            'name': '远航者',
          },
          if (includeBlocked)
            {
              'isSelf': false,
              'isOwner': false,
              'membershipVersion': blockedVersion,
              if (ownsParty && !transferred) 'manageRef': blockedManageRef,
              'name': '静音飞行员',
            },
        ];
      case 'markRead':
        return lastRead = fields['through'] as int;
      case 'send':
        return _message(
          4,
          fields['body'] as String,
          self: true,
          clientId: fields['clientMessageId'] as String,
        );
      case 'transfer':
        transferred = true;
        return true;
      case 'remove':
      case 'deactivate':
        return true;
      case 'inviteCandidates':
        return {
          'items': [
            {
              'name': '星航好友',
              'handle': 'FixturePilot',
              'candidateRef': candidateRef,
              'alreadyMember': false,
            },
            {'name': '已在房间的好友', 'alreadyMember': true},
          ],
          'nextAfter': null,
        };
      case 'invite':
        return _request('PENDING');
      case 'invitations':
        return {
          'items': [
            {
              'kind': 'PARTY',
              'spaceKey': invitationKey,
              'spaceName': '收到邀请的房间',
              'request': _request('PENDING'),
            },
          ],
          'nextAfter': null,
        };
      case 'decideInvitation':
        return _request('ACCEPTED');
      case 'applications':
        return {
          'items': [
            if (hasApplication) {..._request('PENDING'), 'kind': 'APPLICATION'},
          ],
          'nextAfter': null,
        };
    }
    throw StateError('Unexpected fixture frame: ${request.name}');
  }

  void _reply(
    BridgeEnvelope request, {
    Object? value,
    bool account = false,
    String? error,
  }) {
    unawaited(
      host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: owner,
          status: error == null ? 'ok' : 'error',
          error: error == null
              ? null
              : BridgeErrorBody(
                  code: error,
                  message: 'Fixture error',
                  retryable: false,
                ),
          payload: {
            'schemaVersion': 1,
            if (account) 'state': 'signedIn' else 'data': value,
          },
        ),
      ),
    );
  }

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
    await host.close();
  }
}

Map<String, Object?> _space(
  bool party,
  String key,
  String label, {
  bool isOwner = true,
  String joinMode = 'INVITE_ONLY',
  String description = '',
}) => {
  'kind': party ? 'PARTY' : 'GROUP',
  'spaceKey': key,
  'isOwner': isOwner,
  'name': label,
  'description': description,
  'joinMode': joinMode,
  'capacity': 8,
  'expiresAt': party ? '2026-11-27T12:00:00Z' : null,
  'createdAt': '2026-11-26T12:00:00Z',
};

Map<String, Object?> _message(
  int sequence,
  String text, {
  bool self = false,
  String? ref,
  String? profileRef,
  String? name,
  String? clientId,
}) => {
  'id': 900 + sequence,
  'sequence': sequence,
  'isSelf': self,
  'senderRef': ?ref,
  'profileRef': ?profileRef,
  'senderName': ?name,
  'body': text,
  'clientMessageId': clientId ?? 'fixture-message',
  'createdAt': '2026-11-26T12:00:00Z',
};
Map<String, Object?> _request(String state) => {
  'id': 99,
  'kind': 'INVITE',
  'state': state,
  'createdAt': '2026-11-26T12:00:00Z',
  'expiresAt': '2026-11-27T12:00:00Z',
};
