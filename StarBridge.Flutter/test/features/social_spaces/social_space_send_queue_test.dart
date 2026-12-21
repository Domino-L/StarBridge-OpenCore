import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_send_queue.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/social_space_conversation.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_controller.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/shared/conversation_drafts.dart';
import 'package:starbridge_flutter/shared/draft_submission.dart';

import '../../app/social_windows/draft_submission_review_test.dart'
    show account, client;
import '../../app/social_windows/window_composer_drafts_test.dart' show app;
import '../friends/social_layout_test.dart' show loadFonts, size;
import 'social_spaces_page_test.dart'
    show SpaceFixture, action, groupKey, openPage;

typedef _Fields = Map<String, Object?>;

SocialSpace _group(String key) => SocialSpace.fromJson({
  'kind': 'GROUP',
  'spaceKey': key,
  'name': '群聊',
  'capacity': 20,
  'joinMode': 'OPEN',
});

_Fields _receipt(_Fields fields, int sequence) => {
  'id': 100 + sequence,
  'sequence': sequence,
  'isSelf': true,
  'body': fields['body'],
  'clientMessageId': fields['clientMessageId'],
  'replyToId': fields['replyToId'],
  'createdAt': DateTime.utc(2026).toIso8601String(),
};

/// Uses the detached-window port with controlled receipts and a real session
/// lifecycle. All requests stay in this process.
final class _Chat {
  _Chat() {
    addTearDown(() async {
      model.dispose();
      await fixture.close();
      expect(_sendWrites, everyElement(isTrue));
    });
  }

  final fixture = SpaceFixture();
  final _sendWrites = <bool>[];
  final sends = <_Fields>[];
  final history = <_Fields>[];
  Future<_Fields> Function(_Fields)? answer;
  late final model = SocialSpacesController(
    BridgeSocialSpaces(fixture.session, forward: _forward),
  );

  Future<Object?> _forward(bool write, String operation, _Fields fields) async {
    switch (operation) {
      case 'list':
        return {'items': []};
      case 'history':
        return {
          'generation': fixture.session.activeGeneration,
          'latestSequence': history.length,
          'lastReadSequence': 0,
          'messages': history,
        };
      case 'members':
        return [];
      case 'send':
        // Retries can run inside pump(). A guarded expect here would throw
        // into the queue and be mistaken for an unconfirmed transport result.
        _sendWrites.add(write);
        sends.add(fields);
        if (answer != null) return answer!(fields);
        return _receipt(fields, sends.length);
      default:
        throw StateError(operation);
    }
  }

  Future<void> open(WidgetTester tester, [String key = groupKey]) async {
    model.setActive(true);
    model.showSpace(_group(key));
    await tester.pump();
    expect(model.hasHistory, isTrue);
  }

  Future<void> mount(WidgetTester tester, ConversationDrafts drafts) async {
    await open(tester);
    await tester.pumpWidget(
      app(
        drafts,
        ListenableBuilder(
          listenable: model,
          builder: (_, _) => SpaceConversation(
            model: model,
            space: model.selected!,
            showBack: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(action('draft'), text);
  await tester.pump();
  await tester.tap(action('send'));
  expect(tester.widget<TextField>(action('draft')).controller!.text, isEmpty);
  await tester.pump();
}

void main() {
  setUpAll(loadFonts);

  testWidgets('房间无窗口草稿服务也能立即清空、连发和按顺序投递', (t) async {
    final fixture = SpaceFixture()..holdSends = true;
    addTearDown(fixture.close);
    await openPage(t, fixture);
    await t.tap(find.text('训练组队'));
    await t.pumpAndSettle();
    await _typeAndSend(t, '第一条');
    await t.pumpAndSettle();
    final first = fixture.pendingSend!.payload;
    expect(first['body'], '第一条');
    expect(
      find.byKey(ValueKey('chat-send-pending-${first['clientMessageId']}')),
      findsOneWidget,
    );
    expect(t.widget<TextField>(action('draft')).readOnly, isFalse);
    await _typeAndSend(t, '第二条');
    await t.pumpAndSettle();
    expect(fixture.operations('send'), hasLength(1));
    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
    fixture.finishSend();
    await t.pumpAndSettle();
    final second = fixture.pendingSend!.payload;
    expect(second['body'], '第二条');
    expect(second['clientMessageId'], isNot(first['clientMessageId']));
    expect(
      find.byKey(ValueKey('chat-send-pending-${second['clientMessageId']}')),
      findsOneWidget,
    );
    fixture.finishSend();
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('传输未确认时沿用原 ID 和回复，成功前第二条不越过队首', (t) async {
    final chat = _Chat();
    await chat.open(t);
    chat.answer = (fields) async {
      if (chat.sends.length == 1) {
        throw const BridgeClientException('socialSpaces.outcome_unknown');
      }
      if (chat.sends.length == 2) throw const BridgeTimeoutException('send');
      return _receipt(fields, chat.sends.length);
    };
    chat.model.send('相同', replyToId: 12);
    chat.model.send('相同');
    await t.pump();
    expect(chat.model.outgoing, hasLength(2));
    await t.pump(const Duration(milliseconds: 999));
    expect(chat.sends, hasLength(1));
    await t.pump(const Duration(milliseconds: 1));
    expect(chat.sends, hasLength(2));
    await t.pump(const Duration(seconds: 2));
    expect(chat.sends, hasLength(4));
    expect(chat.sends[0]['replyToId'], 12);
    expect(chat.sends[1], chat.sends[0]);
    expect(chat.sends[2], chat.sends[0]);
    expect(
      chat.sends[3]['clientMessageId'],
      isNot(chat.sends[0]['clientMessageId']),
    );
    expect(chat.sends[3], isNot(contains('replyToId')));
    expect(chat.model.outgoing, isEmpty);
    expect(chat.model.messages, hasLength(2));
  });

  testWidgets('断开后依次等待 1、2、4、8、16 秒，用完预算后才失败', (t) async {
    final chat = _Chat();
    await chat.open(t);
    chat.answer = (_) async => throw const BridgeDisconnectedException();
    chat.model.send('等待');
    await t.pump();
    final entry = chat.model.outgoing.single;
    for (final seconds in [1, 2, 4, 8, 16]) {
      final before = chat.sends.length;
      await t.pump(Duration(milliseconds: seconds * 1000 - 1));
      expect(chat.sends, hasLength(before));
      expect(entry.state, DirectOutgoingState.sending);
      await t.pump(const Duration(milliseconds: 1));
      expect(chat.sends, hasLength(before + 1));
    }
    expect(entry.state, DirectOutgoingState.failed);
    await t.pump(const Duration(minutes: 1));
    expect(chat.sends, hasLength(6));
    expect(chat.sends.map((f) => f['clientMessageId']).toSet(), {entry.id});
  });

  testWidgets('明确限流立即失败，手动重试不会与下一条并发', (t) async {
    final chat = _Chat();
    await chat.open(t);
    final held = Completer<_Fields>();
    chat.answer = (fields) async {
      if (chat.sends.length == 1) {
        throw const BridgeClientException(
          'socialSpaces.rate_limited',
          retryable: true,
        );
      }
      if (chat.sends.length == 2) return held.future;
      return _receipt(fields, 3);
    };
    chat.model.send('一');
    await t.pump();
    final first = chat.model.outgoing.single;
    expect(first.state, DirectOutgoingState.failed);
    expect(first.error, 'socialSpaces.rate_limited');
    chat.model.send('二');
    expect(chat.sends.last['body'], '二');
    chat.model.retrySend(first.id);
    await t.pump();
    expect(chat.sends, hasLength(2));
    expect(chat.sends.last['body'], '二');
    held.complete(_receipt(chat.sends.last, 2));
    await t.pump();
    expect(chat.sends, hasLength(3));
    expect(chat.sends.last, chat.sends.first);
    expect(chat.model.outgoing, isEmpty);
  });

  testWidgets('历史仅以本人的消息 ID 确认，取消退避并保留一份气泡', (t) async {
    final chat = _Chat();
    await chat.open(t);
    chat.answer = (_) async => throw TimeoutException('send');
    chat.model.send('收到');
    await t.pump();
    chat.history.add({..._receipt(chat.sends.single, 1), 'isSelf': false});
    await chat.model.refreshHistory();
    expect(chat.model.sending, isTrue);
    chat.history.single['isSelf'] = true;
    await chat.model.refreshHistory();
    await t.pump(const Duration(seconds: 32));
    expect(chat.sends, hasLength(1));
    expect(chat.model.outgoing, isEmpty);
    expect(chat.model.messages.single.body, '收到');
  });

  testWidgets('切群保留原队列，回执不写入其他群', (t) async {
    final chat = _Chat();
    await chat.open(t);
    final held = Completer<_Fields>();
    chat.answer = (f) async =>
        f['spaceKey'] == groupKey ? held.future : _receipt(f, 1);
    chat.model.send('原群');
    await chat.open(t, 'another');
    expect(chat.model.outgoing, isEmpty);
    chat.model.send('新群');
    await t.pump();
    expect(chat.model.messages.single.body, '新群');
    await chat.open(t);
    expect(chat.model.outgoing.single.text, '原群');
    held.complete(_receipt(chat.sends.first, 2));
    await t.pump();
    expect(chat.model.messages.single.body, '原群');
    expect(chat.model.outgoing, isEmpty);
  });

  testWidgets('群聊拒绝后保留待发草稿，重开不重放，手动重试保留新编辑', (t) async {
    size(t, const Size(1000, 800));
    final authority = WindowDraftAuthority(store: WindowDraftStore(null));
    final owner = account('fixture');
    final drafts = client(authority, owner);
    const key = 'group:$groupKey';
    final first = _Chat();
    first.answer = (_) async =>
        throw const BridgeClientException('socialSpaces.forbidden');
    await first.mount(t, drafts);
    await _typeAndSend(t, '未送达');
    await t.pumpAndSettle();
    final token = (await drafts.pendingSubmissions(key)).single;
    final retry = find.byKey(ValueKey('chat-send-retry-${token.id}'));
    expect(retry, findsOneWidget);
    expect(token.value['text'], '未送达');
    expect(await drafts.read(key), isEmpty);
    await t.enterText(action('draft'), '下一条');
    await t.pump();
    await drafts.flush();
    await t.pumpWidget(const SizedBox());
    final next = _Chat();
    final other = client(authority, owner);
    await next.mount(t, other);
    expect(next.sends, isEmpty);
    expect(find.text('未送达'), findsOneWidget);
    expect(retry, findsOneWidget);
    await t.tap(retry);
    await t.pumpAndSettle();
    expect(next.sends.single['clientMessageId'], token.id);
    expect(next.model.messages.single.body, '未送达');
    expect(await other.pendingSubmissions(key), isEmpty);
    expect((await other.read(key))['text'], '下一条');
    await other.flush();
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('会话代次变更取消退避，不向新会话投递旧队列', (t) async {
    final chat = _Chat();
    await chat.open(t);
    chat.answer = (_) async => throw const BridgeTimeoutException('send');
    chat.model.send('等待重发');
    chat.model.send('排队中');
    await t.pump();
    final session = chat.fixture.session;
    session.advanceGeneration(session.activeGeneration + 1);
    await t.pump(const Duration(seconds: 35));
    expect(chat.sends, hasLength(1));
    expect(chat.model.selected, isNull);
    expect(chat.model.outgoing, isEmpty);
  });

  testWidgets('首条未回执时两份同文草稿都已保存，另一窗口恢复不自动重发', (t) async {
    size(t, const Size(1000, 800));
    final authority = WindowDraftAuthority(store: WindowDraftStore(null));
    final owner = account('fixture');
    final drafts = client(authority, owner);
    final original = _Chat();
    final held = Completer<_Fields>();
    original.answer = (_) => held.future;
    await original.mount(t, drafts);
    await _typeAndSend(t, '收到');
    await _typeAndSend(t, '收到');
    await t.pumpAndSettle();
    const key = 'group:$groupKey';
    final pending = await drafts.pendingSubmissions(key);
    expect(pending, hasLength(2));
    expect(pending.map((e) => e.id).toSet(), hasLength(2));
    expect(original.sends, hasLength(1));
    expect(await drafts.read(key), isEmpty);
    await t.pumpWidget(const SizedBox());
    final reopened = _Chat();
    reopened.history.add(_receipt(original.sends.single, 1));
    await reopened.mount(t, client(authority, owner));
    expect(reopened.sends, isEmpty);
    expect(reopened.model.messages.single.body, '收到');
    expect(reopened.model.outgoing.single.id, pending.last.id);
    expect(reopened.model.outgoing.single.state, DirectOutgoingState.failed);
    expect((await drafts.pendingSubmissions(key)).single.id, pending.last.id);
    await t.pumpWidget(const SizedBox());
    original.fixture.session.advanceGeneration(
      original.fixture.session.activeGeneration + 1,
    );
    held.complete(_receipt(original.sends.single, 1));
    await t.pump();
    expect(original.sends, hasLength(1));
  });
}
