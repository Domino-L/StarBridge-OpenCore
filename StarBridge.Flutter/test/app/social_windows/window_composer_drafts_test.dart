import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/shared/conversation_drafts.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/social_spaces/social_space_conversation.dart';

import '../../features/marketplace/marketplace_trade_chat_view_test.dart'
    as trade;
import '../../features/social_spaces/social_spaces_page_test.dart' as group;
import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'window_drafts_test.dart' show DraftClient;

Widget app(ConversationDrafts drafts, Widget child) => scopedApp(
  ConversationDraftScope(
    drafts: drafts,
    child: Scaffold(body: child),
  ),
  InteractionSuite.scan,
);

void main() {
  setUpAll(loadFonts);
  for (final fail in [false, true]) {
    testWidgets('trade window composer persists order and send fail=$fail', (
      t,
    ) async {
      size(t, const Size(1000, 800));
      final client = DraftClient(WindowDraftStore(null), 'A');
      final port = trade.ChatPort()..sendStatus = fail ? 'rejected' : 'sent';
      final controller = MarketplaceChatController(port);
      await controller.open('p1');
      Future<void> mount() async {
        await t.pumpWidget(
          app(client, TradeChatComposer(controller, enabled: true)),
        );
        await t.pumpAndSettle();
      }

      await mount();
      controller.attachment = const MarketChatAttachment('order-1', 'Order');
      await t.enterText(
        find.byKey(const Key('trade-chat-input')),
        'trade draft',
      );
      await client.flush();
      await t.pumpWidget(const SizedBox());
      controller.attachment = null;
      await mount();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('trade-chat-input')))
            .controller!
            .text,
        'trade draft',
      );
      expect(controller.attachment?.orderNumber, 'order-1');
      await t.tap(find.byKey(const Key('trade-chat-send')));
      await t.pumpAndSettle();
      expect(
        (await client.read('trade:p1'))['text'],
        fail ? 'trade draft' : null,
      );
      if (fail) {
        await t.enterText(find.byKey(const Key('trade-chat-input')), '');
        expect(await client.read('trade:p1'), isEmpty);
      }
      await client.flush();
      await t.pumpWidget(const SizedBox());
      controller.dispose();
      await port.pushes.close();
    });
  }
  for (final fail in [false, true]) {
    testWidgets(
      'group window draft flushes before switching; send fail=$fail',
      (t) async {
        size(t, const Size(1000, 800));
        final fixture = group.SpaceFixture(
          deniedOperation: fail ? 'send' : null,
        );
        addTearDown(fixture.close);
        final groups = MessageGroups(fixture.session);
        final client = DraftClient(WindowDraftStore(null), 'A');
        Widget page() => app(
          client,
          MessageGroupsScope(
            groups: groups,
            child: ListenableBuilder(
              listenable: groups,
              builder: (_, _) => groups.selected == null
                  ? const SizedBox()
                  : SpaceConversation(
                      model: groups.chat,
                      space: groups.selected!,
                      showBack: false,
                    ),
            ),
          ),
        );
        await t.pumpWidget(page());
        groups.setVisible(true);
        await t.pumpAndSettle();
        groups.open(groups.groups.first);
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('social-spaces-draft')),
          'group draft',
        );
        expect(await groups.confirmLeave!(), isTrue);
        expect(find.byType(Dialog), findsNothing);
        groups.close();
        await t.pumpAndSettle();
        groups.open(groups.groups.first);
        await t.pumpAndSettle();
        final input = t.widget<TextField>(
          find.byKey(const Key('social-spaces-draft')),
        );
        expect(input.controller!.text, 'group draft');
        final key = 'group:${groups.selected!.ref.key}';
        await t.tap(find.byKey(const Key('social-spaces-send')));
        await t.pumpAndSettle();
        // User 12-13: the text leaves the box at once; a failed send waits
        // as the user's own bubble with retry, not in the draft.
        expect((await client.read(key))['text'], isNull);
        expect(
          find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'chat-send-retry-',
                ) &&
                !(w.key! as ValueKey<String>).value.contains('alert'),
          ),
          fail ? findsOneWidget : findsNothing,
        );
        if (fail) {
          await t.enterText(find.byKey(const Key('social-spaces-draft')), '');
          expect(await client.read(key), isEmpty);
        }
        await client.flush();
        await t.pumpWidget(const SizedBox());
        groups.dispose();
        await t.pump();
      },
      timeout: const Timeout(Duration(seconds: 45)),
    );
  }
}
