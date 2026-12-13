import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_chat_copy.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';

import 'community_chat_controller_test.dart' show FakeChat;
import 'community_chat_panel_test.dart' show showChat;

const _lapsed = CommunityChatReadReceipt('rejected', error: 'refreshRequired');
final _notice = communityChatCopy['readRefreshRequired']!.$1;

int _fullReads(FakeChat port) =>
    port.reads.where((read) => read == (0, 0)).length;

void main() {
  testWidgets(
    'a lapsed reference rereads the latest page and retries quietly',
    (tester) async {
      final port = FakeChat()..heldReceipt = Completer();
      addTearDown(port.changes.close);
      await showChat(tester, port);
      expect(port.receipts, [12]);
      expect(_fullReads(port), 1);
      final held = port.heldReceipt!;
      port.heldReceipt = null;
      held.complete(_lapsed);
      await tester.pumpAndSettle();
      // The reread asks for the whole latest page, not only newer messages,
      // so the messages on screen carry fresh references for the retry.
      expect(_fullReads(port), 2);
      expect(port.receipts, [12, 12]);
      expect(find.text(_notice), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(port.receipts, [12, 12]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a refusal after the reread shows quiet grey text, no loop', (
    tester,
  ) async {
    final port = FakeChat()..receipt = _lapsed;
    addTearDown(port.changes.close);
    await showChat(tester, port);
    expect(port.receipts, [12, 12]);
    expect(_fullReads(port), 2);
    final text = find.text(_notice);
    expect(text, findsOneWidget);
    final colors = tester.element(text).tokens.colors;
    final style = tester.widget<Text>(text).style!;
    expect(style.color, colors.textDisabled);
    expect(style.color, isNot(colors.warning));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(port.receipts, [12, 12]);
    // The user's own retry rereads once more before it gives up again.
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(port.receipts, [12, 12, 12, 12]);
    expect(_fullReads(port), 3);
    expect(find.text(_notice), findsOneWidget);
    port.receipt = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(port.receipts, [12, 12, 12, 12, 12]);
    expect(find.text(_notice), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
