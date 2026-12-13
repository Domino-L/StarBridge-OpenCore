import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_reconnect_recovery.dart';
import 'package:starbridge_flutter/features/communities/community_chat_recovery.dart';

/// 0.7.4 TODO 77: an open chat is read once more after its live connection
/// really came back; never on a steady connection, never as a storm.
void main() {
  late DateTime now;
  late bool? health;
  late int reads;
  late Completer<void>? hold;

  ChatReconnectRecovery recovery() => ChatReconnectRecovery(
    healthy: () => health,
    recover: () async {
      reads++;
      await hold?.future;
    },
    now: () => now,
  );

  setUp(() {
    now = DateTime.utc(2026, 11, 24, 12);
    health = true;
    reads = 0;
    hold = null;
  });

  void advance(Duration by) => now = now.add(by);

  /// Healthy, interrupted for [down], healthy again.
  Future<void> interrupt(ChatReconnectRecovery r, Duration down) async {
    health = false;
    r.check();
    advance(down);
    r.check();
    health = true;
    r.check();
    await Future<void>.delayed(Duration.zero);
  }

  test('a steady connection never re-reads', () async {
    final r = recovery();
    for (var i = 0; i < 20; i++) {
      r.check();
      advance(const Duration(seconds: 1));
    }
    await Future<void>.delayed(Duration.zero);
    expect(reads, 0);
    r.dispose();
  });

  test('one interruption and recovery reads exactly once', () async {
    final r = recovery()..check();
    await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    expect(reads, 1);
    // Staying healthy afterwards reads nothing more.
    for (var i = 0; i < 10; i++) {
      advance(const Duration(seconds: 1));
      r.check();
    }
    await Future<void>.delayed(Duration.zero);
    expect(reads, 1);
    r.dispose();
  });

  test(
    'ill health shorter than the threshold is jitter, not an interruption',
    () async {
      final r = recovery()..check();
      await interrupt(
        r,
        ChatRereadLimits.disconnectAtLeast - const Duration(milliseconds: 1),
      );
      expect(reads, 0);
      r.dispose();
    },
  );

  test(
    'start-up is never an interruption; no health source never reads',
    () async {
      health = false;
      final r = recovery()..check();
      advance(const Duration(seconds: 30));
      r.check();
      health = true;
      r.check();
      await Future<void>.delayed(Duration.zero);
      expect(reads, 0, reason: 'never healthy before');
      health = null;
      final none = recovery()..check();
      advance(const Duration(minutes: 1));
      none.check();
      await Future<void>.delayed(Duration.zero);
      expect(reads, 0);
      r.dispose();
      none.dispose();
    },
  );

  test('a flapping connection reads at most ${ChatRereadLimits.maxPerWindow} '
      'times in ${ChatRereadLimits.window.inMinutes} minutes, never closer '
      'than ${ChatRereadLimits.minimumGap.inSeconds} seconds', () async {
    final r = recovery()..check();
    // Three interruptions 10 s apart (within the minimum gap): one read.
    for (var i = 0; i < 3; i++) {
      await interrupt(r, ChatRereadLimits.disconnectAtLeast);
      advance(const Duration(seconds: 7));
    }
    expect(reads, 1, reason: 'closer than the minimum gap are dropped');
    // Spaced out: the fifth within the window does not read.
    for (var i = 0; i < 6; i++) {
      advance(ChatRereadLimits.minimumGap);
      await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    }
    expect(reads, ChatRereadLimits.maxPerWindow);
    // Once the window has passed, a recovery reads again.
    advance(ChatRereadLimits.window);
    await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    expect(reads, ChatRereadLimits.maxPerWindow + 1);
    r.dispose();
  });

  test('a read in flight is never stacked', () async {
    hold = Completer<void>();
    final r = recovery()..check();
    await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    advance(ChatRereadLimits.minimumGap);
    await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    expect(reads, 1);
    hold!.complete();
    await Future<void>.delayed(Duration.zero);
    advance(ChatRereadLimits.minimumGap);
    await interrupt(r, ChatRereadLimits.disconnectAtLeast);
    expect(reads, 2);
    r.dispose();
  });

  test(
    'a stuck chat gets a new reference unless the composer holds a draft',
    () {
      expect(
        chatRecoveryAction(needsNewReference: false, hasDraft: false),
        ChatRecoveryAction.silentRead,
      );
      expect(
        chatRecoveryAction(needsNewReference: false, hasDraft: true),
        ChatRecoveryAction.silentRead,
      );
      expect(
        chatRecoveryAction(needsNewReference: true, hasDraft: false),
        ChatRecoveryAction.newReference,
      );
      expect(
        chatRecoveryAction(needsNewReference: true, hasDraft: true),
        ChatRecoveryAction.leaveForUser,
        reason: 'never renew (and possibly rebuild) a chat with unsent text',
      );
    },
  );
}
