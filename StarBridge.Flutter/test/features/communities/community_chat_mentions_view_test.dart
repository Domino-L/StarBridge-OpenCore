import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_chat_marks.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/features/common/chat_reply_widgets.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/communities/community_chat_controller.dart';
import 'package:starbridge_flutter/features/communities/community_chat_features.dart';
import 'package:starbridge_flutter/features/communities/community_chat_message_tile.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_reply_support.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import '../friends/social_layout_test.dart' show app;
import 'community_chat_mentions_test.dart' show FeaturedChat, FleetChat, row;
import 'community_workspace_test.dart' show workspacePayload;

/// Todo 60 presentation: quote box, mention highlight, candidates and the
/// menu overlay's display-only rendering. Independent of the menu overlay
/// compile switch: nothing here reads it.
/// Captures what the app puts on the clipboard (test platform channel).
List<String> mockClipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return copied;
}

void main() {
  testWidgets(
    'blocked fleet chat authors remain visible without a profile action',
    (tester) async {
      final port = FeaturedChat(CommunityChatFeatures.off);
      addTearDown(port.changes.close);
      final now = DateTime.utc(2026, 11, 30, 12);
      final message = CommunityChatMessage.parse(
        row({
          'senderCallsign': 'Blocked fleet pilot',
          'authorIdentityState': 'visible',
          'authorIdentityVersion': 'a' * 64,
          'identityObservedAtUtc': now.toIso8601String(),
          'identityValidUntilUtc': now
              .add(const Duration(seconds: 5))
              .toIso8601String(),
          'profileEntryAllowed': false,
        }),
        officialAuthors: true,
      );
      await tester.pumpWidget(
        app(
          CommunityChatMessageTile(
            port: port,
            targetRef: 'a' * 32,
            message: message,
          ),
        ),
      );
      await tester.pump();
      expect(message.authorIdentity?.visible, isTrue);
      expect(
        message.authorIdentity?.chatFields['profileEntryAllowed'],
        isFalse,
      );
      expect(find.text('Blocked fleet pilot'), findsOneWidget);
      expect(
        tester.widget<UserAvatarMenu>(find.byType(UserAvatarMenu)).target,
        isNull,
      );
      final actions = tester.widget<ChatHoverActions>(
        find.byType(ChatHoverActions),
      );
      expect(actions.onViewProfile, isNull);
      expect(actions.profileDisabledReason, '无法打开对方的个人页');
    },
  );

  testWidgets('quote box shows the neutral label without a sender', (
    tester,
  ) async {
    final port = FeaturedChat(CommunityChatFeatures.off);
    addTearDown(port.changes.close);
    final message = CommunityChatMessage.parse(
      row({
        'replyTo': {
          'isSelf': false,
          'excerpt': 'the original words',
          'available': false,
        },
      }),
    );
    await tester.pumpWidget(
      app(
        CommunityChatMessageTile(
          port: port,
          targetRef: 'a' * 32,
          message: message,
        ),
      ),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    expect(find.textContaining('成员'), findsOneWidget);
    expect(find.textContaining('the original words'), findsOneWidget);
    expect(find.byWidgetPredicate(_chatHoverButton), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-reply-quote')));
    await tester.pump();
    expect(find.text('原消息已不可查看'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mentions are highlighted and mentionsMe gets the gold frame', (
    tester,
  ) async {
    final port = FeaturedChat(CommunityChatFeatures.off);
    addTearDown(port.changes.close);
    final message = CommunityChatMessage.parse(
      row({
        'mentions': [
          {'memberRef': 'e' * 32, 'start': 3, 'length': 8, 'isSelf': true},
          {'memberRef': 'f' * 32, 'start': 16, 'length': 6, 'isSelf': false},
        ],
        'mentionsMe': true,
      }),
    );
    await tester.pumpWidget(
      app(
        CommunityChatMessageTile(
          port: port,
          targetRef: 'a' * 32,
          message: message,
        ),
      ),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-mentions-me')), findsOneWidget);
    final text = tester.widget<SelectableText>(
      find.descendant(
        of: find.byType(ChatMentionText),
        matching: find.byType(SelectableText),
      ),
    );
    final spans = (text.textSpan!.children!).cast<TextSpan>();
    expect(spans.map((s) => s.text).join(), 'hi @Example and @Other');
    final self = spans.firstWhere((s) => s.text == '@Example');
    final other = spans.firstWhere((s) => s.text == '@Other');
    expect(self.style?.backgroundColor, isNotNull);
    expect(other.style?.backgroundColor, isNull);
    expect(other.style?.color, isNotNull);
  });

  testWidgets('candidates show name only, never online state or location', (
    tester,
  ) async {
    final port = FeaturedChat(const CommunityChatFeatures(mentions: true));
    addTearDown(port.changes.close);
    final controller = CommunityChatController(port, 'a' * 32);
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.compose.refreshFeatures(port);
    final member = CommunityWorkspaceMember.parse({
      ...((workspacePayload()['members'] as List).single as Map)
          .cast<String, Object?>(),
      'isSelf': false,
      'online': true,
      'liveStatus': 'InGame',
      'lastOnlineDays': 3,
    });
    expect(member.location, isNotNull, reason: 'Fixture has a location.');
    final text = TextEditingController(text: '@示例');
    addTearDown(text.dispose);
    text.selection = const TextSelection.collapsed(offset: 3);
    final support = CommunityChatReplySupport(
      () => controller,
      text,
      {},
      ScrollController(),
      () => (port, null, 'a' * 32, () => [member]),
      () {},
    );
    await tester.pumpWidget(
      app(CommunityChatComposeExtras(model: controller, support: support)),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    final list = find.byKey(
      const ValueKey('community-chat-mention-candidates'),
    );
    expect(list, findsOneWidget);
    expect(
      find.descendant(of: list, matching: find.text('示例成员')),
      findsOneWidget,
    );
    for (final hidden in [
      member.location!,
      member.ship!,
      'InGame',
      '在线',
      '游戏中',
      '天前',
    ]) {
      expect(
        find.descendant(of: list, matching: find.textContaining(hidden)),
        findsNothing,
        reason: hidden,
      );
    }
    await tester.tap(
      find.byKey(ValueKey(('community-chat-mention', member.memberRef))),
    );
    await tester.pump();
    expect(text.text, '@示例成员 ');
    expect(controller.compose.mentions.single.memberRef, member.memberRef);
  });

  testWidgets('@ only for a member of the loaded roster, as a candidate', (
    tester,
  ) async {
    final port = FeaturedChat(const CommunityChatFeatures(mentions: true));
    addTearDown(port.changes.close);
    final controller = CommunityChatController(port, 'a' * 32);
    addTearDown(controller.dispose);
    await controller.refresh();
    await controller.compose.refreshFeatures(port);
    final message = controller.messages.first;
    final member = CommunityWorkspaceMember.parse({
      ...((workspacePayload()['members'] as List).single as Map)
          .cast<String, Object?>(),
      'memberRef': message.senderRef,
      'isSelf': false,
    });
    late BuildContext context;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    final text = TextEditingController();
    addTearDown(text.dispose);
    var roster = <CommunityWorkspaceMember>[];
    final support = CommunityChatReplySupport(
      () => controller,
      text,
      {},
      ScrollController(),
      () => (port, null, 'a' * 32, () => roster),
      () {},
    );
    expect(
      support.actionsFor(context, message).onMention,
      isNull,
      reason: 'A chat author outside the loaded roster gets no @.',
    );
    roster = [member];
    final mention = support.actionsFor(context, message).onMention;
    expect(mention, isNotNull);
    mention!();
    expect(text.text, '@示例成员 ', reason: 'The roster name, not the row name.');
    expect(controller.compose.mentions.single.memberRef, message.senderRef);
  });

  group('right-click menu (D67 Q3 甲)', () {
    Future<BuildContext> host(WidgetTester tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pump();
      return context;
    }

    Future<CommunityChatController> chat(FeaturedChat port) async {
      addTearDown(port.changes.close);
      final controller = CommunityChatController(port, 'a' * 32);
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.compose.refreshFeatures(port);
      return controller;
    }

    CommunityWorkspaceMember rosterMember(String memberRef) =>
        CommunityWorkspaceMember.parse({
          ...((workspacePayload()['members'] as List).single as Map)
              .cast<String, Object?>(),
          'memberRef': memberRef,
          'isSelf': false,
        });

    Future<void> show(
      WidgetTester tester,
      CommunityChatTileActions actions,
    ) async {
      await tester.pumpWidget(
        app(
          ChatHoverActions(
            onReply: actions.onReply,
            onMention: actions.onMention,
            copyText: 'message body',
            child: const Text('message body'),
          ),
        ),
      );
      await tester.pump();
    }

    const on = CommunityChatFeatures(mentions: true, replies: true);
    for (final (label, fleet, inRoster, mention) in [
      ('community, author in roster', false, true, true),
      ('community, author not in roster', false, false, false),
      ('main fleet', true, true, false),
    ]) {
      testWidgets('$label: ${mention ? 'reply and @' : 'reply only'}', (
        tester,
      ) async {
        final context = await host(tester);
        final controller = await chat(fleet ? FleetChat(on) : FeaturedChat(on));
        final message = controller.messages.first;
        final text = TextEditingController();
        addTearDown(text.dispose);
        final support = CommunityChatReplySupport(
          () => controller,
          text,
          {},
          ScrollController(),
          () => (
            controller.port,
            null,
            'a' * 32,
            () => inRoster ? [rosterMember(message.senderRef)] : const [],
          ),
          () {},
        );
        await show(tester, support.actionsFor(context, message));
        expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
        await tester.tap(
          find.text('message body'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
        expect(
          tester.getRect(find.byKey(const ValueKey('chat-menu-copy'))).top,
          lessThan(
            tester.getRect(find.byKey(const ValueKey('chat-menu-reply'))).top,
          ),
          reason: 'Copy is the first item.',
        );
        expect(
          find.byKey(const ValueKey('chat-menu-mention')),
          mention ? findsOneWidget : findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('chat-menu-reply')));
        await tester.pumpAndSettle();
        expect(controller.compose.reply?.messageRef, message.messageRef);
      });
    }

    testWidgets('keyboard: Shift+F10 on a focused message opens the menu', (
      tester,
    ) async {
      await tester.pumpWidget(
        app(
          ChatHoverActions(onReply: () {}, child: const Text('message body')),
        ),
      );
      await tester.pump();
      tester
          .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
          .focusNode!
          .requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-menu-mention')), findsNothing);
    });

    testWidgets('features off: the menu still copies, nothing else', (
      tester,
    ) async {
      final copied = mockClipboard(tester);
      final context = await host(tester);
      final controller = await chat(FeaturedChat(CommunityChatFeatures.off));
      final message = controller.messages.first;
      final text = TextEditingController();
      addTearDown(text.dispose);
      final support = CommunityChatReplySupport(
        () => controller,
        text,
        {},
        ScrollController(),
        () => (
          controller.port,
          null,
          'a' * 32,
          () => [rosterMember(message.senderRef)],
        ),
        () {},
      );
      final actions = support.actionsFor(context, message);
      expect(actions.onReply, isNull);
      expect(actions.onMention, isNull);
      await show(tester, actions);
      expect(find.byWidgetPredicate(_chatHoverButton), findsNothing);
      await tester.tap(
        find.text('message body'),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
      expect(find.byKey(const ValueKey('chat-menu-mention')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-menu-copy')));
      await tester.pumpAndSettle();
      expect(copied, ['message body']);
      // The keyboard path opens the same Copy-only menu.
      tester
          .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
          .focusNode!
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
    });
  });

  testWidgets('a kept-alive panel shown again reads the features again', (
    tester,
  ) async {
    final port = FeaturedChat(const CommunityChatFeatures(replies: true));
    addTearDown(port.changes.close);
    Future<void> show(bool visible) async {
      await tester.pumpWidget(
        app(
          TickerMode(
            enabled: visible,
            child: CommunityChatPanel(
              port: port,
              targetRef: 'a' * 32,
              name: 'Org',
              onBack: () {},
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await show(true);
    final opened = port.featureReads;
    expect(opened, greaterThanOrEqualTo(1));
    await show(false);
    expect(port.featureReads, opened, reason: 'Hidden: no read.');
    final held = port.heldFeatures = Completer();
    await show(true);
    expect(port.featureReads, opened + 1, reason: 'Shown again: read again.');
    expect(
      tester
          .widgetList<ChatHoverActions>(find.byType(ChatHoverActions))
          .every((w) => w.onReply == null),
      isTrue,
      reason: 'No reply action until the fresh answer.',
    );
    held.complete(const CommunityChatFeatures(replies: true));
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widgetList<ChatHoverActions>(find.byType(ChatHoverActions))
          .any((w) => w.onReply != null),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('attachment-only message: Copy-only menu when features are off', (
    tester,
  ) async {
    final copied = mockClipboard(tester);
    final port = FeaturedChat(CommunityChatFeatures.off);
    addTearDown(port.changes.close);
    final message = CommunityChatMessage.parse(
      row({'text': '', 'hasAttachment': true}),
    );
    await tester.pumpWidget(
      app(
        CommunityChatMessageTile(
          port: port,
          targetRef: 'a' * 32,
          message: message,
        ),
      ),
    );
    await tester.pump();
    tester
        .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
        .focusNode!
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
    expect(find.byKey(const ValueKey('chat-menu-mention')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-menu-copy')));
    await tester.pumpAndSettle();
    expect(copied, ['']);
  });

  testWidgets('menu overlay shows highlight and quote but no reply action', (
    tester,
  ) async {
    final marks = MenuChatMarks.parse({
      'mentions': [
        {'start': 3, 'length': 8, 'self': true},
        {'start': 'bad', 'length': 2},
      ],
      'mentionsMe': true,
      'reply': {'self': false, 'excerpt': 'quoted text', 'available': true},
    })!;
    expect(marks.mentions, hasLength(1));
    await tester.pumpWidget(
      app(MenuChatMarkedText(text: 'hi @Example', marks: marks)),
    );
    // AppStringsDelegate loads asynchronously: the first frame is empty.
    await tester.pump();
    expect(find.byKey(const ValueKey('chat-mentions-me')), findsOneWidget);
    expect(find.textContaining('quoted text'), findsOneWidget);
    expect(find.textContaining('成员'), findsOneWidget);
    expect(find.byType(ChatHoverActions), findsNothing);
    expect(find.byWidgetPredicate(_chatHoverButton), findsNothing);
    expect(find.byKey(const ValueKey('chat-reply-strip')), findsNothing);
    expect(MenuChatMarks.parse({'mentions': 'x', 'reply': 5}), isNull);
  });
}

/// The hover buttons were removed (build113 feedback): none may come back.
bool _chatHoverButton(Widget w) =>
    w.key is ValueKey<String> &&
    (w.key! as ValueKey<String>).value.startsWith('chat-action-');
