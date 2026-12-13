import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';

import 'social_window_test.dart' show native, row;

/// 0.7.4 TODO 29 (R1 P1): the separate window must not re-read the directory
/// on every snapshot after an identity loss. Each failure made the primary
/// report another loss and send a snapshot, whose pulse read again.
void main() {
  testWidgets('after an identity loss snapshots do not re-read the directory', (
    tester,
  ) async {
    const channel = MethodChannel('starbridge/messages-surface');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var refusing = false, directories = 0;
    Map snapshot(int revision, int losses) => {
      'opening': 1,
      'revision': revision,
      'view': jsonEncode({
        'scope': 'fixture',
        'targetVersion': 1,
        'identityLosses': losses,
        'supportsSending': true,
        'supportsRead': true,
      }),
    };
    messenger.setMockMethodCallHandler(channel, (c) async {
      if (c.method == 'ready') return snapshot(1, 0);
      if (c.method == 'rpc' && (c.arguments as Map)['op'] == 'directory') {
        directories++;
        if (refusing) {
          throw PlatformException(code: 'messages.read.identity_unavailable');
        }
        return [encodeConversation(row)];
      }
      return c.method == 'rpc' ? true : null;
    });
    await tester.pumpWidget(const SocialWindowApp(kind: 'messages'));
    await tester.pumpAndSettle();
    await native(channel.name, 'viewportActive', true);
    await tester.pumpAndSettle();
    expect(directories, greaterThan(0));

    refusing = true;
    final before = directories;
    await native(channel.name, 'snapshot', snapshot(2, 1));
    await tester.pump();
    await tester.pump();
    // An unrelated snapshot (activity, inbox) after the loss.
    await native(channel.name, 'snapshot', snapshot(3, 1));
    await tester.pump();
    await tester.pump();
    expect(directories, before);

    // A new scope (account changed) still starts over and reads.
    refusing = false;
    await native(channel.name, 'snapshot', {
      ...snapshot(4, 1),
      'view': jsonEncode({
        'scope': 'fixture-next',
        'targetVersion': 2,
        'identityLosses': 0,
        'supportsSending': true,
        'supportsRead': true,
      }),
    });
    await tester.pumpAndSettle();
    expect(directories, greaterThan(before));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    messenger.setMockMethodCallHandler(channel, null);
  });
}
