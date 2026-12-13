import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_thread_log.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

import 'marketplace_chat_catchup_test.dart' show CatchUpPort;

List<MarketRow> _rows(int lo, int hi) => [
  for (var id = lo; id <= hi; id++) {'id': id},
];

class _Port extends CatchUpPort {
  Object? corrupt;
  bool corruptPage = false;
  String? focusFailure;

  @override
  MarketRow page([int? before]) => corruptPage
      ? {
          'rows': <Object?>[..._rows(1, 20), corrupt],
        }
      : super.page(before);

  @override
  Future<MarketRow> chat(String op, [MarketRow input = const {}]) async {
    if (op == 'focus' && focusFailure != null) {
      calls.add((op, input));
      throw MarketplaceTradeError(focusFailure!);
    }
    return super.chat(op, input);
  }

  List<int?> get cursors => [
    for (final call in calls)
      if (call.$1 == 'history') call.$2['before'] as int?,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  MarketplaceChatController controller(_Port port) {
    final chat = MarketplaceChatController(port);
    addTearDown(chat.dispose);
    addTearDown(port.pushes.close);
    return chat;
  }

  for (final bad in <Object?>[
    'not a map',
    {'id': 0},
    {'id': 1.5},
  ]) {
    test(
      'whole page rejects corrupt row $bad without proof or messages',
      () async {
        final port = _Port()
          ..corruptPage = true
          ..corrupt = bad;
        final chat = controller(port);
        await chat.open('p1');
        expect(chat.threadFailed, isTrue);
        expect(chat.thread, isEmpty);
        expect(chat.threadUnconfirmed, isTrue);
        expect(chat.threadEnd, isFalse);
        expect(port.count('focus'), 0);
        port.corruptPage = false;
        port.addThrough(25);
        await chat.retryHistory();
        expect(chat.threadFailed, isFalse);
        expect(chat.thread, hasLength(20));
      },
    );
  }

  test(
    'failed older cursor retries exactly; newest failure still retries newest',
    () async {
      final port = _Port()..addThrough(25);
      final chat = controller(port);
      await chat.open('p1');
      port.failure = 'marketplace.network_error';
      await chat.loadOlder();
      expect(port.cursors.last, 6);
      expect(chat.threadFailed, isTrue);
      port.failure = null;
      await chat.retryHistory();
      expect(port.cursors, [null, 6, 6]);
      expect(chat.threadFailed, isFalse);
      expect(chat.thread.map((row) => row['id']), [
        for (var i = 1; i <= 25; i++) i,
      ]);
      port.failure = 'marketplace.network_error';
      await chat.catchUp();
      expect(chat.threadFailed, isTrue);
      port.failure = null;
      await chat.retryHistory();
      expect(port.cursors.takeLastTwo(), [null, null]);
      expect(chat.threadFailed, isFalse);
    },
  );

  testWidgets(
    'tick retries temporary focus after newest history once; refusal stays stopped',
    (tester) async {
      final port = _Port()
        ..addThrough(25)
        ..focusFailure = 'account.credential_temporarily_unavailable';
      final chat = controller(port)..setVisible(true);
      await chat.open('p1');
      final start = port.calls.length;
      port.corruptPage = true;
      port.corrupt = 'not a map';
      port.focusFailure = null;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pump();
      expect(port.calls.skip(start).map((call) => call.$1), [
        'conversations',
        'unread',
        'history',
      ]);
      expect(chat.threadFailed, isTrue);
      expect(port.count('focus'), 1);
      port.corruptPage = false;
      final recoveryStart = port.calls.length;
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pump();
      expect(port.calls.skip(recoveryStart).map((call) => call.$1), [
        'conversations',
        'unread',
        'history',
        'focus',
      ]);
      expect(chat.threadFailed, isFalse);
      expect(port.count('focus'), 2);
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pump();
      expect(port.count('focus'), 2);
      chat.setVisible(false);

      final refusedPort = _Port()
        ..addThrough(25)
        ..focusFailure = 'marketplace.forbidden';
      final refused = controller(refusedPort)..setVisible(true);
      await refused.open('p1');
      await tester.pump(MarketplaceChatController.reconciliationInterval);
      await tester.pump();
      expect(refusedPort.count('focus'), 1);
      expect(refused.focusReadError, 'marketplace.forbidden');
      refused.setVisible(false);
    },
  );

  test('server fields win while absent local attachment state survives', () {
    final log = TradeChatThreadLog()
      ..merge({
        'id': 1,
        'read': false,
        'attachmentMissing': true,
        'content': 'old',
      })
      ..apply([
        {'id': 1, 'read': true, 'content': 'server'},
      ]);
    expect(log.messages.single['read'], isTrue);
    expect(log.messages.single['content'], 'server');
    expect(log.messages.single['attachmentMissing'], isTrue);
    log.merge({'id': 1, 'read': false});
    expect(log.messages.single['read'], isFalse);
    log.apply([
      {'id': 1, 'attachmentMissing': false},
    ]);
    expect(log.messages.single['attachmentMissing'], isFalse);
  });

  test(
    'budget trims oldest proof without creating a gap or invalid cursor',
    () {
      final log = TradeChatThreadLog()..apply(_rows(1, 10));
      expect(log.end, isTrue);
      for (var lo = 11; lo <= 1050; lo += 20) {
        log.apply(_rows(lo, lo + 19));
      }
      expect(log.messages, hasLength(TradeChatThreadLog.rowBudget));
      expect(log.covered, [(lo: 51, hi: 1050)]);
      expect(log.before, 51);
      expect(log.hasGap, isFalse);
      expect(log.end, isFalse);
      // Paging older is the user's own expansion and is not trimmed again.
      log.apply(_rows(31, 50), before: log.before);
      expect(log.messages, hasLength(TradeChatThreadLog.rowBudget + 20));
      expect(log.before, 31);
      expect(log.hasGap, isFalse);
    },
  );

  test('budget preserves local-only and unproven rows on merge and apply', () {
    final log = TradeChatThreadLog()
      ..merge({'id': 1, 'attachmentMissing': true})
      ..apply(_rows(1, 10));
    for (var lo = 11; lo <= 1050; lo += 20) {
      log.apply(_rows(lo, lo + 19));
    }
    expect(log.contains(1), isTrue);
    expect(log.contains(2), isFalse);
    expect(
      log.messages.length,
      lessThanOrEqualTo(TradeChatThreadLog.rowBudget),
    );
    for (var id = 1051; id <= 2100; id++) {
      log.merge({'id': id});
    }
    expect(log.contains(1), isTrue);
    expect(log.contains(1050), isFalse);
    expect(log.contains(1051), isTrue);
    expect(log.contains(2100), isTrue);
    // Only protected/unproven rows remain: exceeding budget is safe.
    expect(log.contains(2099), isTrue);
  });
}

extension on List<int?> {
  Iterable<int?> takeLastTwo() => skip(length - 2);
}
