import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'room_lobby_test.dart' show LobbyFixture, finish, open, rooms;

const _window = Size(900, 560);

void main() {
  testWidgets('create shows missing path feedback above submit', (
    tester,
  ) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
    await open(tester, fixture, view: _window);
    await tester.tap(find.byKey(const Key('social-spaces-create')));
    await tester.pumpAndSettle();

    final title = find.byKey(const Key('space-room-title'));
    final scrollable = find.ancestor(
      of: title,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    expect(position.maxScrollExtent, greaterThan(0));

    final feedback = find.byKey(const Key('space-room-error'));
    final submit = find.byKey(const Key('space-room-submit'));
    expect(feedback, findsNothing);
    await tester.enterText(title, '新房');
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(fixture.named('socialSpaces.write'), isEmpty);
    expect(feedback.hitTestable(), findsOneWidget);
    expect(
      tester.widget<Text>(feedback).data,
      '选择 1–3 条玩法路径，附加标签最多 3 个，合计最多 5 个。',
    );
    expect(
      find.ancestor(of: feedback, matching: find.byType(SingleChildScrollView)),
      findsNothing,
    );
    final errorRect = tester.getRect(feedback);
    final submitRect = tester.getRect(submit);
    expect(errorRect.left, greaterThanOrEqualTo(0));
    expect(errorRect.right, lessThanOrEqualTo(_window.width));
    expect(errorRect.top, greaterThanOrEqualTo(0));
    expect(errorRect.bottom, lessThanOrEqualTo(_window.height));
    expect(submitRect.top - errorRect.bottom, inInclusiveRange(0, 80));
    await finish(tester, fixture);
  });

  testWidgets('large lobby feedback leaves the title and submit usable', (
    tester,
  ) async {
    const window = Size(480, 360);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
    await open(tester, fixture, view: window);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('social-spaces-create')));
    await tester.pumpAndSettle();

    final title = find.byKey(const Key('space-room-title'));
    final feedback = find.byKey(const Key('space-room-error'));
    final submit = find.byKey(const Key('space-room-submit'));
    await tester.enterText(title, '新房');
    await tester.tap(submit);
    await tester.pumpAndSettle();

    expect(fixture.named('socialSpaces.write'), isEmpty);
    expect(feedback, findsOneWidget);
    expect(
      tester.widget<Text>(feedback).data,
      '选择 1–3 条玩法路径，附加标签最多 3 个，合计最多 5 个。',
    );
    await Scrollable.ensureVisible(tester.element(feedback), alignment: 0.5);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(feedback.hitTestable(), findsOneWidget);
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
    expect(submit.hitTestable(), findsOneWidget);
    expect(
      (Offset.zero & window).intersect(tester.getRect(submit)),
      tester.getRect(submit),
    );
    await finish(tester, fixture);
  });
}
