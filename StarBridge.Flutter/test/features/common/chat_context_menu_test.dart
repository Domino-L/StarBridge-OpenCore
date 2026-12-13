import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_reply_widgets.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// Context menu step 1: chat messages use the shared right-click shell —
/// opens at the pointer, Copy first (the selection when there is one),
/// reply and @ next, then the sender's profile; Shift+F10 still works.
void main() {
  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  testWidgets('right-click opens at the pointer with copy, reply and the '
      'sender profile in groups', (t) async {
    final log = <String>[];
    await _pump(t, log);
    final text = t.getRect(find.text(_text));
    final at = text.topLeft + const Offset(30, 8);
    await _rightClick(t, at);

    final copy = t.getRect(find.byKey(const ValueKey('chat-menu-copy')));
    expect(copy.left, closeTo(at.dx, 12));
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('Ctrl+C'), findsOneWidget);
    expect(find.text('查看 北辰 的资料'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'starbridge-menu-divider',
            ),
      ),
      findsNWidgets(2),
    );

    await t.tap(find.byKey(const ValueKey('chat-menu-profile')));
    await t.pumpAndSettle();
    expect(log, ['profile']);

    await _rightClick(t, at);
    await t.tap(find.byKey(const ValueKey('chat-menu-copy')));
    await t.pumpAndSettle();
    expect(clipboard, [_text]);
  });

  testWidgets('with text selected, Copy becomes 复制所选 and copies only '
      'the selection', (t) async {
    await _pump(t, <String>[]);
    final editable = t.state<EditableTextState>(find.byType(EditableText));
    editable.userUpdateTextEditingValue(
      const TextEditingValue(
        text: _text,
        selection: TextSelection(baseOffset: 0, extentOffset: _text.length),
      ),
      SelectionChangedCause.drag,
    );
    await t.pump();
    // A right-click inside the selection keeps it.
    await _rightClick(t, t.getCenter(find.text(_text)));
    expect(find.text('复制所选'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('chat-menu-copy')));
    await t.pumpAndSettle();
    expect(clipboard, [_text]);
  });

  testWidgets('Shift+F10 on a focused message opens the menu', (t) async {
    await _pump(t, <String>[]);
    t
        .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
        .focusNode!
        .requestFocus();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
  });

  testWidgets('own messages and chats without profiles leave the profile '
      'item out', (t) async {
    await t.pumpWidget(
      scopedApp(
        const SizedBox(
          width: 600,
          child: ChatHoverActions(
            onReply: null,
            copyText: _text,
            child: ChatMentionText(_text),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.text(_text)));
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-profile')), findsNothing);
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsNothing);
  });
  testWidgets('the remembered selection is dropped when the menu closes '
      '(R1 P2-1)', (t) async {
    await _pump(t, <String>[]);
    t
        .state<EditableTextState>(find.byType(EditableText))
        .userUpdateTextEditingValue(
          const TextEditingValue(
            text: _text,
            selection: TextSelection(baseOffset: 0, extentOffset: _text.length),
          ),
          SelectionChangedCause.drag,
        );
    await t.pump();
    await _rightClick(t, t.getCenter(find.text(_text)));
    expect(find.text('复制所选'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    t
        .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
        .focusNode!
        .requestFocus();
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    expect(find.text('复制所选'), findsNothing);
  });

  testWidgets('hover shows no action buttons over the message, only a '
      'faint tint of the row (build113 feedback)', (t) async {
    await _pump(t, <String>[], mention: true);
    Color? tint() =>
        (t
                    .widget<DecoratedBox>(
                      find.byKey(const ValueKey('chat-message-hover')),
                    )
                    .decoration
                as BoxDecoration)
            .color;
    expect(tint(), Colors.transparent);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text(_text)));
    await t.pumpAndSettle();
    expect(find.byWidgetPredicate(_hoverButton), findsNothing);
    expect(find.text('回复'), findsNothing);
    expect(find.text('@ 提及'), findsNothing);
    final hovered = tint();
    final theme = Theme.of(t.element(find.text(_text)));
    expect(hovered, theme.hoverColor);
    expect(hovered!.a, lessThan(0.15), reason: 'A faint tint only.');
    await mouse.moveTo(const Offset(-100, -100));
    await t.pumpAndSettle();
    expect(tint(), Colors.transparent);
  });

  testWidgets('right-click, the context-menu key and a long press open the '
      'same menu: copy, reply, @, profile', (t) async {
    await _pump(t, <String>[], mention: true);
    const expected = ['copy', 'reply', 'mention', 'profile'];
    List<String> items() => [
      for (final id in expected)
        if (find.byKey(ValueKey('chat-menu-$id')).evaluate().isNotEmpty) id,
    ];

    await _rightClick(t, t.getCenter(find.text(_text)));
    expect(items(), expected);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    t
        .widget<Focus>(find.byKey(const ValueKey('chat-message-focus')))
        .focusNode!
        .requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(items(), expected);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();

    final at = t.getRect(find.text(_text)).topLeft + const Offset(20, 8);
    final finger = await t.startGesture(at, kind: PointerDeviceKind.touch);
    await t.pump(kLongPressTimeout + const Duration(milliseconds: 50));
    await finger.up();
    await t.pumpAndSettle();
    expect(items(), expected);
    expect(
      t.getRect(find.byKey(const ValueKey('chat-menu-copy'))).left,
      closeTo(at.dx, 12),
      reason: 'The long-press menu opens at the finger.',
    );
  });

  testWidgets('own messages: copy and reply only (no @, no profile)', (
    t,
  ) async {
    await t.pumpWidget(
      scopedApp(
        SizedBox(
          width: 600,
          child: ChatHoverActions(
            onReply: () {},
            copyText: _text,
            child: const ChatMentionText(_text),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.text(_text)));
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
    expect(find.byKey(const ValueKey('chat-menu-mention')), findsNothing);
    expect(find.byKey(const ValueKey('chat-menu-profile')), findsNothing);
  });

  testWidgets('trade chat bubbles in the in-game overlay keep the plain '
      'selectable text (R1 P1-1)', (t) async {
    Future<void> show(bool menu) async {
      await t.pumpWidget(
        scopedApp(
          SizedBox(
            width: 600,
            child: TradeChatBubble(const {
              'content': _text,
              'mine': false,
            }, contextMenu: menu),
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pumpAndSettle();
      await _rightClick(t, t.getCenter(find.text(_text)));
    }

    await show(false);
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsNothing);
    await show(true);
    expect(find.byKey(const ValueKey('chat-menu-copy')), findsOneWidget);
  });
}

const _text = '今晚九点集合';

Future<void> _pump(
  WidgetTester t,
  List<String> log, {
  bool mention = false,
}) async {
  await t.pumpWidget(
    scopedApp(
      SizedBox(
        width: 600,
        child: ChatHoverActions(
          onReply: () => log.add('reply'),
          onMention: mention ? () => log.add('mention') : null,
          copyText: _text,
          senderName: '北辰',
          onViewProfile: () => log.add('profile'),
          child: const ChatMentionText(_text),
        ),
      ),
      InteractionSuite.standard,
    ),
  );
  await t.pumpAndSettle();
}

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

bool _hoverButton(Widget w) =>
    w.key is ValueKey<String> &&
    (w.key! as ValueKey<String>).value.startsWith('chat-action-');
