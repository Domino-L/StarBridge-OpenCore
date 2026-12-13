import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_unread.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';

import '../../app/social_windows/social_window_test.dart' show Port, native;

// FIX8/FIX9 memory-only SCM semantics: each gate release clears the entire
// conversation then present, with no message-ID cutoff. Each write has a gate
// so the primary and detached paths can overlap in a deterministic order.
class Fix10Port implements MarketplaceChatPort, MarketplaceChatReadPort {
  final pushes = StreamController<MarketRow>.broadcast(sync: true);
  final messages = <String, List<MarketRow>>{'a': [], 'b': []};
  final pending = <String, int>{'a': 0, 'b': 0};
  final reads = <String>[];
  final writes = <Completer<void>>[];
  Completer<void>? directoryGate, totalGate;
  int id = 0, directories = 0, totals = 0, totalFailures = 0;

  @override
  bool get chatSupported => true;
  @override
  Stream<MarketRow> get chatPushes => pushes.stream;

  MarketRow push({String ref = 'a', bool notify = true}) {
    final message = <String, Object?>{
      'id': ++id,
      'mine': false,
      'content': 'fixture $id',
    };
    messages[ref]!.add(message);
    pending[ref] = pending[ref]! + 1;
    if (notify) pushes.add({'kind': 'message', 'ref': ref, 'message': message});
    return message;
  }

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    switch (op) {
      case 'conversations':
        directories++;
        final rows = [
          for (final ref in messages.keys)
            {'ref': ref, 'name': 'Fixture $ref', 'unread': pending[ref]},
        ];
        if (directoryGate case final gate?) await gate.future;
        return {'rows': rows};
      case 'history':
        return {
          'rows': input['before'] == null
              ? messages[input['ref']]!.reversed.take(25).toList()
              : <MarketRow>[],
        };
      case 'unread':
        totals++;
        if (totalFailures > 0) {
          totalFailures--;
          throw const MarketplaceTradeError('marketplace.unavailable');
        }
        final count = pending.values.fold<int>(0, (a, b) => a + b);
        if (totalGate case final gate?) await gate.future;
        return {'count': count};
      default:
        return {};
    }
  }

  @override
  Future<MarketRow> readChat(MarketRow input, bool Function() admitted) async {
    if (!admitted()) return {'confirmed': false};
    final ref = input['ref'] as String;
    final index = reads.length;
    reads.add(ref);
    await writes[index].future;
    pending[ref] = 0;
    return {'confirmed': true};
  }

  void release() {
    for (final gate in [...writes, directoryGate, totalGate]) {
      if (gate != null && !gate.isCompleted) gate.complete();
    }
    directoryGate = totalGate = null;
  }
}

class Fix10Fixture {
  final port = Fix10Port();
  late final chat = MarketplaceChatController(port);

  Future<void> load() async {
    await chat.loadConversations();
    await chat.loadUnread();
  }

  Future<void> open() async {
    chat.setVisible(true);
    await chat.open('a');
  }

  int get rawA => TradeChatUnreadLedger.rawCount(
    chat.conversations.singleWhere((r) => r['ref'] == 'a'),
  );

  Future<void> clean(WidgetTester t) async {
    port.release();
    chat.setVisible(false);
    await t.pumpAndSettle();
    chat.dispose();
    unawaited(port.pushes.close());
    await t.pump();
  }
}

// Same MethodChannel/primary binding/child port seam as FIX9. No real engine,
// host, network, credentials, visual client, or screen-row finder is involved.
class Fix10Window {
  Fix10Window(this.f) {
    messenger.setMockMethodCallHandler(
      channel,
      (c) async => c.method == 'show' ? true : null,
    );
    binding = SocialWindowBinding(
      kind: 'messages',
      messages: Port(),
      inbox: inbox,
      navigate: (_) async {},
      tradeChat: f.chat,
      channel: channel,
    );
    port = WindowTradeChatPort(
      (op, input) => native(channel.name, 'rpc', {...args, 'op': op, ...input}),
    );
    chat = MarketplaceChatController(port);
  }

  final Fix10Fixture f;
  final channel = const MethodChannel('starbridge/messages-primary');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final inbox = NotificationInboxController(null);
  late final SocialWindowBinding binding;
  late final WindowTradeChatPort port;
  late final MarketplaceChatController chat;
  int serial = 0;

  Map<String, Object?> get args => {
    'opening': binding.snapshot['opening'],
    'scope': binding.scope,
  };

  Future<void> viewport(String ref) async {
    await native(channel.name, 'rpc', {
      ...args,
      'op': 'viewport',
      'tradeRef': ref,
    });
  }

  Future<void> open() async {
    await binding.open();
    await native(channel.name, 'viewportActive', {...args, 'active': true});
    await viewport('a');
    port.accept(<Object?>[]);
    chat.setVisible(true);
    await chat.loadConversations();
    await chat.loadUnread();
    await chat.open('a');
  }

  void relay(MarketRow push) => port.accept([
    {'serial': ++serial, 'push': push},
  ]);

  void message(MarketRow message, {String ref = 'a'}) =>
      relay({'kind': 'message', 'ref': ref, 'message': message});

  Future<void> hide() async {
    chat.setVisible(false);
    await native(channel.name, 'hidden', args);
    await chat.close();
  }

  void dispose() {
    chat.setVisible(false);
    chat.dispose();
    unawaited(port.close());
    binding.dispose();
    inbox.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  }
}

void main() {
  for (final detached in [false, true]) {
    final path = detached ? 'relay' : 'primary';
    testWidgets('FIX10 $path stale A three never deducts B total one', (
      t,
    ) async {
      final f = Fix10Fixture();
      Fix10Window? window;
      try {
        for (var i = 0; i < 3; i++) {
          f.port.push(notify: false);
        }
        await f.load();
        if (detached) {
          window = Fix10Window(f);
          await window.open();
        } else {
          await f.open();
        }
        f.port.pending['a'] = 0; // Read A on the website, no directory refresh.
        final b = f.port.push(ref: 'b');
        window?.message(b, ref: 'b');
        await t.pumpAndSettle();
        expect(f.rawA, 3);
        expect(f.chat.serverUnread, 1);
        expect(f.chat.unreadValue.value, 1);
        final actor = window?.chat ?? f.chat;
        expect(actor.openConversation?['_rawUnread'], 3);

        final total = f.port.totalGate = Completer<void>();
        final directory = f.port.directoryGate = Completer<void>();
        final read = Completer<void>();
        f.port.writes.add(read);
        final before = f.port.totals, lists = f.port.directories;
        actor.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        read.complete();
        await t.pumpAndSettle();
        expect(
          f.chat.unreadValue.value,
          1,
          reason: 'Before total requery returns',
        );
        expect(f.chat.serverUnread, 1);
        expect(f.port.totals, greaterThan(before));
        expect(f.port.directories, lists);
        expect(actor.openConversation?['unread'], 0);
        expect(f.rawA, 0);
        total.complete();
        f.port.totalGate = null;
        await t.pumpAndSettle(); // No later push or explicit refresh.
        expect(directory.isCompleted, isFalse);
        expect(f.chat.serverUnread, 1);
        expect(f.chat.unreadValue.value, 1);
        expect(actor.openConversation?['unread'], 0);
        expect(f.rawA, 0);
      } finally {
        f.port.release();
        await t.pumpAndSettle();
        window?.dispose();
        await f.clean(t);
      }
    });

    testWidgets('FIX10 $path zero total before directory survives closing', (
      t,
    ) async {
      final f = Fix10Fixture();
      Fix10Window? window;
      try {
        await f.load();
        if (detached) {
          window = Fix10Window(f);
          await window.open();
        } else {
          await f.open();
        }
        final initial = f.port.push();
        window?.message(initial);
        await t.pumpAndSettle();
        final actor = window?.chat ?? f.chat;
        final read = Completer<void>();
        f.port.writes.add(read);
        actor.activity.userActivity();
        await t.pumpAndSettle();
        expect(f.port.reads, ['a']);
        if (window != null) await window.viewport('b');
        await actor.open('b');
        final later = f.port.push();
        window?.message(later);
        await t.pumpAndSettle();
        expect(f.rawA, 2);
        final directory = f.port.directoryGate = Completer<void>();
        // Model SCM's clear and the scalar notification arriving BEFORE the
        // read reply. _writing alone must supply the independent ID lower bound.
        f.port.pending['a'] = 0;
        final zero = <String, Object?>{'kind': 'unread', 'count': 0};
        f.port.pushes.add(zero);
        window?.relay(zero);
        await t.pumpAndSettle();
        expect(f.chat.serverUnread, 0);
        expect(f.rawA, 2);
        expect(f.chat.unreadValue.value, 1);
        expect(actor.unreadValue.value, 1);
        final lists = f.port.directories, totals = f.port.totals;
        read.complete();
        await t.pumpAndSettle();
        expect(f.port.directories, lists);
        expect(f.port.totals, greaterThan(totals));
        expect(f.chat.serverUnread, 0);
        expect(f.rawA, 2, reason: 'No directory refresh after confirmation');
        expect(f.chat.unreadValue.value, 1);
        expect(actor.unreadValue.value, 1);
        if (window != null) {
          await window.hide();
        } else {
          actor.setVisible(false);
          await actor.close();
        }
        await t.pumpAndSettle();
        expect(directory.isCompleted, isFalse);
        expect(
          f.chat.unreadValue.value,
          1,
          reason: 'Closed, no directory refresh',
        );
        expect(f.port.reads, ['a']);
      } finally {
        f.port.release();
        await t.pumpAndSettle();
        window?.dispose();
        await f.clean(t);
      }
    });
  }

  testWidgets('FIX10 detached and primary overlapping reads retain later A', (
    t,
  ) async {
    final f = Fix10Fixture();
    final window = Fix10Window(f);
    try {
      await f.load();
      await f.open();
      await window.open();
      window.message(f.port.push());
      await t.pumpAndSettle();
      final first = Completer<void>(), second = Completer<void>();
      f.port.writes.addAll([first, second]);
      window.chat.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a']);
      f.chat.activity.userActivity();
      await t.pumpAndSettle();
      expect(f.port.reads, ['a', 'a']);
      first.complete();
      await t.pumpAndSettle();
      expect(second.isCompleted, isFalse);
      await window.viewport('b');
      await window.chat.open('b');
      await f.chat.open('b');
      window.message(f.port.push()); // Only the second write is still pending.
      await t.pumpAndSettle();
      final directory = f.port.directoryGate = Completer<void>();
      second.complete(); // SCM clears this later ID as well.
      await t.pumpAndSettle();
      expect(f.port.pending['a'], 0);
      expect(f.chat.serverUnread, 0);
      expect(directory.isCompleted, isFalse);
      expect(f.chat.unreadValue.value, 1);
      await window.hide();
      await t.pumpAndSettle();
      expect(f.chat.unreadValue.value, 1);
      expect(f.port.reads, ['a', 'a']);
    } finally {
      f.port.release();
      await t.pumpAndSettle();
      window.dispose();
      await f.clean(t);
    }
  });

  test('FIX10 write tickets finish independently and lower bounds do not add twice', () {
    final ledger = TradeChatUnreadLedger();
    final first = ledger.captureWrite('a');
    final second = ledger.captureWrite('a');
    first(false);
    first(true); // An already finished ticket cannot consume the other one.
    ledger.messageReceived('a', id: 1);
    expect(ledger.displayTotal(0, const []), 1);
    second(true);
    expect(ledger.displayTotal(0, const []), 1);
    expect(
      ledger.displayTotal(1, [
        {'ref': 'a', 'unread': 0},
      ]),
      1,
    );
    ledger.reset();
    final old = ledger.captureWrite('a'); // Still in flight across the reset.
    ledger.messageReceived('a', id: 9);
    ledger.reset();
    final next = ledger.captureWrite('a');
    ledger.messageReceived('a', id: 2);
    old(true); // A genuinely pending previous-owner completion is isolated.
    expect(ledger.displayTotal(0, const []), 1);
    next(false);
    expect(ledger.displayTotal(0, const []), 0);
    old(false);
    expect(ledger.displayTotal(0, const []), 0);
  });
}
