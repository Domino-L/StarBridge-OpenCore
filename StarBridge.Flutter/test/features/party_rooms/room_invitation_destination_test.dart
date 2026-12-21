import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitation_card.dart';

import '../../support/text_fit_assertions.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/app/routing/room_invitation_destination.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/party_rooms/room_activity_page.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitation_dialog.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitations.dart';

import 'party_rooms_test.dart' show room, wire, ready;
import 'room_management_test.dart' show InvitationPort;
import '../friends/social_layout_test.dart' show app;
import '../friends/user_interaction_test.dart' show MenuPort;

Map<String, Object?> _invitation(
  String id,
  String title, {
  bool expired = false,
}) => {
  'invitationId': id,
  'roomId': 'a',
  'roomTitle': title,
  'inviterCallsign': '合成房主',
  'inviterGameId': '',
  'recipientCallsign': '合成成员',
  'recipientGameId': '',
  'expiresAt': DateTime.now()
      .add(Duration(days: expired ? -1 : 1))
      .toIso8601String(),
};

void main() {
  for (final long in [true, false]) {
    testWidgets('房间邀请目标正文 long=$long', (tester) async {
      final body = long ? textFitLongBody : textFitShortBody;
      final data = room('a')..['goal'] = body;
      final details = ready(wire(rooms: [data])).directory!.rooms.single;
      final invitation = parseInvitations([_invitation('text-fit', '邀请')])
          .single;
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: SizedBox(
              width: 400,
              child: RoomInvitationCard(
                invitation: invitation,
                room: details,
                actions: const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await expectTextFitBody(tester, body, collapsedLines: 2, long: long);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
  final inviterRef = 'a' * 32;

  test('received invitations parse only usable inviter refs', () {
    final item = _invitation('synthetic-invite', '目标邀请')
      ..['inviterGameId'] = 'Room_Handle';
    expect(parseInvitations([item]).single.inviterRef, isNull);
    for (final invalid in [
      null,
      12,
      '',
      '   ',
      'a' * 33,
      'abc',
      'A' * 32,
      'g' * 32,
    ]) {
      item['inviterRef'] = invalid;
      expect(parseInvitations([item]).single.inviterRef, isNull);
    }
    item['inviterRef'] = inviterRef;
    final invitation = parseInvitations([item]).single;
    expect(invitation.inviterRef, inviterRef);
    expect(invitation.inviterGameId, 'Room_Handle');
    expect(invitation.inviter, '合成房主 (Room_Handle)');
  });

  for (final hasRef in [true, false]) {
    testWidgets(
      'activity and dialog inviter names with ref=$hasRef only open profiles when linked',
      (tester) async {
        final item = _invitation('synthetic-invite', '目标邀请')
          ..['inviterGameId'] = 'Room_Handle';
        if (hasRef) item['inviterRef'] = inviterRef;
        final data = wire(rooms: [room('a')])..['receivedInvitations'] = [item];
        final port = InvitationPort()..result = ready(data);
        final module = PartyRoomsModule(port);
        final interactions = MenuPort();
        addTearDown(interactions.close);
        await module.refresh();
        final opened = <Map<String, Object?>>[];
        final navigation = UserPageNavigation()
          ..open = (context, builder, _) async {
            final page = builder(context) as UserProfilePage;
            opened.add(page.target.payload);
          };
        final targets = {
          'source': 'room',
          'reference': inviterRef,
          'query': 'Room_Handle',
        };
        await tester.pumpWidget(
          UserInteractionScope(
            port: interactions,
            navigation: navigation,
            child: app(
              Column(
                children: [
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showRoomInvitations(context, module),
                      child: const Text('open'),
                    ),
                  ),
                  Expanded(child: RoomActivityPage(module: module)),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final name = find.text('合成房主 (Room_Handle)');
        final anchor = find.byKey(const Key('user-avatar-menu-anchor'));
        if (hasRef) {
          expect(anchor, findsOneWidget);
          await tester.tap(name);
          await tester.pumpAndSettle();
          expect(opened, [targets]);
        } else {
          expect(anchor, findsNothing);
          expect(find.textContaining('合成房主 (Room_Handle)'), findsOneWidget);
        }

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        final dialogAnchor = find.descendant(of: dialog, matching: anchor);
        if (hasRef) {
          expect(dialogAnchor, findsOneWidget);
          await tester.tap(find.descendant(of: dialog, matching: name));
          await tester.pumpAndSettle();
          expect(opened, [targets, targets]);
        } else {
          expect(dialogAnchor, findsNothing);
          expect(
            find.descendant(
              of: dialog,
              matching: find.textContaining('合成房主 (Room_Handle)'),
            ),
            findsOneWidget,
          );
          expect(opened, isEmpty);
        }
        expect(port.calls, 0);
        await tester.pumpWidget(const SizedBox());
        module.dispose();
      },
    );
  }

  test(
    'room invitation navigation rejects unrelated or ambiguous destinations',
    () {
      for (final route in [
        '/rooms/invitations',
        '/rooms/invitations?invitation=synthetic-invite',
      ]) {
        expect(isRoomInvitationDestination(route), isTrue);
      }
      for (final route in [
        '/rooms',
        'https://other.test/rooms/invitations',
        '//other.test/rooms/invitations',
        '/rooms/invitations?invitation=short',
        '/rooms/invitations?invitation=synthetic-invite&account=private',
        '/rooms/invitations?invitation=synthetic-invite&invitation=another-invite',
        '/rooms/invitations#extra',
      ]) {
        expect(isRoomInvitationDestination(route), isFalse, reason: route);
      }
    },
  );

  for (final scenario in ['current', 'expired', 'missing', 'joined']) {
    testWidgets(
      'targeted invitation $scenario is view-only until explicit confirmation',
      (tester) async {
        Map<String, Object?> invite(String id, String title) =>
            _invitation(id, title, expired: scenario == 'expired');
        final data =
            wire(current: scenario == 'joined' ? 'a' : null, rooms: [room('a')])
              ..['receivedInvitations'] = [
                if (scenario != 'missing') invite('synthetic-invite', '目标邀请'),
                invite('unrelated-invite', '其他邀请'),
              ];
        final port = InvitationPort()..result = ready(data);
        final module = PartyRoomsModule(port);
        await module.refresh();
        await tester.pumpWidget(
          app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showRoomInvitations(
                  context,
                  module,
                  invitationId: 'synthetic-invite',
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('invitation-card-unrelated-invite')),
          findsNothing,
        );
        expect(port.calls, 0);
        if (scenario == 'missing') {
          expect(find.textContaining('邀请已失效或已处理'), findsOneWidget);
          expect(find.widgetWithText(FilledButton, '加入房间'), findsNothing);
        } else {
          expect(
            find.byKey(const ValueKey('invitation-card-synthetic-invite')),
            findsOneWidget,
          );
          expect(find.text('测试房间 a'), findsOneWidget);
          final join = find.widgetWithText(FilledButton, '加入房间');
          expect(
            tester.widget<FilledButton>(join).onPressed != null,
            scenario == 'current',
          );
          if (scenario == 'current') {
            await tester.tap(join);
            await tester.pumpAndSettle();
            expect(port.calls, 0);
            await tester.tap(find.widgetWithText(OutlinedButton, '取消'));
            await tester.pumpAndSettle();
          } else {
            expect(
              find.text(scenario == 'expired' ? '邀请已过期。' : '你已在此房间中。'),
              findsOneWidget,
            );
          }
        }
        expect(port.calls, 0);
        await tester.pumpWidget(const SizedBox());
        module.dispose();
      },
    );
  }
}
