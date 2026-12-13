import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';

import 'social_window_test.dart' show row;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_ports.dart';
import 'package:starbridge_flutter/app/social_windows/window_generation.dart';

void main() {
  testWidgets(
    'stale send becomes retryable without publishing a receipt or auto retry',
    (tester) async {
      final guard = WindowGeneration();
      guard.update(opening: 1);
      final reply = Completer<Object?>();
      var sends = 0, notifications = 0, outcomes = 0;
      final port = WindowMessagesPort(
        (_, _) {
          sends++;
          return reply.future;
        },
        () => {'supportsSending': true},
        generation: guard,
      );
      final queue = DirectMessageSendQueue(
        sender: () => port,
        changed: () => notifications++,
        onResult: (_, _) => outcomes++,
      );
      queue.enqueue(row, 'message');
      await tester.pump();
      final before = notifications;
      guard.update(opening: 2);
      reply.completeError(
        PlatformException(code: 'messages.read.identity_lost'),
      );
      await tester.pump();
      await tester.pump(const Duration(minutes: 1));
      expect(sends, 1);
      expect(outcomes, 0);
      expect(notifications, before + 1);
      expect(
        queue.forConversation(row).single.state,
        DirectOutgoingState.failed,
      );
      queue.dispose();
      await port.close();
    },
  );

  for (final operation in ['directory', 'history', 'markRead']) {
    test(
      'module ignores late $operation without error, notification or draft loss',
      () async {
        final guard = WindowGeneration();
        guard.update(opening: 1, state: 'signedIn', scope: 'account');
        final reply = Completer<Object?>();
        var pending = false;
        final port = WindowMessagesPort(
          (op, _) async {
            if (pending && op == operation) return reply.future;
            if (op == 'directory') return [encodeConversation(row)];
            return {
              'ref': row.ref,
              'messages': [
                {
                  'sequence': 1,
                  'id': 'm1',
                  'incoming': true,
                  'text': 'original',
                  'time': DateTime(2026).toIso8601String(),
                },
              ],
              'oldest': 1,
              'latest': 1,
              'hasOlder': false,
              'state': 'friend',
              'canSend': true,
            };
          },
          () => {'supportsRead': true, 'supportsSending': true},
          generation: guard,
        );
        final module = DirectMessagesModule(port);
        await module.refresh();
        await module.open(module.rows.single);
        module.editDraft('retained draft');
        pending = true;
        final Future<Object?> result = switch (operation) {
          'directory' => module.receive(directoryOnly: true),
          'history' => module.load(),
          _ => module.markVisibleRead(1),
        };
        // Let nested asynchronous consumers start before retiring the opening.
        await Future<void>.delayed(Duration.zero);
        var notifications = 0;
        module.addListener(() => notifications++);
        guard.update(opening: 2, state: 'signedIn', scope: 'account');
        reply.completeError(
          PlatformException(code: 'messages.read.identity_lost'),
        );
        await result;
        expect(module.error, isNull);
        expect(module.readError, isNull);
        expect(module.directoryError, isNull);
        expect(module.draft, 'retained draft');
        expect(notifications, 0);
        module.dispose();
        await port.close();
      },
    );
  }

  for (final accountChange in [false, true]) {
    for (final fail in [false, true]) {
      for (final operation in [
        'directory',
        'published',
        'history',
        'markRead',
        'send',
        'sendReply',
        'sendTrade',
        'trade',
      ]) {
        test(
          'discards $operation account=$accountChange error=$fail without identity event',
          () async {
            final guard = WindowGeneration();
            guard.update(opening: 1, state: 'signedIn', scope: 'account');
            final response = Completer<Object?>();
            final port = WindowMessagesPort(
              (_, _) => response.future,
              () => {'scope': 'account'},
              generation: guard,
            );
            final trade = WindowTradeChatPort(
              (_, _) => response.future,
              generation: guard,
            );
            var events = 0;
            final subscription = port.readInvalidations.listen((_) => events++);
            final Future<Object?> result = switch (operation) {
              'directory' => port.directory(),
              'published' => port.receiveDirectory(),
              'history' => port.history('ref'),
              'markRead' => port.markRead('ref', 2),
              'send' => port.send('ref', 'body', 'id'),
              'sendReply' => port.sendReply('ref', 'body', 'id', 'original'),
              'sendTrade' => port.sendTrade('ref', 'body', 'id'),
              _ => trade.chat('history'),
            };
            final rejected = expectLater(
              result,
              throwsA(isA<WindowStaleResult>()),
            );
            guard.update(
              opening: accountChange ? 1 : 2,
              state: accountChange ? 'signedOut' : 'signedIn',
              scope: 'account',
            );
            if (fail) {
              response.completeError(
                PlatformException(code: 'messages.read.identity_lost'),
              );
            } else {
              // Deliberately malformed: stale values must be dropped before
              // decoding, receipts or send outcomes can affect the current UI.
              response.complete(Object());
            }
            await rejected;
            expect(events, 0);
            await subscription.cancel();
            await port.close();
            await trade.close();
          },
        );
      }
    }
  }
}
