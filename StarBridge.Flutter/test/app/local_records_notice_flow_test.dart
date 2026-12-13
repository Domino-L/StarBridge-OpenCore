import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/local_records_notice_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';

import '../features/local_records/local_records_test_support.dart';

void main() {
  testWidgets(
    'Local detailed records retries an upgrade receipt before relogin',
    (tester) async {
      final port = FakeRecordsPort()..persistNotice = false;
      final queue = StartupPromptQueue();
      final account = ValueNotifier(true);
      LocalRecordsNoticeFlow bind() => LocalRecordsNoticeFlow(
        port: port,
        account: account,
        eligible: () => account.value,
        ready: () => true,
        queue: queue,
        onAdjust: () {},
      );
      var flow = bind();
      addTearDown(() async {
        flow.dispose();
        queue.dispose();
        account.dispose();
        await port.changes.close();
      });
      await tester.pumpWidget(recordsApp(const SizedBox(), observers: [queue]));
      flow.wake();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final notice = find.byKey(const Key('local-records-upgrade-notice'));
      expect(notice, findsOneWidget);
      expect(port.notices, 1);
      expect(port.pending, isTrue);
      port.persistNotice = true;
      await tester.pump(const Duration(seconds: 1));
      expect(port.notices, 2);
      expect(port.pending, isFalse);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      flow.dispose();
      account.value = false;
      port.generation++;
      flow = bind();
      account.value = true;
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
      expect(port.notices, 2);
    },
  );

  for (final persist in [true, false]) {
    testWidgets(
      'one notice per running account when receipt persists=$persist',
      (tester) async {
        final port = FakeRecordsPort()..persistNotice = persist;
        final queue = StartupPromptQueue();
        final account = ValueNotifier(true);
        var adjusted = 0;
        LocalRecordsNoticeFlow bind() => LocalRecordsNoticeFlow(
          port: port,
          account: account,
          eligible: () => account.value,
          ready: () => true,
          queue: queue,
          onAdjust: () => adjusted++,
        );
        var flow = bind();
        addTearDown(() async {
          flow.dispose();
          queue.dispose();
          account.dispose();
          await port.changes.close();
        });
        await tester.pumpWidget(
          recordsApp(const SizedBox(), observers: [queue]),
        );
        flow.wake();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
        final notice = find.byKey(const Key('local-records-upgrade-notice'));
        expect(notice, findsOneWidget);
        expect(port.notices, 1);
        await tester.tap(find.text('去设置'));
        await tester.pumpAndSettle();
        expect(adjusted, 1);
        expect(notice, findsNothing);
        account.value = false;
        account.value = true;
        if (persist) {
          flow.dispose();
          flow = bind();
        }
        flow.wake();
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(notice, findsNothing);
        expect(port.notices, 1);
      },
    );
  }
}
