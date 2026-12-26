import 'dart:convert';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/app/social_windows/window_idle_reclaim.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/shared/auxiliary_window_memory.dart';
import 'package:starbridge_flutter/shared/trade_chat_slot.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_view.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'social_window_test.dart' as social;
import '../friends_window/friends_window_binding_test.dart' as friends;

import 'package:starbridge_flutter/app/friends_window/friends_window_binding.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';

class _TwoConversations extends social.Port {
  static final second = Conversation(
    'second-ref',
    'Second',
    '',
    DateTime(2026),
    0,
    'friend',
    conversationKey: 'second-key',
  );
  @override
  Future<List<Conversation>> directory() async => [social.row, second];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  const channel = MethodChannel('starbridge/idle-fixture');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  var reclaims = 0;
  setUp(() {
    reclaims = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'reclaim') reclaims++;
      return true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('1 minute hide creates one nonperiodic timer and reclaims once', () {
    fakeAsync((clock) {
      expect(WindowIdleReclaim.hiddenLifetime, const Duration(minutes: 1));
      final idle = WindowIdleReclaim(channel);
      expect(clock.pendingTimers, isEmpty);
      idle.hidden();
      expect(clock.periodicTimerCount, 0);
      expect(clock.nonPeriodicTimerCount, 1);
      clock.elapse(const Duration(seconds: 59));
      expect(reclaims, 0);
      clock.elapse(const Duration(seconds: 1));
      clock.flushMicrotasks();
      expect(reclaims, 1);
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(hours: 1));
      expect(reclaims, 1);
      idle.dispose();
    });
  });

  test(
    'prepare/show cancellation and repeated hide never accumulate timers',
    () {
      fakeAsync((clock) {
        final idle = WindowIdleReclaim(channel)..hidden();
        clock.elapse(const Duration(seconds: 30));
        idle.cancel();
        clock.elapse(const Duration(minutes: 10));
        expect(reclaims, 0);
        idle.hidden();
        idle.hidden();
        expect(clock.nonPeriodicTimerCount, 1);
        expect(clock.periodicTimerCount, 0);
        idle.dispose();
        clock.elapse(const Duration(minutes: 10));
        expect(reclaims, 0);
      });
    },
  );

  test('draft refusal stays dormant until the next hide', () {
    messenger.setMockMethodCallHandler(channel, (call) async {
      reclaims++;
      return false; // Native draft/visible/iconic refusal.
    });
    fakeAsync((clock) {
      final idle = WindowIdleReclaim(channel)..hidden();
      clock.elapse(const Duration(minutes: 10));
      clock.flushMicrotasks();
      expect(reclaims, 1);
      expect(clock.pendingTimers, isEmpty);
      clock.elapse(const Duration(hours: 1));
      expect(reclaims, 1);
      idle.hidden();
      clock.elapse(const Duration(minutes: 10));
      clock.flushMicrotasks();
      expect(reclaims, 2);
      idle.dispose();
    });
  });

  test(
    '200 seeded reclaim cycles keep one timer and dispose stays dormant',
    () {
      fakeAsync((clock) {
        final random = Random(725);
        var accepted = false;
        var successes = 0;
        var refusals = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'reclaim');
          reclaims++;
          if (accepted) {
            successes++;
          } else {
            refusals++;
          }
          return accepted;
        });
        final idle = WindowIdleReclaim(channel);
        void checkTimers() {
          expect(clock.periodicTimerCount, 0);
          expect(clock.nonPeriodicTimerCount, lessThanOrEqualTo(1));
        }

        void act(void Function() action) {
          action();
          checkTimers();
          clock.flushMicrotasks();
          checkTimers();
        }

        void elapse(Duration duration) {
          checkTimers();
          clock.elapse(duration);
          checkTimers();
          clock.flushMicrotasks();
          checkTimers();
        }

        for (var round = 0; round < 200; round++) {
          final before = reclaims;
          // Short, reproducible interleavings cannot reach a hidden deadline.
          act(idle.cancel);
          for (var step = 0; step < 12; step++) {
            act(switch (random.nextInt(4)) {
              0 => idle.hidden,
              1 => idle.pause,
              2 => idle.resume,
              _ => idle.cancel,
            });
            elapse(Duration(milliseconds: random.nextInt(1000)));
          }
          expect(reclaims, before, reason: 'round $round before full hide');

          act(idle.cancel);
          accepted = round.isEven;
          act(idle.hidden);
          final beforePause = 1 + random.nextInt(58);
          final paused = random.nextInt(60 - beforePause);
          elapse(Duration(seconds: beforePause));
          act(idle.pause);
          elapse(Duration(seconds: paused));
          act(idle.resume);
          elapse(Duration(seconds: 59 - beforePause - paused));
          expect(reclaims, before, reason: 'round $round at 59 seconds');
          elapse(const Duration(seconds: 1));
          expect(reclaims, before + 1, reason: 'round $round at 60 seconds');
          expect(clock.pendingTimers, isEmpty);
          if (!accepted) {
            // Refusal must remain dormant even after more prepare attempts.
            act(idle.pause);
            act(idle.resume);
          }
          elapse(const Duration(minutes: 2));
          expect(reclaims, before + 1, reason: 'round $round never retries');
        }
        expect(successes, 100);
        expect(refusals, 100);
        act(idle.hidden);
        elapse(const Duration(seconds: 59));
        act(idle.dispose);
        // Late lifecycle signals cannot resurrect a disposed timer.
        act(idle.hidden);
        act(idle.pause);
        act(idle.resume);
        act(idle.cancel);
        elapse(const Duration(hours: 1));
        expect(reclaims, 200);
        expect(clock.pendingTimers, isEmpty);
      });
    },
  );

  for (final kind in ['messages', 'notifications']) {
    testWidgets('$kind hover preserves hidden deadline; show cancels it', (
      tester,
    ) async {
      final native = MethodChannel('starbridge/$kind-primary');
      final calls = <String>[];
      messenger.setMockMethodCallHandler(native, (call) async {
        calls.add(call.method);
        return true;
      });
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: kind,
        messages: social.Port(),
        inbox: inbox,
        navigate: (_) async {},
      );
      await binding.open();
      await social.native(native.name, 'hidden', {'opening': 1});
      await tester.pump(const Duration(seconds: 20));
      expect(await binding.prepare(), isTrue);
      await tester.pump(const Duration(seconds: 39));
      expect(calls.where((c) => c == 'reclaim'), isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(calls.where((c) => c == 'reclaim'), hasLength(1));
      await tester.pump(const Duration(hours: 1));
      expect(calls.where((c) => c == 'reclaim'), hasLength(1));
      calls.clear();
      await social.native(native.name, 'hidden', {'opening': 1});
      await binding.open();
      await tester.pump(const Duration(minutes: 11));
      expect(calls.where((c) => c == 'reclaim'), isEmpty);
      await social.native(native.name, 'hidden', {'opening': 2});
      await tester.pump(const Duration(minutes: 1));
      expect(calls.where((c) => c == 'reclaim'), hasLength(1));
      binding.dispose();
      inbox.dispose();
      await tester.pump();
      messenger.setMockMethodCallHandler(native, null);
    });
  }

  test('memory blockers are conservative and only retain display state', () {
    final memory = AuxiliaryWindowMemory();
    var draft = true;
    final owner = Object();
    memory.blockers[owner] = () => draft;
    memory.readers[owner] = () => memory.values['tab'] = 'trade';
    expect(memory.capture()['canReclaim'], isFalse);
    draft = false;
    final captured = memory.capture();
    expect(captured['canReclaim'], isTrue);
    final rebuilt = AuxiliaryWindowMemory()..restore(captured['state']);
    expect(rebuilt.values['tab'], 'trade');
    memory.remove(owner);
    expect(memory.blockers, isEmpty);
  });

  testWidgets('friends hover preserves original hidden deadline exactly once', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(friends.channel, (call) async {
      calls.add(call.method);
      return true;
    });
    final binding = FriendsWindowBinding(
      create: (publish) => MenuFriendsSession(friends.Port(), publish),
      openChat: (_, _) async {},
      openMessages: (_) async {},
      onOpeningFailed: () {},
      openProfile: (_) async {},
    );
    await binding.open();
    await friends.fromNative('hidden', {'opening': 1});
    await tester.pump(const Duration(seconds: 20));
    expect(await binding.prepare(), isTrue);
    await tester.pump(const Duration(seconds: 39));
    expect(calls.where((c) => c == 'reclaim'), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((c) => c == 'reclaim'), hasLength(1));
    await tester.pump(const Duration(hours: 1));
    expect(calls.where((c) => c == 'reclaim'), hasLength(1));
    binding.dispose();
    await tester.pump();
    messenger.setMockMethodCallHandler(friends.channel, null);
  });

  test('draft in another conversation blocks reclaim until cleared', () async {
    final module = DirectMessagesModule(_TwoConversations());
    await module.refresh();
    await module.open(module.rows.first);
    module.editDraft('draft in first conversation');
    await module.open(module.rows.last);
    expect(module.hasDraft, isFalse);
    expect(module.hasUnsentInput, isTrue);
    await module.open(module.rows.first);
    module.clearDraft();
    expect(module.hasUnsentInput, isFalse);
    module.dispose();
  });

  test(
    'failed outgoing message blocks reclaim without composer text',
    () async {
      final module = DirectMessagesModule(
        social.Port(),
        sendRetryDelays: const [],
      );
      await module.refresh();
      await module.open(module.rows.first);
      module.editDraft('pending delivery');
      await module.send();
      expect(module.hasDraft, isFalse);
      expect(module.hasUnsentInput, isTrue);
      module.dispose();
    },
  );

  testWidgets('rebuilt chat restores selected conversation and trade tab', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const surface = MethodChannel('starbridge/messages-surface');
    Map<String, Object?>? retained;
    var targetVersion = 1;
    final selected = Conversation(
      'retained-ref',
      'Retained',
      '',
      DateTime(2026),
      0,
      'friend',
      conversationKey: 'retained-key',
    );
    messenger.setMockMethodCallHandler(surface, (call) async {
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'retainedState': ?retained,
          'view': jsonEncode({
            'scope': 'fixture',
            'targetVersion': targetVersion,
            'target': encodeConversation(social.row),
            'supportsSending': true,
            'tradeChat': true,
          }),
        };
      }
      if (call.method == 'rpc') {
        final args = call.arguments as Map;
        if (args['op'] == 'directory') {
          return [encodeConversation(social.row), encodeConversation(selected)];
        }
        if (args['op'] == 'history') {
          return {
            'ref': args['ref'],
            'messages': [],
            'oldest': 0,
            'latest': 0,
            'hasOlder': false,
            'state': 'friend',
            'canSend': true,
          };
        }
        if (args['op'] == 'trade') {
          return {
            'rows': args['operation'] == 'conversations'
                ? [
                    {'ref': 'trade-ref', 'name': 'Trader', 'unreadCount': 0},
                  ]
                : [],
            'count': 0,
          };
        }
        return true;
      }
      return null;
    });
    Future<void> mount() async {
      await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    await mount();
    final module = tester
        .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
        .sharedModule!;
    await module.openFriend(selected);
    expect(module.selected?.ref, selected.ref);
    module.editDraft('unsent');
    await tester.pump();
    final blocked =
        await social.native(surface.name, 'captureIdleState', null) as Map;
    expect(blocked['canReclaim'], isFalse);
    module.clearDraft();
    final switcher = tester.widget<TradeChatGroupSwitch>(
      find.byType(TradeChatGroupSwitch),
    );
    switcher.onChanged(true);
    await tester.pump();
    final trade = tester
        .widget<MarketplaceTradeChatView>(find.byType(MarketplaceTradeChatView))
        .c;
    await trade.open('trade-ref');
    await tester.pump();
    final composer = find.descendant(
      of: find.byType(TradeChatComposer),
      matching: find.byType(TextField),
    );
    await tester.enterText(composer, 'trade draft');
    expect(
      (await social.native(surface.name, 'captureIdleState', null)
          as Map)['canReclaim'],
      isFalse,
    );
    await tester.enterText(composer, '');
    trade.attachment = const MarketChatAttachment('order', 'Order');
    expect(
      (await social.native(surface.name, 'captureIdleState', null)
          as Map)['canReclaim'],
      isFalse,
    );
    trade.attachment = null;
    final captured =
        await social.native(surface.name, 'captureIdleState', null) as Map;
    expect(captured['canReclaim'], isTrue);
    retained = Map<String, Object?>.from(captured['state'] as Map);
    expect(retained['tradeTab'], isTrue);
    expect(retained['tradeRef'], 'trade-ref');
    await tester.pumpWidget(const SizedBox());
    await mount();
    expect(
      tester
          .widget<TradeChatGroupSwitch>(find.byType(TradeChatGroupSwitch))
          .trade,
      isTrue,
    );
    expect(
      tester
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!
          .selected
          ?.ref,
      selected.ref,
    );
    expect(
      tester
          .widget<MarketplaceTradeChatView>(
            find.byType(MarketplaceTradeChatView),
          )
          .c
          .openRef,
      'trade-ref',
    );
    // A hover can already have restored the old snapshot before a new click
    // supplies an explicit target. That live update must switch to private chat.
    targetVersion++;
    await social.native(surface.name, 'snapshot', {
      'opening': 2,
      'revision': 2,
      'view': jsonEncode({
        'scope': 'fixture',
        'targetVersion': targetVersion,
        'target': encodeConversation(social.row),
        'tradeChat': true,
        'supportsSending': true,
      }),
    });
    await tester.pump();
    await tester.pump();
    expect(
      tester
          .widget<TradeChatGroupSwitch>(find.byType(TradeChatGroupSwitch))
          .trade,
      isFalse,
    );
    expect(
      tester
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!
          .selected
          ?.ref,
      social.row.ref,
    );
    final rebuilt = tester
        .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
        .sharedModule!;
    rebuilt.back();
    tester
        .widget<TradeChatGroupSwitch>(find.byType(TradeChatGroupSwitch))
        .onChanged(false);
    await tester.pump();
    final directory =
        await social.native(surface.name, 'captureIdleState', null) as Map;
    retained = Map<String, Object?>.from(directory['state'] as Map);
    await tester.pumpWidget(const SizedBox());
    await mount();
    expect(
      tester
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!
          .selected,
      isNull,
      reason: 'The directory must not reopen a previously selected target.',
    );
    expect(
      tester
          .widget<TradeChatGroupSwitch>(find.byType(TradeChatGroupSwitch))
          .trade,
      isFalse,
    );
    // An explicit new target must win over the old saved directory/tab.
    targetVersion++;
    retained['tradeTab'] = true;
    await tester.pumpWidget(const SizedBox());
    await mount();
    expect(
      tester
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!
          .selected
          ?.ref,
      social.row.ref,
    );
    expect(
      tester
          .widget<TradeChatGroupSwitch>(find.byType(TradeChatGroupSwitch))
          .trade,
      isFalse,
    );
    await social.native(surface.name, 'snapshot', {
      'opening': 3,
      'revision': 3,
      'view': jsonEncode({
        'scope': 'new-fixture',
        'targetVersion': 0,
        'tradeChat': true,
        'supportsSending': true,
      }),
    });
    await tester.pump();
    final newScope =
        await social.native(surface.name, 'captureIdleState', null) as Map;
    expect(
      (newScope['state'] as Map)['tradeRef'],
      isNull,
      reason: 'A retired scope cannot restore the previous trade target.',
    );
    await tester.pumpWidget(const SizedBox());
    messenger.setMockMethodCallHandler(surface, null);
  });
}
