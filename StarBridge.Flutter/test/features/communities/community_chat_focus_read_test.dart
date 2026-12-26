import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/chat_receipt_scope.dart';
import 'package:starbridge_flutter/features/communities/community_chat_controller.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';

import '../../_support/official_fleet_motion_helpers.dart' show scopedApp;
import 'community_chat_controller_test.dart' show FakeChat, page;

void main() {
  for (final publish in [true, false]) {
    testWidgets('organization focus is scoped, publish=$publish', (
      tester,
    ) async {
      final port = FakeChat()..next = page([10, 12], latest: 12, older: false);
      final model = CommunityChatController(port, 'a' * 32);
      final other = CommunityChatController(port, 'a' * 32);
      await other.enter();
      other.renewVerifiedReference('b' * 32);
      expect(other.unreadCount, 2);
      addTearDown(port.changes.close);
      addTearDown(model.dispose);
      addTearDown(other.dispose);
      var allowed = false;
      await tester.pumpWidget(scopedApp(
        ChatReceiptScope(
          allowed: () => allowed,
          child: CommunityChatPanel(
            port: port,
            controller: model,
            targetRef: model.targetRef,
            name: 'Example',
            onBack: () {},
          ),
        ),
        InteractionSuite.standard,
      ));
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byKey(const ValueKey('community-chat-input')),
        matching: find.byType(EditableText),
      );
      void checkUnread() {
        expect(port.receipts, isEmpty);
        expect(model.unreadCount, 2);
      }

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
      allowed = publish;
      await tester.tap(editor);
      expect(port.receipts, publish ? [12] : isEmpty);
      await tester.pumpAndSettle();
      await tester.tap(editor);
      await tester.pumpAndSettle();
      expect(port.receipts, publish ? [12] : isEmpty);
      expect(model.displayedReadThrough, 12);
      expect(model.confirmedReadThrough, publish ? 12 : 0);
      expect(model.unreadCount, 0);
      expect(other.displayedReadThrough, 0);
      expect(other.unreadCount, 2);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
