import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_feedback.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3et_test.dart'
    show RoomFormPort, formData, primary, roomFormHome;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const _window = Size(900, 560);

Future<RoomFormPort> _openDialog(
  WidgetTester tester,
  String kind, {
  Size window = _window,
}) async {
  size(tester, window);
  final port = RoomFormPort()..result = await formData();
  final module = PartyRoomsModule(port);
  addTearDown(module.dispose);
  await module.refresh();
  await tester.pumpWidget(
    scopedApp(roomFormHome(module, kind), InteractionSuite.glow),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('room-form-open')));
  await tester.pumpAndSettle();
  return port;
}

void _expectFeedbackAboveSubmit(WidgetTester tester, String message) {
  final feedback = find.byType(RoomFeedback);
  final text = find.descendant(of: feedback, matching: find.text(message));
  expect(text.hitTestable(), findsOneWidget);
  expect(
    find.ancestor(of: feedback, matching: find.byType(SingleChildScrollView)),
    findsNothing,
  );
  final errorRect = tester.getRect(text);
  final submitRect = tester.getRect(primary());
  expect(errorRect.top, greaterThanOrEqualTo(0));
  expect(errorRect.bottom, lessThanOrEqualTo(_window.height));
  expect(errorRect.bottom, lessThanOrEqualTo(submitRect.top));
  expect(submitRect.top - errorRect.bottom, lessThanOrEqualTo(80));
}

void main() {
  testWidgets('create shows missing path feedback above the button', (
    tester,
  ) async {
    final port = await _openDialog(tester, 'create');
    final scrollable = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable.first).position;
    expect(position.maxScrollExtent, greaterThan(0));

    await tester.enterText(
      find.byKey(const Key('room-create-title')),
      'Crew room',
    );
    await tester.tap(primary());
    await tester.pumpAndSettle();

    expect(port.calls, 0);
    _expectFeedbackAboveSubmit(tester, '选择 1–3 条玩法路径，附加标签最多 3 个，合计最多 5 个。');
  });

  testWidgets('join by code shows empty code feedback above the button', (
    tester,
  ) async {
    final port = await _openDialog(tester, 'join');
    await tester.tap(primary());
    await tester.pumpAndSettle();

    expect(port.calls, 0);
    _expectFeedbackAboveSubmit(tester, '请输入房间码。');
  });

  testWidgets('large room feedback leaves the title and submit usable', (
    tester,
  ) async {
    const window = Size(480, 360);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final port = await _openDialog(tester, 'create', window: window);
    final title = find.byKey(const Key('room-create-title'));
    await tester.enterText(title, 'Crew room');
    await tester.tap(primary());
    await tester.pumpAndSettle();

    expect(port.calls, 0);
    final message = find.descendant(
      of: find.byType(RoomFeedback),
      matching: find.text('选择 1–3 条玩法路径，附加标签最多 3 个，合计最多 5 个。'),
    );
    expect(message, findsOneWidget);
    await Scrollable.ensureVisible(tester.element(message), alignment: 0.5);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(message.hitTestable(), findsOneWidget);
    expect(title.hitTestable(), findsOneWidget);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: title, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );

    expect(primary().hitTestable(), findsOneWidget);
    expect(
      (Offset.zero & window).intersect(tester.getRect(primary())),
      tester.getRect(primary()),
    );
  });
}
