import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

// Like the separate window's port: published directory reads included.
final class _RefusingPort
    implements DirectMessagesPort, DirectMessageDirectoryUpdatesPort {
  int directories = 0;
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async {
    directories++;
    throw const DirectReadFailure('identity_unavailable');
  }

  @override
  Future<List<Conversation>> receiveDirectory() => directory();
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) =>
      throw const DirectReadFailure('identity_unavailable');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

/// 0.7.4 TODO 29 (R2 P2): a module with its own polling (the separate
/// window's) read again every second while the Host refused the identity;
/// the failure cleared the context and reset the backoff each time.
void main() {
  testWidgets('a refused identity backs off instead of reading every second', (
    tester,
  ) async {
    final port = _RefusingPort();
    final module = DirectMessagesModule(port);
    await module.refresh();
    expect(module.error, 'identity_unavailable');
    final lease = module.observeVisibleReception(() => true);
    final start = port.directories;
    for (var second = 0; second < 20; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final reads = port.directories - start;
    lease.dispose();
    module.dispose();
    await tester.pump();
    // Backoff 2, 4, 8, 16 s: at most five reads in twenty seconds, where the
    // old path read about twenty times.
    expect(reads, greaterThan(0));
    expect(reads, lessThanOrEqualTo(5));
    expect(module.error, 'identity_unavailable');
  });
}
