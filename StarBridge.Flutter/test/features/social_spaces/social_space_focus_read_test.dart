import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/chat_receipt_scope.dart';
import 'package:starbridge_flutter/features/social_spaces/social_space_conversation.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';

import '../../_support/official_fleet_motion_helpers.dart';
import 'social_spaces_page_test.dart' show SpaceFixture, action, openPage, partyKey;

void main() {
  testWidgets('private Core focus advances only the display cursor', (
    tester,
  ) async {
    final fixture = SpaceFixture();
    addTearDown(fixture.close);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    size(tester, const Size(1280, 880));
    await tester.pumpWidget(scopedApp(
      ChatReceiptScope(
        allowed: () => false,
        child: SocialSpacesPage(session: fixture.session),
      ),
      InteractionSuite.standard,
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();
    final model = tester.widget<SpaceConversation>(
      find.byType(SpaceConversation),
    ).model;
    final confirmed = model.lastRead;
    expect(model.unreadShown, isTrue);
    final editor = find.descendant(
      of: action('draft'),
      matching: find.byType(EditableText),
    );
    await tester.tap(editor);
    await tester.pumpAndSettle();
    expect(model.unreadShown, isFalse);
    expect(model.displayedRead, 3);
    expect(model.lastRead, confirmed);
    expect(fixture.operations('markRead'), isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Core editor reads only the selected room through loaded history', (
    tester,
  ) async {
    final fixture = SpaceFixture();
    addTearDown(fixture.close);
    await openPage(tester, fixture);
    await tester.tap(find.text('训练组队'));
    await tester.pumpAndSettle();
    final editor = find.descendant(
      of: action('draft'),
      matching: find.byType(EditableText),
    );
    void checkUnread() => expect(fixture.operations('markRead'), isEmpty);

    final focus = tester.widget<EditableText>(editor).focusNode;
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    checkUnread();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      await tester.tap(editor);
      await tester.pump();
      checkUnread();
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pumpAndSettle();
    checkUnread();
    await tester.tap(editor);
    await tester.pumpAndSettle();
    await tester.tap(editor);
    await tester.pumpAndSettle();
    final read = fixture.operations('markRead').single;
    expect(read.payload['kind'], 'PARTY');
    expect(read.payload['spaceKey'], partyKey);
    expect(read.payload['through'], 3);
    await tester.pumpWidget(const SizedBox());
  });
}
