import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/direct_message_refresh.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/platform/window/taskbar_attention_binding.dart';

final class InboxPort implements DirectMessagesPort, DirectMessageActivityPort {
  final activity = StreamController<void>.broadcast();
  @override
  Stream<void> get changes => activity.stream;
  final events = StreamController<void>.broadcast();
  int reads = 0, cancels = 0, histories = 0;
  bool fail = false, closed = false;
  Completer<List<Conversation>>? pending;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<List<Conversation>> directory() async {
    reads++;
    if (fail) throw const DirectReadFailure('unavailable');
    return pending == null ? [] : await pending!.future;
  }
  @override
  Future<DirectPage> history(String ref, {int before = 0, int after = 0}) async {
    histories++; throw StateError('Background source must not read history');
  }
  @override
  void cancel() { cancels++; }
  @override
  Future<void> close() async { closed = true; await events.close(); await activity.close(); }
}

void main() {
  final signedOut = const AccountProjection.loading().copyWith(sessionState: AccountSessionState.signedOut);
  final signedIn = signedOut.copyWith(sessionState: AccountSessionState.legacySignedIn);
  testWidgets('a directory reply within five seconds only updates the baseline', (
    tester,
  ) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort();
    final quiet = ValueNotifier(false);
    final source = DirectMessageRefresh(port, account);
    var elapsed = const Duration(seconds: 5);
    final publications = <Map<String, Object?>>[];
    var chatFlashes = 0;
    final attention = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [quiet, source.unread],
      pending: () => source.unread.value > 0,
      reduceMotion: () => false,
      chatFlash: TaskbarChatFlash(
        flashPending: () => false,
        messagesPending: () => source.unread.value > 0,
        mode: () => 'always',
        arrivals: source.arrivals,
        quiet: () => quiet.value,
        postQuietBaselineActive: () => elapsed < const Duration(seconds: 5),
      ),
      publish: (value) async => publications.add(value),
      publishArrival: () async { chatFlashes++; },
    );
    addTearDown(() {
      attention.dispose();
      source.dispose();
      quiet.dispose();
      account.dispose();
    });
    Future<Completer<List<Conversation>>> startRead() async {
      final read = port.pending = Completer<List<Conversation>>();
      port.activity.add(null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      return read;
    }
    List<Conversation> directory(int unread) => [
      Conversation('peer', 'Peer', '', DateTime.utc(2026), unread, 'friend'),
    ];
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 1);
    quiet.value = true;
    final quietRead = await startRead();
    expect(port.reads, 2);
    elapsed = const Duration(seconds: 4);
    quiet.value = false;
    quietRead.complete(directory(2));
    await tester.pump();
    expect(source.unread.value, 2);
    expect(publications.last['pending'], isTrue);
    expect(publications.last['messagesPending'], isFalse);
    expect(chatFlashes, 0);

    elapsed += const Duration(seconds: 1);
    final freshRead = await startRead();
    expect(port.reads, 3);
    freshRead.complete(directory(3));
    await tester.pump();
    expect(source.unread.value, 3);
    expect(publications.last['messagesPending'], isTrue);
    expect(chatFlashes, 1);
    attention.dispose();
    source.dispose();
    await tester.pump();
  });

  testWidgets('first unread after an idle five-second window flashes', (tester) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort();
    final quiet = ValueNotifier(true);
    final source = DirectMessageRefresh(port, account);
    var elapsed = Duration.zero;
    final publications = <Map<String, Object?>>[];
    var chatFlashes = 0;
    final attention = TaskbarAttentionBinding(
      scope: TaskbarAttentionScope(),
      changes: [quiet, source.unread],
      pending: () => source.unread.value > 0,
      reduceMotion: () => false,
      chatFlash: TaskbarChatFlash(
        flashPending: () => false,
        messagesPending: () => source.unread.value > 0,
        mode: () => 'always',
        arrivals: source.arrivals,
        quiet: () => quiet.value,
        postQuietBaselineActive: () => elapsed < const Duration(seconds: 5),
      ),
      publish: (value) async => publications.add(value),
      publishArrival: () async {
        chatFlashes++;
      },
    );
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 1);
    expect(source.unread.value, 0);
    quiet.value = false;
    elapsed += const Duration(seconds: 5, milliseconds: 1);
    final read = port.pending = Completer<List<Conversation>>();
    port.activity.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 2);
    read.complete([
      Conversation('peer', 'Peer', '', DateTime.utc(2026), 1, 'friend'),
    ]);
    await tester.pump();
    expect(source.unread.value, 1);
    expect(publications.last['pending'], isTrue);
    expect(publications.last['messagesPending'], isTrue);
    expect(chatFlashes, 1);
    attention.dispose();
    source.dispose();
    quiet.dispose();
    account.dispose();
    await tester.pump();
  });

  testWidgets('invalidated pending directory cannot restore former account unread', (tester) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort()..pending = Completer();
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(milliseconds: 1));
    final old = port.pending!;
    port.events.add(null);
    await tester.pump();
    port.pending = null;
    old.complete([Conversation('old', 'Old', '', DateTime.utc(2026), 9, 'friend')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(source.unread.value, 0);
    expect(port.reads, 2);
    source.dispose(); account.dispose();
    await tester.pump();
  });
  testWidgets('global unread follows directory without opening friends and clears on logout', (tester) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort()..pending = Completer();
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(milliseconds: 1));
    port.pending!.complete([
      Conversation('peer', 'Peer', '', DateTime.utc(2026), 2, 'friend'),
    ]);
    await tester.pump();
    expect(source.unread.value, 2);
    account.value = signedOut;
    expect(source.unread.value, 0);
    source.dispose(); account.dispose();
    await tester.pump();
  });
  testWidgets('activity wake bypasses polling and queues a change during an active read', (tester) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort();
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 1);
    port.pending = Completer();
    port.activity.add(null);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 2);
    port.activity.add(null);
    await tester.pump();
    final pending = port.pending!;
    port.pending = null;
    pending.complete([]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 3);
    source.dispose(); account.dispose();
    await tester.pump();
  });
  testWidgets('app lifetime inbox refresh is read-only, serialized and stopped on logout', (tester) async {
    final account = ValueNotifier(signedOut);
    final port = InboxPort();
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(seconds: 30));
    expect(port.reads, 0);
    account.value = signedIn;
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 1);
    port.pending = Completer();
    await tester.pump(const Duration(seconds: 15));
    await tester.pump(const Duration(seconds: 45));
    expect(port.reads, 2);
    account.value = signedOut;
    port.pending!.complete([]);
    await tester.pump(const Duration(seconds: 30));
    expect(port.reads, 2);
    expect(port.histories, 0);
    expect(port.cancels, greaterThan(0));
    source.dispose(); account.dispose();
    await tester.pump();
    expect(port.closed, isTrue);
  });
  testWidgets('failed inbox reads back off and disposal cancels the timer', (tester) async {
    final account = ValueNotifier(signedIn);
    final port = InboxPort()..fail = true;
    final source = DirectMessageRefresh(port, account);
    await tester.pump(const Duration(milliseconds: 1));
    expect(port.reads, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(port.reads, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(port.reads, 2);
    source.dispose(); account.dispose();
    await tester.pump(const Duration(minutes: 3));
    expect(port.reads, 2);
  });
}
