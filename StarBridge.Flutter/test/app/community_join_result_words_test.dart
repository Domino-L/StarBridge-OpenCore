import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/settings/community_join_answer.dart';
import 'package:starbridge_flutter/features/settings/community_sharing_dialog.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';

import '../features/settings/community_sharing_test.dart' show target;
import 'community_join_world.dart';
import 'community_sharing_flow_test.dart' show Harness;

String _corner() {
  final label = find.descendant(
    of: find.byKey(const Key('community-sharing-later')),
    matching: find.byType(Text),
  );
  return (label.evaluate().single.widget as Text).data!;
}

const _ticked = '已经勾好';
const _lanes = {'scope', 'events', 'hangar'};
const _howTo = '请勾选要共享给这个组织的项目，确认后才会保存';

/// What the dialog says when it stays open after a press.
void main() {
  testWidgets('W1 after 不共享, when the rest is tried again by itself, it only '
      'has to be closed', (tester) async {
    final w = await JoinWorld.start(tester, shipsAvailable: false);
    expect((_corner(), w.says(_ticked)), ('稍后确认', true));
    await w.press('none');
    expect(w.asked, isTrue);
    expect(w.says('个人机库 · 没存上，稍后自动重试'), isTrue);
    expect((_corner(), w.says(_ticked)), ('关闭', false));
    expect(w.says(_howTo), isTrue);

    // Something chosen again has to be confirmed again.
    await w.tick('1');
    expect((_corner(), w.says(_ticked)), ('稍后确认', true));
    await w.tick('1');
    expect((_corner(), w.says(_ticked)), ('关闭', false));
    await w.press('later');
    expect(w.asked, isFalse);
    expect(w.seen, isEmpty);
    await w.close();
  });

  for (final (name, press, retried, untick) in const [
    ('one refusal is not tried again', 'none', {'hangar'}, false),
    ('he confirmed, and took the rest away later', 'confirm', _lanes, true),
  ]) {
    testWidgets('W2 nothing changes when $name', (tester) async {
      final h = await Harness.create(tester);
      unawaited(
        showDialog<void>(
          context: h.key.currentContext!,
          builder: (_) => CommunitySharingDialog(
            target: target('B'),
            offersHangar: true,
            offersEvents: true,
            initialFields: untick ? 1 : 15,
            initialHangar: !untick,
            initialEvents: const EventSharingChoice(
              enabled: false,
              selectedTypes: 0,
            ),
            onDefer: () {},
            retries: retried.contains,
            shown: () => JoinShown(target('B').choice(fields: 0)),
            onConfirm: (_, _) async => JoinResult()
              ..scope = untick
              ..events = false
              ..hangar = false,
          ),
        ),
      );
      await h.settle(tester);
      await tester.tap(find.byKey(Key('community-sharing-$press')));
      await h.settle(tester);
      if (untick) {
        await tester.tap(find.byKey(const Key('community-sharing-1')));
        await h.settle(tester);
      }
      expect(find.textContaining('没存上，稍后自动重试'), findsWidgets);
      expect(_corner(), '稍后确认');
      expect(find.textContaining(_ticked), findsOneWidget);
      Navigator.of(h.key.currentContext!).pop();
      await h.dispose(tester);
    });
  }

  testWidgets('W3 nothing changes when 确认共享 could not be saved', (
    tester,
  ) async {
    final w = await JoinWorld.start(tester);
    w.ships.outcome = const CommunityHangarSharingOutcome('unknown');
    await w.press('confirm');
    expect(w.asked, isTrue);
    expect(w.says('个人机库 · 未能保存，选择已保留'), isTrue);
    expect(_corner(), '稍后确认');
    await w.close();
  });

  testWidgets('W5 each that is shown as it is now says so by its name, and '
      'the usual words are gone', (tester) async {
    final h = await Harness.create(tester);
    unawaited(
      showDialog<void>(
        context: h.key.currentContext!,
        builder: (_) => CommunitySharingDialog(
          target: target('B'),
          offersHangar: true,
          offersEvents: true,
          initialFields: 15,
          initialHangar: true,
          initialEvents: const EventSharingChoice(
            enabled: true,
            selectedTypes: EventSharingChoice.allTypes,
          ),
          onDefer: () {},
          shown: () => JoinShown(target('B').choice(fields: 0)),
          onConfirm: (_, _) async => JoinResult()
            ..scope = true
            ..events = false
            ..eventsNow = const EventSharingChoice(
              enabled: true,
              selectedTypes: 1,
            )
            ..hangar = false
            ..hangarNow = false,
        ),
      ),
    );
    await h.settle(tester);
    expect(find.textContaining(_ticked), findsOneWidget);
    await tester.tap(find.byKey(const Key('community-sharing-confirm')));
    await h.settle(tester);
    expect(find.text('共享范围 · 已保存'), findsOneWidget);
    for (final lane in ['协作活动事件', '个人机库']) {
      expect(find.text('$lane · 没存上，已显示现在的设置。请重新选择。'), findsOneWidget);
    }
    expect(find.textContaining('已显示现在的设置'), findsNWidgets(2));
    expect(find.textContaining(_ticked), findsNothing);
    expect(find.textContaining(_howTo), findsOneWidget);
    expect(_corner(), '稍后确认');

    // Nor do they come back when he chooses again: they say 协作活动没有勾.
    final server = find.byKey(const Key('community-sharing-event-server'));
    await tester.ensureVisible(server);
    await tester.tap(server);
    await h.settle(tester);
    expect(find.textContaining('协作活动事件 · '), findsNothing);
    expect(find.textContaining(_ticked), findsNothing);
    Navigator.of(h.key.currentContext!).pop();
    await h.dispose(tester);
  });

  test('W4 the words in all three languages', () {
    for (final (locale, now, close) in const [
      (Locale('zh', 'CN'), '没存上，已显示现在的设置。请重新选择。', '关闭'),
      (Locale('zh', 'TW'), '沒存上，已顯示現在的設定。請重新選擇。', '關閉'),
      (
        Locale('en', 'US'),
        'Not saved. The current settings are shown. Please choose again.',
        'Close',
      ),
    ]) {
      final s = AppStrings.resolve(locale);
      expect(s.text('privacy.community.itemNow'), now);
      expect(s.text('window.close'), close);
    }
  });
}
