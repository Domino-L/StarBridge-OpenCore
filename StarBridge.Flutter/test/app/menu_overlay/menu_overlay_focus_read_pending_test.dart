import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_history.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import '../../features/friends/social_layout_test.dart' show app, size, loadFonts;
import 'menu_comms_session_test.dart' show Port, peer;

class _Port extends Port {
  final calls = <(String, int)>[];
  final reply = Completer<DirectReadReceipt>();

  @override
  Future<DirectReadReceipt> markRead(String ref, int through) {
    calls.add((ref, through));
    return reply.future;
  }
}

class _Chat {
  final port = _Port();
  final target = peer('甲');
  final views = <Map<String, Object?>>[];
  bool online = true;
  late final session = MenuCommsSession(
    port,
    views.add,
    mayPublishReceipt: () => online,
  );

  MenuCommsView get view => MenuCommsView.parse(jsonEncode(views.last));

  Future<void> open(WidgetTester tester) async {
    addTearDown(session.dispose);
    session.show(true);
    port.directories.single.complete([target]);
    await tester.pump();
    session.act('select', view.rows.single.key);
    await finishPage(tester);
    expect(view.rows.single.unread, 3);
    expect(view.receipts, hasLength(3));
  }

  Future<void> finishPage(WidgetTester tester) async {
    port.histories.last.reply.complete(DirectPage(
      target.ref,
      [
        for (final n in [10, 11, 12])
          DirectMessage(n, 'm$n', true, '消息$n', DateTime.utc(2026), null),
      ],
      10,
      12,
      false,
      'friend',
      canSend: true,
    ));
    await tester.pump();
  }

  Future<void> startPoll(WidgetTester tester) async {
    final previous = port.histories.length;
    await tester.pump(const Duration(seconds: 3));
    expect(port.histories, hasLength(previous + 1));
  }

  Future<void> showEditor(WidgetTester tester) async {
    size(tester, const Size(940, 740));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // Keep rows below the visibility threshold so only taps dispatch reads.
    await tester.pumpWidget(app(
      SizedBox(
        height: 12,
        child: SingleChildScrollView(
          primary: false,
          child: SizedBox(
            height: 700,
            child: MenuCommsHistory(
              view: view,
              active: true,
              onAction: session.act,
              onCompose: session.compose,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    expect(port.calls, isEmpty);
    expect(view.rows.single.unread, 3);
  }

  Future<void> tap(WidgetTester tester) async {
    final editor = find.byKey(const ValueKey('menu-message-draft'));
    await Scrollable.ensureVisible(tester.element(editor), alignment: 0.5);
    await tester.pump();
    await tester.tap(editor);
    await tester.pump();
  }
}

void main() {
  setUpAll(loadFonts);

  testWidgets('隐身点击后恢复传输再上线，无新可见事件不补发', (tester) async {
    final chat = _Chat();
    await chat.open(tester);
    await chat.startPoll(tester);
    chat.port.histories.last.reply.completeError(
      const DirectReadFailure('unavailable'),
    );
    await tester.pump();
    expect(chat.view.receipts, isEmpty);
    chat.online = false;
    await chat.showEditor(tester);
    await chat.tap(tester);
    expect(chat.view.rows.single.unread, 0);
    expect(chat.port.calls, isEmpty);
    // Keep the session alive without rendering the refreshed message list.
    await tester.pumpWidget(const SizedBox.shrink());
    await chat.startPoll(tester);
    await chat.finishPage(tester);
    expect(chat.view.receipts, hasLength(3));
    expect(chat.port.calls, isEmpty);
    chat.online = true;
    await chat.startPoll(tester);
    await chat.finishPage(tester);
    expect(chat.view.rows.single.unread, 0);
    expect(chat.port.calls, isEmpty);
    chat.session.dispose();
  });

  testWidgets('轮询期间逆序排队 12、11、10 只发送最高序号', (tester) async {
    final chat = _Chat();
    await chat.open(tester);
    final keys = chat.view.receipts;
    // During a silent poll all three displayed keys remain valid.
    await chat.startPoll(tester);
    for (final index in [2, 1, 0]) {
      chat.session.act('read', keys[index]!);
    }
    expect(chat.port.calls, isEmpty);
    await chat.finishPage(tester);
    expect(chat.port.calls, [(chat.target.ref, 12)]);
    chat.port.reply.complete(const DirectReadReceipt(12, 0));
    await tester.pump();
    expect(chat.port.calls, hasLength(1));
    chat.session.dispose();
  });

  testWidgets('同序号在途和回复后重复点击都只发一次', (tester) async {
    final chat = _Chat();
    await chat.open(tester);
    await chat.showEditor(tester);
    await chat.tap(tester);
    expect(chat.port.calls, [(chat.target.ref, 12)]);
    await chat.tap(tester);
    expect(chat.port.calls, hasLength(1));
    // Leave unread positive so the next tap must pass the watermark check.
    chat.port.reply.complete(const DirectReadReceipt(12, 1));
    await tester.pump();
    expect(chat.view.rows.single.unread, 1);
    await chat.tap(tester);
    expect(chat.port.calls, [(chat.target.ref, 12)]);
    chat.session.dispose();
  });

  testWidgets('销毁后迟到的 10 回复不报错、不刷新也不发送待发的 12', (tester) async {
    final chat = _Chat();
    await chat.open(tester);
    final view = chat.view;
    chat.session.act('read', view.receipts[0]!);
    chat.session.act('read', view.focusRead!);
    expect(chat.port.calls, [(chat.target.ref, 10)]);
    chat.session.dispose();
    final published = chat.views.length;
    chat.port.reply.complete(const DirectReadReceipt(10, 2));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(chat.views, hasLength(published));
    expect(chat.port.calls, [(chat.target.ref, 10)]);
  });
}
