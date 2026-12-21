import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';
import 'package:starbridge_flutter/features/party_rooms/room_feedback.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitation_dialog.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'party_rooms_test.dart' show ready, room, wire;
import 'room_management_test.dart' show InvitationPort;

const _window = Size(900, 560);

Future<InvitationPort> _openInvitations(
  WidgetTester tester,
  Size window,
) async {
  size(tester, window);
  final expiresAt = DateTime.now().add(const Duration(days: 1));
  final directory = wire(rooms: [room('a')])
    ..['receivedInvitations'] = [
      for (var i = 0; i < 8; i++)
        {
          'invitationId': 'synthetic-invite-$i',
          'roomId': 'a',
          'roomTitle': '测试房间 a',
          'inviterCallsign': '合成房主',
          'inviterGameId': '',
          'recipientCallsign': '合成成员',
          'recipientGameId': '',
          'expiresAt': expiresAt.toIso8601String(),
        },
    ];
  final port = InvitationPort()..result = ready(directory);
  final module = PartyRoomsModule(port);
  addTearDown(module.dispose);
  await module.refresh();
  await tester.pumpWidget(
    app(
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showRoomInvitations(context, module),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return port;
}

void main() {
  testWidgets('invitation decline error stays above Done', (tester) async {
    final port = await _openInvitations(tester, _window);
    final scrollable = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));
    final feedback = find.byType(RoomFeedback);
    expect(feedback, findsNothing);

    final decline = find.descendant(
      of: find.byKey(const ValueKey('invitation-card-synthetic-invite-0')),
      matching: find.text('拒绝'),
    );
    await tester.ensureVisible(decline);
    await tester.tap(decline);
    port.pendingCommand.complete(
      const RoomCommandResult('rejected', error: 'forbidden'),
    );
    await tester.pumpAndSettle();

    expect(port.calls, 1);
    final message = find.descendant(
      of: feedback,
      matching: find.text('当前账号无权执行此操作。'),
    );
    expect(message.hitTestable(), findsOneWidget);
    expect(
      find.ancestor(of: feedback, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
    final messageRect = tester.getRect(message);
    final done = find.widgetWithText(OutlinedButton, '完成');
    expect(done.hitTestable(), findsOneWidget);
    final doneRect = tester.getRect(done);
    expect(messageRect.left, greaterThanOrEqualTo(0));
    expect(messageRect.right, lessThanOrEqualTo(_window.width));
    expect(messageRect.top, greaterThanOrEqualTo(0));
    expect(messageRect.bottom, lessThanOrEqualTo(_window.height));
    expect(doneRect.top - messageRect.bottom, inInclusiveRange(0, 80));

    await tester.tap(done);
    await tester.pumpAndSettle();
  });

  testWidgets(
    'large invitation feedback leaves the first card and Done usable',
    (tester) async {
      const window = Size(480, 360);
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final port = await _openInvitations(tester, window);
      final decline = find.descendant(
        of: find.byKey(const ValueKey('invitation-card-synthetic-invite-0')),
        matching: find.text('拒绝'),
      );
      await Scrollable.ensureVisible(tester.element(decline), alignment: 0.5);
      await tester.tap(decline);
      port.pendingCommand.complete(
        const RoomCommandResult('rejected', error: 'tagsRequired'),
      );
      await tester.pumpAndSettle();

      expect(port.calls, 1);
      final message = find.descendant(
        of: find.byType(RoomFeedback),
        matching: find.text('选择 1–3 条玩法路径，附加标签最多 3 个，合计最多 5 个。'),
      );
      expect(message, findsOneWidget);
      await Scrollable.ensureVisible(tester.element(message), alignment: 0.5);
      await Scrollable.ensureVisible(tester.element(decline), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(message.hitTestable(), findsOneWidget);
      expect(decline.hitTestable(), findsOneWidget);
      final done = find.widgetWithText(OutlinedButton, '完成');
      expect(done.hitTestable(), findsOneWidget);
      expect(
        (Offset.zero & window).intersect(tester.getRect(done)),
        tester.getRect(done),
      );
      await tester.tap(decline);
      await tester.pumpAndSettle();
      expect(port.calls, 2);
    },
  );
}
