import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/messages_unread.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

class _ChatPort implements MarketplaceChatPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final read = Completer<MarketRow>();
  final unread = Completer<MarketRow>();
  Completer<MarketRow>? conversations;
  bool supported = true;
  int reads = 0, pending = 3;

  @override
  bool get chatSupported => supported;

  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) async {
    if (operation == 'read') reads++;
    return switch (operation) {
      'conversations' =>
        conversations?.future ??
            {
              'rows': [
                {'ref': 'peer', 'unread': pending},
              ],
            },
      'read' => read.future,
      'unread' => unread.future,
      'history' => {
        'rows': [
          for (var id = 1; id <= 3; id++)
            {'id': id, 'mine': false, 'content': 'fixture $id'},
        ],
      },
      _ => <String, Object?>{},
    };
  }
}

void main() {
  testWidgets(
    'top-bar messages reflect both unread sources (menu: $menuOverlayEnabled)',
    (tester) async {
      final port = _ChatPort();
      final trade = MarketplaceChatController(port);
      final direct = ValueNotifier<int>(0);
      addTearDown(() => unawaited(port.pushes.close()));
      addTearDown(trade.dispose);
      addTearDown(() => trade.setVisible(false));
      addTearDown(direct.dispose);
      final messages = FeatureDescriptor(
        id: 'messages',
        route: '/messages',
        labelKey: 'navigation.messages',
        descriptionKey: 'navigation.messages.description',
        icon: StarBridgeIconSemantic.messages,
        navigationRegion: NavigationRegion.topBar,
        order: 0,
        attentionCount: composeMessagesUnread(direct, trade),
        buildDestination: (_) => const SizedBox.shrink(),
      );
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: TopBarActions(
              descriptors: [messages],
              accountMenuDestinations: const [],
              projection: InMemoryShellChrome.disconnectedProjection,
              mode: ShellLayoutMode.compact,
              onSelect: (_) {},
              onAccountLogin: () {},
              onAccountLogout: () {},
              onAccountIssueAction: () {},
            ),
          ),
          InteractionSuite.scan,
        ),
      );

      final badge = find.byKey(const ValueKey('activity-messages'));
      // No badge is drawn at 0.
      int count() => badge.evaluate().isEmpty
          ? 0
          : tester.widget<AttentionBadge>(badge).count;
      expect(count(), 0);
      await trade.loadConversations();
      port.pushes.add({'kind': 'unread', 'count': 3});
      await tester.pump();
      expect(count(), 3);
      expect(find.text('3'), findsOneWidget);

      direct.value = 2;
      await tester.pump();
      expect(count(), 5);
      trade.setVisible(true);
      final opening = trade.open('peer');
      await tester.pump();
      await opening;
      expect(port.reads, 0, reason: 'FIX8 open only loads and subscribes');
      expect(trade.openConversation?['unread'], 3);
      expect(count(), 5);
      expect(trade.thread, hasLength(3));
      trade.activity.captureRender(trade.thread)();
      trade.activity.userActivity();
      await tester.pump();
      expect(port.reads, 1, reason: 'a real operation owns the read');
      expect(count(), 5, reason: 'the read is not confirmed yet');
      port.pending = 0;
      port.read.complete({'confirmed': true});
      await tester.pump();
      expect(trade.openConversation?['unread'], 0);
      // FIX10: keep the last total until SCM returns the authoritative count;
      // clearing an old directory row cannot deduct from that total.
      await tester.pump();
      expect(count(), 5);

      port.unread.complete({'count': 1});
      await tester.pump();
      expect(trade.serverUnread, 1);
      expect(trade.unread, 1);
      expect(trade.unreadValue.value, 1);
      expect(messages.attentionCount!.value, 3);
      // The async total response schedules the badge's next frame.
      await tester.pump();
      expect(count(), 3);
      expect(port.reads, 1);
      final staleDetachedRead = trade.captureUnreadQuery();
      port.pushes.add({'kind': 'unread', 'count': 4});
      staleDetachedRead(9);
      await tester.pump();
      expect(count(), 6);
      trade.captureUnreadQuery()(0);
      await tester.pump();
      expect(count(), 2);
      // Unsupported trade chat: its count is left out while it still holds 4.
      port.pushes.add({'kind': 'unread', 'count': 4});
      await tester.pump();
      expect(count(), 6);
      port.supported = false;
      direct.value = 3;
      await tester.pump();
      expect(trade.unreadValue.value, 4);
      expect(count(), 3);
      trade.setVisible(false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'a newer total query beats an older one; negative counts never subtract',
    () async {
      final port = _ChatPort();
      final trade = MarketplaceChatController(port);
      addTearDown(port.pushes.close);
      addTearDown(trade.dispose);
      final older = trade.captureUnreadQuery();
      final newer = trade.captureUnreadQuery();
      newer(0);
      older(3);
      expect(
        trade.unread,
        0,
        reason: 'the older answer arrived after the newer one',
      );
      final direct = ValueNotifier<int>(-2);
      addTearDown(direct.dispose);
      port.pushes.add({'kind': 'unread', 'count': 1});
      expect(composeMessagesUnread(direct, trade)!.value, 1);
    },
  );

  test('direct-only unread is clamped and keeps listening', () {
    expect(composeMessagesUnread(null, null), isNull);
    final direct = ValueNotifier<int>(-2);
    addTearDown(direct.dispose);
    final unread = composeMessagesUnread(direct, null)!;
    expect(unread.value, 0);
    int? observed;
    void listener() => observed = unread.value;
    unread.addListener(listener);
    direct.value = 2;
    expect(observed, 2);
    unread.removeListener(listener);
    direct.value = -1;
    expect(unread.value, 0);
    expect(observed, 2);
  });

  test('a read during the list load clears a row absent locally', () async {
    final port = _ChatPort();
    final trade = MarketplaceChatController(port);
    addTearDown(port.pushes.close);
    addTearDown(trade.dispose);
    port.conversations = Completer<MarketRow>();
    final loading = trade.loadConversations();
    port.unread.complete({'count': 0});
    trade.captureRead('peer')();
    port.conversations!.complete({
      'rows': [
        {'ref': 'peer', 'unread': 3},
        {'ref': 'other', 'unread': -1},
      ],
    });
    await loading;
    expect(trade.conversations.first['unread'], 0);
    expect(trade.unread, 0, reason: 'a negative row never cancels unread');
  });

  for (final snapshotUnread in [3, 0]) {
    test(
      'late list with $snapshotUnread unread preserves a post-read message',
      () async {
        final port = _ChatPort();
        final trade = MarketplaceChatController(port);
        addTearDown(port.pushes.close);
        addTearDown(trade.dispose);
        await trade.loadConversations();
        port.conversations = Completer<MarketRow>();
        final loading = trade.loadConversations();
        port.unread.complete({'count': 1});
        trade.captureRead('peer')();
        port.pushes.add({
          'kind': 'message',
          'ref': 'peer',
          'message': {'id': 77, 'mine': false, 'content': 'new'},
        });
        port.conversations!.complete({
          'rows': [
            {'ref': 'peer', 'unread': snapshotUnread},
          ],
        });
        await loading;
        expect(trade.conversations.first['unread'], 1);
      },
    );
  }
}
