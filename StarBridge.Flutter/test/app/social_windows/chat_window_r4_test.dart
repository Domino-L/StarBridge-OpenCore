import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_reply.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'social_window_test.dart' show native, row;

void main() {
  setUpAll(loadFonts);
  for (final oldReplyFirst in [true, false]) {
    testWidgets(
      'R4 stale reply probe after same-scope recovery; oldReplyFirst=$oldReplyFirst',
      (t) async {
        const channel = MethodChannel('starbridge/messages-surface');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final oldReply = Completer<Object?>();
        final newReply = Completer<Object?>();
        var signedIn = false, probes = 0;
        Map snapshot(int revision) => {
          'opening': 1,
          'revision': revision,
          'view': jsonEncode({
            'scope': 'same-account',
            'targetVersion': revision >= 4 ? 2 : 1,
            'target': encodeConversation(row),
            'supportsSending': true,
            'replyCapable': true,
            'account': {'state': signedIn ? 'signedIn' : 'signedOut'},
          }),
        };
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'ready') return snapshot(1);
          if (call.method != 'rpc') return null;
          switch ((call.arguments as Map)['op']) {
            case 'repliesAvailable':
              probes++;
              return probes == 1 ? oldReply.future : newReply.future;
            case 'directory':
              return [encodeConversation(row)];
            case 'history':
              return {
                'ref': row.ref,
                'messages': [
                  {
                    'sequence': 1,
                    'id': 'original',
                    'incoming': true,
                    'text': 'Original message',
                    'time': DateTime(2026).toIso8601String(),
                  },
                ],
                'oldest': 1,
                'latest': 1,
                'hasOlder': false,
                'state': 'friend',
                'canSend': true,
              };
          }
          return false;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
        await t.pumpAndSettle();
        expect(probes, 1);
        signedIn = true;
        await native(channel.name, 'snapshot', snapshot(2));
        await t.pumpAndSettle();
        // Repeated snapshots while the recovered probe is pending reuse it.
        await native(channel.name, 'snapshot', snapshot(3));
        await t.pumpAndSettle();
        final probesBeforeOldReply = probes;
        if (!oldReplyFirst) {
          newReply.complete(true);
          await t.pumpAndSettle();
        }
        oldReply.completeError(
          PlatformException(code: 'messages.read.identity_lost'),
        );
        await t.pumpAndSettle();
        if (oldReplyFirst) {
          newReply.complete(true);
          await t.pumpAndSettle();
        }
        await native(channel.name, 'snapshot', snapshot(4));
        await t.pumpAndSettle();
        await t.tap(
          find.byType(DirectMessageBody),
          buttons: kSecondaryMouseButton,
        );
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
        expect(probesBeforeOldReply, 2);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      },
    );
  }

  testWidgets('R5 reply probe refused by a closed window retries on reopen', (
    t,
  ) async {
    const channel = MethodChannel('starbridge/messages-surface');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var signedIn = false, closed = false, probes = 0, opening = 1;
    Map snapshot(int revision) => {
      'opening': opening,
      'revision': revision,
      'view': jsonEncode({
        'scope': 'same-account',
        'targetVersion': opening,
        'target': encodeConversation(row),
        'supportsSending': true,
        'replyCapable': true,
        'account': {'state': signedIn ? 'signedIn' : 'signedOut'},
      }),
    };
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'ready') return snapshot(1);
      if (call.method != 'rpc') return null;
      switch ((call.arguments as Map)['op']) {
        case 'repliesAvailable':
          probes++;
          if (!signedIn) {
            throw PlatformException(code: 'messages.read.identity_lost');
          }
          if (closed) throw PlatformException(code: 'window.closed');
          return true;
        case 'directory':
          return [encodeConversation(row)];
        case 'history':
          return {
            'ref': row.ref,
            'messages': [
              {
                'sequence': 1,
                'id': 'original',
                'incoming': true,
                'text': 'Original message',
                'time': DateTime(2026).toIso8601String(),
              },
            ],
            'oldest': 1,
            'latest': 1,
            'hasOlder': false,
            'state': 'friend',
            'canSend': true,
          };
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
    await t.pumpAndSettle();
    expect(probes, 1);
    // The user closes the window while signed out, then signs in from the
    // main window: the recovery probe reaches a closed window.
    closed = true;
    signedIn = true;
    await native(channel.name, 'snapshot', snapshot(2));
    await t.pumpAndSettle();
    expect(probes, 2);
    // Reopened: same account state and scope, new opening.
    closed = false;
    opening = 2;
    await native(channel.name, 'snapshot', snapshot(3));
    await t.pumpAndSettle();
    await t.tap(find.byType(DirectMessageBody), buttons: kSecondaryMouseButton);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
    expect(probes, 3);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });

  testWidgets(
    'R6 late closed refusal after reopen retries once and keeps the draft',
    (t) async {
      const channel = MethodChannel('starbridge/messages-surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var signedIn = false, probes = 0, opening = 1;
      final hiddenReply = Completer<Object?>();
      Map snapshot(int revision) => {
        'opening': opening,
        'revision': revision,
        'view': jsonEncode({
          'scope': 'same-account',
          'targetVersion': opening >= 2 ? 2 : 1,
          'target': encodeConversation(row),
          'supportsSending': true,
          'replyCapable': true,
          'account': {'state': signedIn ? 'signedIn' : 'signedOut'},
        }),
      };
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') return snapshot(1);
        if (call.method != 'rpc') return null;
        switch ((call.arguments as Map)['op']) {
          case 'repliesAvailable':
            probes++;
            if (!signedIn) {
              throw PlatformException(code: 'messages.read.identity_lost');
            }
            if (probes == 2) return hiddenReply.future;
            return true;
          case 'directory':
            return [encodeConversation(row)];
          case 'history':
            return {
              'ref': row.ref,
              'messages': [
                {
                  'sequence': 1,
                  'id': 'original',
                  'incoming': true,
                  'text': 'Original message',
                  'time': DateTime(2026).toIso8601String(),
                },
              ],
              'oldest': 1,
              'latest': 1,
              'hasOlder': false,
              'state': 'friend',
              'canSend': true,
            };
        }
        return false;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await t.pumpAndSettle();
      expect(probes, 1);
      // Signed in from the main window while the chat window is hidden.
      signedIn = true;
      await native(channel.name, 'snapshot', snapshot(2));
      await t.pumpAndSettle();
      expect(probes, 2);
      // Reopened before the hidden probe answers; then it is refused late.
      opening = 2;
      await native(channel.name, 'snapshot', snapshot(3));
      await t.pumpAndSettle();
      hiddenReply.completeError(PlatformException(code: 'window.closed'));
      await t.pumpAndSettle();
      final afterLateRefusal = probes;
      await t.tap(
        find.byType(DirectMessageBody),
        buttons: kSecondaryMouseButton,
      );
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-menu-reply')), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      // A draft typed now survives closing and reopening the window.
      await t.enterText(find.byType(TextField).last, 'unsent draft');
      await t.pumpAndSettle();
      opening = 3;
      await native(channel.name, 'snapshot', snapshot(4));
      await t.pumpAndSettle();
      expect(find.text('unsent draft'), findsOneWidget);
      expect(probes, afterLateRefusal);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
