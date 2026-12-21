// D543 (方向 A 清晰回执) board captures: the real organization chat panel,
// focus → typing → send → "发送中…" → "✓ 已发送". PNGs and video frames only
// when STARBRIDGE_TEST_VISUAL_DIR is set; the flow assertions always run.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_workspace_frame.dart';
import 'package:starbridge_flutter/features/communities/community_chat_controller.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/communities/community_chat_send_port.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'community_chat_controller_test.dart' show FakeChat;

final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';
const _w = 1000.0, _h = 600.0;
const _draft = '收到，五分钟后出发';

CommunityChatPage _page({
  String? ownRequest,
  List<String> earlierOwn = const [],
  bool reply = false,
  bool nothingNew = false,
  bool bySequence = false,
  String ownText = _draft,
}) {
  final clock = DateTime.now().toUtc();
  final now = '${clock.toIso8601String().substring(0, 19)}Z';
  Map<String, Object?> row(
    int sequence,
    String text, {
    String? request,
    bool self = false,
  }) => {
    'sequence': sequence,
    'messageRef': sequence.toRadixString(16).padLeft(32, '0'),
    'senderRef': (request == null && !self ? 'd' : 'e') * 32,
    'senderCallsign': request == null && !self ? 'Domino' : '多米诺',
    'senderGameId': '',
    'senderRoleTitle': '成员',
    'senderRoleColor': '#29AFFF',
    'text': text,
    'createdAt': now,
    'isSelf': self || request != null,
    'localRequestId': request,
    'hasAvatar': false,
    'hasAttachment': false,
  };
  return CommunityChatPage.parse({
    'schemaVersion': 1,
    'targetRef': 'a' * 32,
    'unreadCount': 0,
    'latestSequence':
        10 + earlierOwn.length + (ownRequest == null ? 0 : 1) + (reply ? 1 : 0),
    // A read after a send returns only what is new.
    'oldestSequence': nothingNew
        ? 0
        : ownRequest == null
        ? 10
        : 11 + earlierOwn.length,
    'canSend': true,
    'hasOlder': false,
    'serverTime': now,
    'messages': [
      if (ownRequest == null && !nothingNew) ...[
        row(10, '到了，在空间站外围等你。'),
        for (final (i, request) in earlierOwn.indexed)
          row(11 + i, '先发一句', request: request),
      ],
      if (ownRequest != null)
        row(
          11 + earlierOwn.length,
          ownText,
          request: bySequence ? null : ownRequest,
          self: true,
        ),
      if (reply) row(12 + earlierOwn.length, '好，等你。'),
    ],
  });
}

Widget _app(
  GlobalKey boundary,
  FakeChat port,
  CommunityChatController controller, {
  bool reduceMotion = false,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('zh', 'CN'),
  ),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(_w, _h),
      disableAnimations: reduceMotion,
    ),
    child: RepaintBoundary(
      key: boundary,
      child: Scaffold(
        body: OrganizationWorkspaceSurface(
          child: CommunityChatPanel(
            port: port,
            controller: controller,
            targetRef: 'a' * 32,
            name: '1234',
            onBack: () {},
          ),
        ),
      ),
    ),
  ),
);

/// Mounts the panel, sends [text] with Enter and returns the held send.
Future<(FakeChat, CommunityChatController, Completer<CommunityChatSendOutcome>)>
_sendOne(
  WidgetTester tester, {
  List<String> earlierOwn = const [],
  bool reduceMotion = false,
}) async {
  tester.view.physicalSize = const Size(_w, _h);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final port = FakeChat()..next = _page(earlierOwn: earlierOwn);
  final held = port.heldSend = Completer<CommunityChatSendOutcome>();
  final controller = CommunityChatController(port, 'a' * 32, localEcho: true);
  addTearDown(() async {
    controller.dispose();
    await port.changes.close();
  });
  await tester.pumpWidget(
    _app(GlobalKey(), port, controller, reduceMotion: reduceMotion),
  );
  await tester.pump();
  await tester.pumpAndSettle();
  port.next = _page(earlierOwn: earlierOwn, nothingNew: true);
  await tester.enterText(find.byType(TextField).first, _draft);
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  // The rise starts on the next frame; let it finish before measuring.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return (port, controller, held);
}

const _noteKey = Key('community-chat-send-note');

Future<void> _confirm(
  WidgetTester tester,
  FakeChat port,
  Completer<CommunityChatSendOutcome> held, {
  List<String> earlierOwn = const [],
  bool reply = false,
  bool bySequence = false,
}) async {
  port.next = _page(
    ownRequest: port.sends.last.requestId,
    earlierOwn: earlierOwn,
    reply: reply,
    bySequence: bySequence,
  );
  held.complete(
    CommunityChatSendOutcome('accepted', sequence: 11 + earlierOwn.length),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  setUpAll(loadFonts);

  testWidgets('D543 A: send shows 发送中… then ✓ 已发送 under the bubble', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(_w, _h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final port = FakeChat()..next = _page();
    final held = port.heldSend = Completer<CommunityChatSendOutcome>();
    final controller = CommunityChatController(port, 'a' * 32, localEcho: true);
    addTearDown(() async {
      controller.dispose();
      await port.changes.close();
    });
    final boundary = GlobalKey();
    await tester.pumpWidget(_app(boundary, port, controller));
    await tester.pump();
    await tester.pumpAndSettle();
    port.next = _page(nothingNew: true);

    var frame = 0;
    Future<void> shoot([String? still]) async {
      expect(tester.takeException(), isNull);
      if (_dir.isEmpty) return;
      await tester.runAsync(() async {
        final box =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        for (final (name, ratio) in [
          ('frames/f${(frame++).toString().padLeft(4, '0')}', 1.0),
          if (still != null) (still, 2.0),
        ]) {
          final image = await box.toImage(pixelRatio: ratio);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('$_dir/$name.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(data!.buffer.asUint8List());
          image.dispose();
        }
      });
    }

    Future<void> run(int ms, [Map<int, String> stills = const {}]) async {
      for (var at = 0; at < ms; at += 50) {
        await shoot(stills[at]);
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    final field = find.byType(TextField).first;
    await run(300, {0: 'a-1-idle'});
    await tester.tap(field);
    await tester.pump();
    await run(300, {200: 'a-2-focus'});
    for (var i = 1; i <= _draft.length; i++) {
      await tester.enterText(field, _draft.substring(0, i));
      await run(100, {if (i == 5) 0: 'a-3-typing'});
    }
    await run(300, {250: 'a-4-ready'});
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await run(900, {
      50: 'a-5-send-50ms',
      150: 'a-6-send-150ms',
      600: 'a-7-sending',
    });
    expect(find.text('发送中…'), findsOneWidget);
    final note = find.byKey(const Key('community-chat-send-note'));
    final sendingTop = tester.getRect(note).top;

    port.next = _page(ownRequest: port.sends.single.requestId);
    held.complete(const CommunityChatSendOutcome('accepted', sequence: 11));
    await tester.pump();
    await tester.pump();
    expect(find.text('已发送'), findsOneWidget);
    // The server copy takes the local one's place: the note does not move.
    expect(tester.getRect(note).top, sendingTop);
    await run(2000, {100: 'a-8-sent', 1900: 'a-9-settled'});
    expect(find.text('发送中…'), findsNothing);
  });

  testWidgets('a second message in a row keeps its receipt in place', (
    tester,
  ) async {
    final (port, _, held) = await _sendOne(tester, earlierOwn: ['f' * 32]);
    final top = tester.getRect(find.byKey(_noteKey)).top;
    final id = port.sends.single.requestId;
    expect(find.byKey(ValueKey('chat-send-pending-$id')), findsOneWidget);
    final bubble = find.ancestor(
      of: find.text(_draft),
      matching: find.byType(ChatMessageBubble),
    );
    final height = tester.getSize(bubble).height;
    await _confirm(tester, port, held, earlierOwn: ['f' * 32]);
    expect(find.text('已发送'), findsOneWidget);
    expect(tester.getRect(find.byKey(_noteKey)).top, top);
    expect(tester.getSize(bubble).height, height);
    expect(find.byKey(ValueKey('chat-send-pending-$id')), findsNothing);
  });

  testWidgets('a reply in the same read does not take the receipt away', (
    tester,
  ) async {
    final (port, _, held) = await _sendOne(tester);
    await _confirm(tester, port, held, reply: true);
    final note = find.byKey(_noteKey);
    expect(find.text('已发送'), findsOneWidget);
    // The receipt sits under your own message, above the reply.
    expect(
      tester.getRect(note).bottom,
      lessThanOrEqualTo(tester.getRect(find.text('好，等你。')).top),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(note, findsOneWidget, reason: 'the slot stays after the fade');
  });

  testWidgets('reduced motion still shows the receipt, without fading', (
    tester,
  ) async {
    final (port, _, held) = await _sendOne(tester, reduceMotion: true);
    expect(find.text('发送中…'), findsOneWidget);
    await _confirm(tester, port, held);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('已发送'), findsOneWidget);
    final opacity = tester.widgetList<Opacity>(
      find.ancestor(of: find.text('已发送'), matching: find.byType(Opacity)),
    );
    expect(opacity.every((o) => o.opacity == 1), isTrue);
  });

  testWidgets('a copy confirmed by its returned sequence gets the receipt', (
    tester,
  ) async {
    final (port, _, held) = await _sendOne(tester);
    final top = tester.getRect(find.byKey(_noteKey)).top;
    await _confirm(tester, port, held, bySequence: true);
    expect(find.text('已发送'), findsOneWidget);
    expect(tester.getRect(find.byKey(_noteKey)).top, top);
  });

  testWidgets('an earlier copy read back late leaves the newer one alone', (
    tester,
  ) async {
    final (port, _, heldA) = await _sendOne(tester);
    final requestA = port.sends.single.requestId;
    // A is accepted but not read back yet; B goes out meanwhile.
    heldA.complete(const CommunityChatSendOutcome('accepted', sequence: 11));
    await tester.pump();
    final heldB = port.heldSend = Completer<CommunityChatSendOutcome>();
    await tester.enterText(find.byType(TextField).first, '再补一句');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(port.sends, hasLength(2));
    final top = tester.getRect(find.text('发送中…')).top;
    // A comes back while B is still going through: no receipt for A.
    port.next = _page(ownRequest: requestA);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text('已发送'), findsNothing);
    expect(find.text('发送中…'), findsOneWidget);
    expect(tester.getRect(find.text('发送中…')).top, top);
    port.next = _page(
      ownRequest: port.sends.last.requestId,
      earlierOwn: [requestA],
    );
    heldB.complete(const CommunityChatSendOutcome('accepted', sequence: 12));
    await tester.pump();
    await tester.pump();
    expect(find.text('已发送'), findsOneWidget);
    expect(find.text('发送中…'), findsNothing);
  });

  testWidgets('a failed copy above does not change how the next one groups', (
    tester,
  ) async {
    final (port, _, heldA) = await _sendOne(tester);
    heldA.complete(
      const CommunityChatSendOutcome('rejected', error: 'serverRejected'),
    );
    await tester.pump();
    final heldB = port.heldSend = Completer<CommunityChatSendOutcome>();
    await tester.enterText(find.byType(TextField).first, '再补一句');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    bool groupedB() => tester
        .widget<ChatMessageBubble>(
          find.ancestor(
            of: find.text('再补一句'),
            matching: find.byType(ChatMessageBubble),
          ),
        )
        .continued;
    final before = groupedB();
    // The server's last message is someone else's: B starts its own group.
    expect(before, isFalse);
    port.next = _page(ownRequest: port.sends.last.requestId, ownText: '再补一句');
    heldB.complete(const CommunityChatSendOutcome('accepted', sequence: 11));
    await tester.pump();
    await tester.pump();
    expect(find.text('已发送'), findsOneWidget);
    // B moves above the failed copy, as before D543; its grouping holds.
    expect(groupedB(), before);
  });

  testWidgets('a retried copy carries the status line, not the older send', (
    tester,
  ) async {
    final (port, _, heldA) = await _sendOne(tester);
    heldA.complete(
      const CommunityChatSendOutcome('rejected', error: 'serverRejected'),
    );
    await tester.pump();
    final id = port.sends.single.requestId;
    expect(find.byKey(ValueKey('chat-send-alert-$id')), findsOneWidget);
    expect(find.text('没发出去，草稿已保留'), findsOneWidget);
    expect(find.byKey(ValueKey('chat-send-retry-$id')), findsOneWidget);
    expect(find.text('放回输入框编辑'), findsOneWidget);
    final body = tester.getRect(find.text(_draft));
    final status = tester.getRect(find.text('没发出去，草稿已保留'));
    expect(body.left, closeTo(status.left, .5));
    expect(status.top - body.bottom, closeTo(2, .5));
    expect(tester.getCenter(find.text('重试')).dy, closeTo(status.center.dy, .5));
    expect(
      tester.getCenter(find.text('放回输入框编辑')).dy,
      closeTo(status.center.dy, .5),
    );
    port.heldSend = Completer<CommunityChatSendOutcome>()
      ..complete(const CommunityChatSendOutcome('accepted', sequence: 11));
    await tester.enterText(find.byType(TextField).first, '再补一句');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('已发送'), findsOneWidget, reason: 'B sent, not read back');
    port.heldSend = Completer<CommunityChatSendOutcome>();
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('发送中…'), findsOneWidget);
    expect(find.text('已发送'), findsNothing);
    // The retried copy is the newest attempt: its line is under it.
    expect(
      tester.getRect(find.text('发送中…')).top,
      greaterThan(tester.getRect(find.text(_draft)).bottom),
    );
  });

  testWidgets('with a screen of failed copies the new send stays in view', (
    tester,
  ) async {
    final (port, _, first) = await _sendOne(tester);
    first.complete(
      const CommunityChatSendOutcome('rejected', error: 'serverRejected'),
    );
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      port.heldSend = Completer<CommunityChatSendOutcome>()
        ..complete(
          const CommunityChatSendOutcome('rejected', error: 'serverRejected'),
        );
      await tester.enterText(find.byType(TextField).first, '失败 $i');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    // Five failed cards: more than the list shows at once.
    expect(port.sends, hasLength(5));
    final held = port.heldSend = Completer<CommunityChatSendOutcome>();
    await tester.enterText(find.byType(TextField).first, '再补一句');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final field = tester.getRect(find.byType(TextField).first);
    bool inView(Finder finder) {
      final rect = tester.getRect(finder);
      return rect.top >= 0 && rect.bottom <= field.top;
    }

    // The newest send is the last row, so the jump to the end shows it.
    expect(inView(find.text('发送中…')), isTrue);
    expect(held.isCompleted, isFalse);
  });
}
