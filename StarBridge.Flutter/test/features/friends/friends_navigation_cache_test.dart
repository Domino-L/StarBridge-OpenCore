import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'dart:async';

import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';

import 'friends_test.dart' show ready;
import '../direct_messages/direct_message_live_delivery_test.dart'
    show IncomingPort;

import 'social_layout_test.dart' show app;

void main() {
  testWidgets(
    'disposing outgoing chat cannot clear incoming viewport ownership',
    (tester) async {
      final owner = FriendsModule(CountingFriends());
      addTearDown(owner.dispose);
      final port = IncomingPort();
      final messages = DirectMessagesModule(port);
      addTearDown(messages.dispose);
      Widget chat(String key) => DirectMessagesPage(
        key: ValueKey(key),
        createPort: () => port,
        sharedModule: messages,
        onBack: () {},
      );
      await tester.pumpWidget(app(Stack(children: [chat('old')])));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(Stack(children: [chat('old'), chat('new')])));
      await tester.pumpAndSettle();
      final incoming = messages.isViewportCurrent;
      expect(incoming, isNotNull);
      await tester.pumpWidget(app(Stack(children: [chat('new')])));
      await tester.pumpAndSettle();
      expect(messages.isViewportCurrent, same(incoming));
      await tester.pumpWidget(const SizedBox());
      expect(messages.isViewportCurrent, isNull);
    },
  );

  test(
    'prefetch warms the shared snapshot without submitting uncommitted search',
    () async {
      final port = CountingFriends();
      final model = FriendsModule(port);
      addTearDown(model.dispose);
      await model.prefetch();
      await model.enter();
      expect(port.reads, 1);
      model.editQuery('Unsubmitted');
      await model.prefetch();
      expect(port.reads, 1);
      expect(model.query, 'Unsubmitted');
    },
  );

  test('ten quick returns reuse one read but expiry and explicit refresh remain fresh', () async {
    final port = CountingFriends();
    var now = DateTime(2026);
    final model = FriendsModule(port, now: () => now);
    addTearDown(model.dispose);
    await model.enter();
    for (var i = 0; i < 10; i++) {
      await model.enter();
    }
    expect(port.reads, 1);
    now = now.add(const Duration(seconds: 10));
    await model.enter();
    expect(port.reads, 2);
    await model.refresh();
    expect(port.reads, 3);
    now = now.subtract(const Duration(seconds: 1));
    await model.enter();
    expect(port.reads, 4);
    port.events.add(null);
    expect(model.snapshot, isNull);
    await Future<void>.delayed(Duration.zero);
    expect(port.reads, 5);
  });

  test('unused shared friend module does not add startup reads; failures are not cached', () async {
    final port = CountingFriends();
    final model = FriendsModule(port);
    addTearDown(model.dispose);
    port.events.add(null);
    await Future<void>.delayed(Duration.zero);
    expect(port.reads, 0);
    port.fail = true;
    await model.enter();
    await model.enter();
    expect(port.reads, 2);
    expect(model.snapshot, isNull);
    port.fail = false;
    await model.enter();
    expect(port.reads, 3);
  });
}

class CountingFriends implements FriendsPort {
  final events = StreamController<void>.broadcast(sync: true);
  int reads = 0;
  bool fail = false;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<FriendsReadResult> read({String? query}) async {
    reads++;
    return fail
        ? const FriendsReadResult(FriendsReadState.unavailable)
        : ready('Example', query: query);
  }

  @override
  void cancelPending() {}
  @override
  Future<void> close() => events.close();
}
