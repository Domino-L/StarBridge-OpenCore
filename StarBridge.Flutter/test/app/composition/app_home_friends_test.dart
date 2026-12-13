import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_home_data.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';

/// H4: the home friends shelf shows presence only from what a friend shares
/// (the friends read already applies the sharing rules), and reads the
/// friends module without touching a search left on the friends page.
void main() {
  FriendRow row(Map<String, Object?> shared, {String relation = 'friend'}) =>
      FriendRow('北辰', 'beichen', relation, DateTime.utc(2026), shared: shared);

  test('shared presence maps to the shelf states', () {
    expect(
      appHomeFriendPresence(row({'presence': 'InGame'})),
      HomeFriendPresence.inGame,
    );
    expect(
      appHomeFriendPresence(row({'presence': 'AppOnline'})),
      HomeFriendPresence.online,
    );
    expect(
      appHomeFriendPresence(row({'presence': 'Away'})),
      HomeFriendPresence.away,
    );
  });

  test('an invisible friend counts as offline and is left out', () {
    // Invisible publishes no presence or Offline; both mean "not on the row".
    expect(appHomeFriendPresence(row({'presence': 'Offline'})), isNull);
    expect(appHomeFriendPresence(row(const {})), isNull);
    expect(appHomeFriendPresence(row({'presence': 'Invisible'})), isNull);
  });

  test('a friend who does not share what they play shows online, never in '
      'game', () {
    // Without game sharing the friend's publication says AppOnline; nothing
    // else on the row (ship, location, labels) promotes it to in game.
    expect(
      appHomeFriendPresence(
        row({'presence': 'AppOnline', 'ship': 'Cutlass Black'}),
      ),
      HomeFriendPresence.online,
    );
  });

  test('only friends appear, not requests or blocked users', () {
    for (final relation in ['incoming', 'outgoing', 'blocked', 'none']) {
      expect(
        appHomeFriendPresence(row({'presence': 'InGame'}, relation: relation)),
        isNull,
      );
    }
  });

  test('a search left on the friends page is neither submitted nor shown '
      '(R1 P1-1)', () async {
    final port = _Port();
    final module = FriendsModule(port);
    addTearDown(module.dispose);
    final home = appHomeFriends(module);
    await home.refresh();
    expect(port.reads, [null]);
    expect(home.rows, hasLength(1));

    module.editQuery('北辰');
    expect(home.rows, isNull);
    await home.refresh();
    expect(port.reads, [null], reason: 'home must not submit the search');
  });

  test('a display-only snapshot after a transient failure is not "nobody on '
      'line" (R1 P1-2)', () async {
    final port = _Port();
    final module = FriendsModule(
      port,
      now: () => DateTime.utc(2026).add(Duration(minutes: port.reads.length)),
    );
    addTearDown(module.dispose);
    final home = appHomeFriends(module);
    await home.refresh();
    expect(home.rows, hasLength(1));

    port.transient = true;
    await module.refresh();
    expect(module.refreshFailed, isTrue);
    expect(home.rows, isNull);

    // The re-read after a failure first clears refreshFailed while the
    // stripped rows are still shown (R2 P1-A): still not "nobody on line".
    final rereading = module.refresh();
    expect(home.rows, isNull);
    port.transient = false;
    await rereading;
    await module.refresh();
    expect(home.rows, hasLength(1), reason: 'a successful read brings it back');
  });
}

final class _Port implements FriendsPort {
  final reads = <String?>[];
  bool transient = false;

  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<FriendsReadResult> read({String? query}) async {
    reads.add(query);
    if (transient) {
      return const FriendsReadResult(
        FriendsReadState.unavailable,
        transientFailure: true,
      );
    }
    final friend = FriendRow(
      '北辰',
      'beichen',
      'friend',
      DateTime.utc(2026),
      targetRef: 'friend-1',
      shared: const {'presence': 'InGame'},
    );
    return FriendsReadResult(
      FriendsReadState.ready,
      snapshot: FriendsSnapshot(
        groups: {
          FriendsSection.friends: [friend],
        },
        results: const [],
        query: query,
        refreshedAt: DateTime.utc(2026),
      ),
    );
  }

  @override
  void cancelPending() {}

  @override
  Future<void> close() async {}
}
