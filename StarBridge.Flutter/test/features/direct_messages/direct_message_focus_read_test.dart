import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/chat_receipt_scope.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_composer.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';

import '../../_support/official_fleet_motion_helpers.dart' show scopedApp;
import 'direct_message_receipts_test.dart' show Receipts;

final class _Chat extends Receipts implements DirectMessageSender {
  @override
  bool get supportsSending => true;

  @override
  Future<DirectSendResult> send(String ref, String text, String clientMessageId) =>
      example.send(ref, text, clientMessageId);
}

void main() {
  for (final publish in [true, false]) {
    testWidgets('direct focus reads only loaded incoming, publish=$publish', (
      tester,
    ) async {
      final port = _Chat();
      final model = DirectMessagesModule(port);
      addTearDown(model.dispose);
      await model.refresh();
      await model.open(model.rows.first);
      // Isolate focus from the normal first-frame visible-message receipts.
      var allowed = false;
      await tester.pumpWidget(scopedApp(
        ChatReceiptScope(
          allowed: () => allowed,
          child: DirectMessagesPage(
            createPort: () => port,
            sharedModule: model,
            onBack: () {},
          ),
        ),
        InteractionSuite.standard,
      ));
      await tester.pumpAndSettle();
      final editor = find.descendant(
        of: find.byType(DirectMessageComposer),
        matching: find.byType(EditableText),
      );
      void checkUnread() {
        expect(port.calls, isEmpty);
        expect(model.selected?.unread, 2);
        expect(model.rows.last.unread, 1);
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
      expect(port.calls, publish ? [59] : isEmpty);
      await tester.pumpAndSettle();
      await tester.tap(editor);
      await tester.pumpAndSettle();
      expect(port.calls, publish ? [59] : isEmpty);
      expect(model.selected?.unread, 0);
      expect(model.rows.first.unread, 0);
      expect(model.rows.last.unread, 1);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
