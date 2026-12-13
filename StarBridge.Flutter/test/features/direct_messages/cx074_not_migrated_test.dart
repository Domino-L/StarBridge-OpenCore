import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';

import '../friends/social_layout_test.dart' show app, size;
import 'bridge_direct_messages_test.dart' show Harness, reference;

const _reason = '这位好友的私信还没迁移到新系统，暂时无法发送';

// Keep fixtures and types available at 026825913. The bridge itself maps the
// full Host error; this port only supplies a directory so the page can open.
class _HistoryPort implements DirectMessagesPort {
  _HistoryPort(this.host);
  final Harness host;
  final peer = Conversation(
    reference,
    'Peer',
    '',
    DateTime.utc(2026),
    0,
    'friend',
  );
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async => [peer];
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) =>
      host.adapter.history(ref, before: before, after: after);
  @override
  void cancel() => host.adapter.cancel();
  @override
  Future<void> close() async {}
}

void main() {
  testWidgets(
    'CX-074 Host not_migrated history shows reason without refresh hint',
    (tester) async {
      size(tester, const Size(1200, 900));
      final host = Harness(error: 'directMessages.not_migrated');
      final port = _HistoryPort(host);
      final module = DirectMessagesModule(port);
      addTearDown(() async {
        module.dispose();
        await host.close();
      });
      await module.refresh();
      await module.open(port.peer);
      await tester.pumpWidget(
        app(
          DirectMessagesPage(
            createPort: () => port,
            sharedModule: module,
            onBack: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(_reason), findsWidgets);
      expect(find.textContaining('会话已失效'), findsNothing);
      expect(find.text('请刷新后重试。'), findsNothing);
      expect(module.error, 'not_migrated');
      expect(module.canSend, isFalse);
      // Both the notice and the empty history use the migration reason.
      expect(find.text(_reason), findsNWidgets(2));
    },
  );

  test('CX-074 Host send refusal is rejected with not_migrated', () async {
    final host = Harness(
      sendCapability: true,
      error: 'directMessages.not_migrated',
    );
    addTearDown(host.close);
    final result = await host.adapter.send(reference, 'hello', 'cx074-message');
    expect(result.status, 'rejected');
    expect(result.error, 'not_migrated');
  });
}
