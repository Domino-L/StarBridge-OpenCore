import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import 'social_window_test.dart' as fixture;
import '../../features/friends/social_layout_test.dart' show loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  testWidgets('DM draft survives actual window teardown, capture and rebuild', (
    t,
  ) async {
    const surface = MethodChannel('starbridge/messages-surface');
    final drafts = <String, Map>{};
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final row = fixture.row;
    messenger.setMockMethodCallHandler(surface, (call) async {
      if (call.method == 'ready') {
        return {
          'opening': 1,
          'revision': 1,
          'view': jsonEncode({
            'scope': 'fixture-A',
            'targetVersion': 1,
            'drafts': true,
            'target': encodeConversation(row),
            'supportsTradeContext': true,
            'coreEnabled': true,
          }),
        };
      }
      if (call.method != 'rpc') return true;
      final a = call.arguments as Map;
      if (a['op'] == 'draftWrite') {
        drafts[a['key'] as String] = Map.of(a['value'] as Map);
        return true;
      }
      if (a['op'] == 'draftClear') {
        drafts.remove(a['key']);
        return true;
      }
      return switch (a['op']) {
        'directory' => [encodeConversation(row)],
        'history' => {
          'ref': row.ref,
          'messages': [],
          'oldest': 0,
          'latest': 0,
          'hasOlder': false,
          'state': 'friend',
          'canSend': true,
        },
        'draftRead' => drafts[a['key']] ?? {},
        _ => true,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
    DirectMessagesModule current() => t
        .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
        .sharedModule!;
    Future<void> mount() async {
      await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await t.pumpAndSettle();
    }

    await mount();
    current().editDraft('kept across windows');
    current().setOrderContext(const DirectOrderContext('order-1', 'Order'));
    await t.pumpAndSettle();
    for (var rebuild = 0; rebuild < 2; rebuild++) {
      final capture =
          await fixture.native(surface.name, 'captureIdleState', null) as Map;
      expect(capture['canReclaim'], isTrue);
      await t.pumpWidget(const SizedBox());
      await mount();
      expect(current().draft, 'kept across windows');
      expect(current().pendingOrder?.reference, 'order-1');
    }
    current().editDraft('');
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await mount();
    expect(current().draft, isEmpty);
    expect(current().pendingOrder, isNull);
    await t.pumpWidget(const SizedBox());
  });
}
