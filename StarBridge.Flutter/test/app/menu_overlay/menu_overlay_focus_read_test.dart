import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_channel_panel.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_history.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organizations_session.dart';
import 'package:starbridge_flutter/app/presence/bridge_manual_presence.dart';
import 'package:starbridge_flutter/app/presence/connected_manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/features/common/chat_receipt_scope.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_controller.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import '../../features/communities/community_chat_test.dart' show chatPage;
import '../../features/friends/social_layout_test.dart' show app, size, loadFonts;
import 'menu_comms_session_test.dart' show Port, page, peer;
import 'menu_organization_local_send_test.dart' show TwoOrganizationsPort;

class _ModePort extends Fake implements ConnectionModePort {
  @override
  bool get supported => false;
  @override
  Stream<void> get invalidations => const Stream.empty();
}

class _Source extends Fake implements BridgeManualPresence {
  @override
  ManualPresenceSnapshot value = const ManualPresenceSnapshot(
    scope: 1,
    confirmedMode: PresenceVisibility.online,
    automaticKey: 'presence.online',
  );
}

class _Presence extends Fake implements ConnectedManualPresence {
  _Presence() {
    addTearDown(connectionMode.dispose);
  }

  @override
  final connectionMode = ConnectionModeController(_ModePort());
  @override
  final source = _Source();

  void change(String mode) {
    source.value = ManualPresenceSnapshot(
      scope: 1,
      hasRealtimeAuthority: true,
      realtimeStatus: switch (mode) {
        '隐身' => 3,
        '离线' => 0,
        _ => 1,
      },
    );
    expect(source.value.selfKey, switch (mode) {
      '隐身' => 'presence.invisible',
      '离线' => 'presence.offline',
      _ => 'presence.online',
    });
    expect(allowed(), mode == '在线');
  }

  bool allowed() => ChatReceiptScope.canPublish(this);
}

class _DirectPort extends Port {
  final published = <(String, int)>[];
  Completer<DirectReadReceipt>? firstReply;

  @override
  Future<DirectReadReceipt> markRead(String ref, int through) async {
    published.add((ref, through));
    if (published.length == 1 && firstReply != null) {
      return firstReply!.future;
    }
    return DirectReadReceipt(through, 0);
  }
}

class _Organizations extends TwoOrganizationsPort {
  final published = <(String, int)>[];

  @override
  bool get chatReadReceiptsAvailable => true;

  @override
  Future<CommunityChatReadReceipt> markChatRead(
    String targetRef,
    CommunityChatMessage message,
  ) async {
    published.add((targetRef, message.sequence));
    return CommunityChatReadReceipt('accepted', readThrough: message.sequence);
  }

  @override
  Future<CommunityChatPage> readChat(
    String targetRef, {
    int after = 0,
    int before = 0,
  }) async {
    final raw = chatPage();
    return CommunityChatPage.parse({
      ...raw,
      'targetRef': targetRef,
      'latestSequence': 12,
      'oldestSequence': after == 0 ? 10 : 0,
      'hasOlder': false,
      'messages': [
        if (after == 0)
          for (final message in raw['messages'] as List)
            <String, Object?>{
              ...message as Map<String, Object?>,
              'hasAvatar': false,
              'hasAttachment': false,
            },
      ],
    });
  }
}

// Keep the actual message anchors and receipt callbacks. The outer viewport
// clips every row to at most 12 logical pixels, below the 16px threshold.
Widget _clipped(Widget panel) => app(
  SizedBox(
    height: 12,
    child: SingleChildScrollView(
      primary: false,
      child: SizedBox(height: 700, child: panel),
    ),
  ),
);

Future<void> _exerciseEditor(
  WidgetTester tester,
  Widget Function(bool active) panel,
  String key,
  void Function() unchanged, {
  required bool tab,
}) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final editor = find.byKey(ValueKey(key));
  await tester.pumpWidget(_clipped(panel(false)));
  // The async localization delegate mounts the home subtree on the next frame.
  await tester.pump();
  expect(editor, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(editor), alignment: 0.5);
  await tester.pump();
  await tester.tap(editor);
  await tester.pump();
  unchanged();
  await tester.pumpWidget(_clipped(panel(true)));
  await tester.pump();
  unchanged();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  await tester.pump();
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
  unchanged();
  final focus = tester.widget<TextField>(editor).focusNode!;
  focus.unfocus();
  await tester.pump();
  focus.requestFocus();
  await tester.pump();
  expect(focus.hasPrimaryFocus, isTrue);
  unchanged();
  await Scrollable.ensureVisible(tester.element(editor), alignment: 0.5);
  await tester.pump();
  final center = tester.getCenter(editor);
  final press = await tester.startGesture(center);
  await tester.pump();
  unchanged();
  await press.cancel();
  await tester.pump();
  unchanged();
  await Scrollable.ensureVisible(tester.element(editor), alignment: 0.5);
  await tester.pump();
  final drag = await tester.startGesture(tester.getCenter(editor));
  await drag.moveBy(const Offset(0, -120));
  await drag.up();
  await tester.pump();
  unchanged();
  await Scrollable.ensureVisible(tester.element(editor), alignment: 0.5);
  await tester.pump();
  if (tab) {
    focus.requestFocus();
    await tester.pump();
    focus.previousFocus();
    await tester.pump();
    if (focus.hasPrimaryFocus) {
      focus.unfocus();
      await tester.pump();
    }
    expect(focus.hasPrimaryFocus, isFalse);
    unchanged();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);
    return;
  }
  // Clicking an already focused editor is still a real user activation.
  await tester.tap(editor);
  await tester.pump();
}

void main() {
  setUpAll(loadFonts);

  for (final scenario in [
    '可见自动回执',
    '较早回执完成后点击',
    '较早回执在途时点击',
    '排队后隐身',
    '排队后离线',
    '在途时本地清零',
    '排队后切会话',
    '传输不可用 · 重试',
    '传输不可用 · 轮询',
  ]) {
    testWidgets('私信 · $scenario', (tester) async {
      size(tester, const Size(940, 740));
      final port = _DirectPort();
      final presence = _Presence();
      final views = <Map<String, Object?>>[];
      final session = MenuCommsSession(
        port,
        views.add,
        mayPublishReceipt: presence.allowed,
      )..show(true);
      addTearDown(session.dispose);
      final first = peer('甲'), second = peer('乙');
      port.directories.single.complete([first, second]);
      await tester.pump();
      MenuCommsView snapshot() => MenuCommsView.parse(jsonEncode(views.last));
      String key(String name) =>
          snapshot().rows.firstWhere((row) => row.name == name).key;
      int count(String name) =>
          snapshot().rows.firstWhere((row) => row.name == name).unread;
      session.act('select', key('甲'));
      port.histories.single.reply.complete(DirectPage(
        first.ref,
        [
          for (final n in [10, 12])
            DirectMessage(n, 'm$n', true, '消息$n', DateTime.utc(2026), null),
        ],
        10,
        12,
        false,
        'friend',
        canSend: true,
      ));
      await tester.pump();
      final view = snapshot();
      final focus = view.focusRead!;
      expect(view.receipts, hasLength(2));
      if (scenario == '可见自动回执') {
        await tester.pumpWidget(app(MenuCommsHistory(
          view: view,
          active: true,
          onAction: session.act,
          onCompose: session.compose,
        )));
        await tester.pump();
        expect(port.published, [(first.ref, 12)]);
        expect(count('甲'), 0);
        session.dispose();
        return;
      }
      if (scenario.startsWith('传输不可用')) {
        if (scenario.endsWith('重试')) {
          session.act('retry', '');
        } else {
          await tester.pump(const Duration(seconds: 3));
        }
        expect(port.histories, hasLength(2));
        port.histories.last.reply.completeError(
          const DirectReadFailure('unavailable'),
        );
        await tester.pump();
        expect(snapshot().focusRead, focus);
        expect(count('甲'), 3);
        session.act('read', focus);
        expect(count('甲'), 0);
        expect(port.published, isEmpty);
        session.dispose();
        return;
      }
      final reply = port.firstReply = Completer<DirectReadReceipt>();
      session.act('read', view.receipts[0]!);
      expect(port.published, [(first.ref, 10)]);
      if (scenario == '较早回执完成后点击') {
        reply.complete(const DirectReadReceipt(10, 1));
        await tester.pump();
        expect(snapshot().focusRead, focus);
        expect(count('甲'), 1);
      }
      if (scenario == '在途时本地清零') presence.change('隐身');
      session.act('read', focus);
      if (!reply.isCompleted) {
        expect(port.published, hasLength(1));
        if (scenario == '排队后隐身') presence.change('隐身');
        if (scenario == '排队后离线') presence.change('离线');
        if (scenario == '排队后切会话') {
          session.act('select', key('乙'));
          port.histories.last.reply.complete(page(second.ref));
        }
        reply.complete(const DirectReadReceipt(10, 1));
      }
      await tester.pump();
      expect(port.published, [
        (first.ref, 10),
        if (scenario.startsWith('较早')) (first.ref, 12),
      ]);
      expect(count('甲'), scenario == '排队后切会话' ? 3 : 0);
      expect(count('乙'), 3);
      session.dispose();
    });
  }

  for (final (mode, tab) in [
    for (final mode in ['在线', '隐身', '离线'])
      for (final tab in [false, true]) (mode, tab),
  ]) {
    final gesture = tab ? 'Tab' : '点击';
    testWidgets('私信 · $mode · $gesture 清当前私信至最后一条来信', (tester) async {
      size(tester, const Size(940, 740));
      final port = _DirectPort();
      final presence = _Presence();
      final views = <Map<String, Object?>>[];
      final session = MenuCommsSession(
        port,
        views.add,
        mayPublishReceipt: presence.allowed,
      )..show(true);
      addTearDown(session.dispose);
      final first = peer('甲'), second = peer('乙');
      port.directories.single.complete([first, second]);
      await tester.pump();
      MenuCommsView snapshot() => MenuCommsView.parse(jsonEncode(views.last));
      final key = snapshot().rows.firstWhere((row) => row.name == '甲').key;
      session.act('select', key);
      port.histories.single.reply.complete(DirectPage(
        first.ref,
        [
          for (final n in [10, 12, 13])
            DirectMessage(n, 'm$n', n != 13, '消息$n', DateTime.utc(2026), null),
        ],
        10,
        13,
        false,
        'friend',
        canSend: true,
      ));
      await tester.pump();
      presence.change(mode);
      final allowed = mode == '在线';
      final view = snapshot();
      expect(view.focusRead, isNotNull);
      if (!allowed) session.act('read', view.receipts.values.first);
      expect(view.receipts, isNotEmpty);
      Map<String, int> counts() => {
        for (final row in snapshot().rows) row.name: row.unread,
      };
      await _exerciseEditor(
        tester,
        (active) => MenuCommsHistory(
          view: view,
          active: active,
          onAction: session.act,
          onCompose: session.compose,
        ),
        'menu-message-draft',
        () {
          expect(counts(), {'甲': 3, '乙': 3});
          expect(port.published, isEmpty);
        },
        tab: tab,
      );
      expect(counts(), {'甲': 0, '乙': 3});
      expect(port.published, allowed ? [(first.ref, 12)] : isEmpty);
      session.act('select', view.rows.firstWhere((row) => row.name == '乙').key);
      session.act('read', view.focusRead!);
      expect(counts()['乙'], 3);
      expect(port.published, hasLength(allowed ? 1 : 0));
      port.histories.last.reply.complete(page(second.ref));
      await tester.pump();
      final switched = snapshot();
      expect(switched.receipts, isNotEmpty);
      await tester.pumpWidget(_clipped(MenuCommsHistory(
        view: switched,
        active: true,
        onAction: session.act,
        onCompose: session.compose,
      )));
      await tester.pump();
      expect(counts()['乙'], 3);
      expect(port.published, hasLength(allowed ? 1 : 0));
      session.dispose();
    });

    for (final embedded in [false, true]) {
      final label = embedded ? '组织聊天' : '频道';
      testWidgets('$label · $mode · $gesture 清当前组织至已加载末条', (tester) async {
        size(tester, const Size(940, 740));
        final port = _Organizations()..removeLogo = true;
        final presence = _Presence();
        final session = MenuOrganizationsSession(
          port,
          (_) {},
          mayPublishReceipt: presence.allowed,
        )..show(true);
        addTearDown(session.dispose);
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        final raw = session.currentView;
        final chat = raw['chat'] as Map;
        final view = MenuFeatureView.parse(raw);
        expect(view.chat!.receipts, isNotEmpty);
        expect(view.chat!.focusRead, isNotNull);
        presence.change(mode);
        final allowed = mode == '在线';
        if (!allowed) {
          session.act((chat['receipts'] as Map).values.first as String, '');
        }
        List<Object?> counts() {
          final org = session.currentView['organization'] as Map;
          return [for (final row in org['navigation'] as List) row['unread']];
        }

        await _exerciseEditor(
          tester,
          (active) => MenuChannelPanel(
            view: view,
            active: active,
            embeddedOrganization: embedded,
            onAction: session.act,
          ),
          'menu-channel-draft',
          () {
            expect(counts(), [2, 2]);
            expect(port.published, isEmpty);
          },
          tab: tab,
        );
        expect(counts(), [0, 2]);
        expect(port.published, allowed ? [(port.card.targetRef, 12)] : isEmpty);
        session.dispose();
        // The fake logo decoder never completes, so MenuOrganizationAvatars.logo's
        // Future.timeout (2 s paint budget) is still pending. It only returns null
        // on expiry and touches no disposed state; let it expire.
        await tester.pump(const Duration(seconds: 3));
      });
    }
  }
}
