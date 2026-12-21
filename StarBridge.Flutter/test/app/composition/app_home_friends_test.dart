import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_home_data.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_social_shelf.dart';

import '../../features/home/home_test_fixture.dart' show homeTestApp;

/// H4: the home friends shelf shows presence only from what a friend shares
/// (the friends read already applies the sharing rules), and reads the
/// friends module without touching a search left on the friends page.
void main() {
  FriendRow row(Map<String, Object?> shared, {String relation = 'friend'}) =>
      FriendRow('北辰', 'beichen', relation, DateTime.utc(2026), shared: shared);

  Future<HomeFriend> project(
    Map<String, Object?> shared, {
    Map<String, Map<String, String>> labels = const {},
  }) async {
    final module = FriendsModule(_Port(shared: shared, labels: labels));
    addTearDown(module.dispose);
    final home = appHomeFriends(module);
    await home.refresh();
    return home.rows!.single;
  }

  testWidgets('InGame details follow locale changes from zh_CN to zh_TW and en', (
    tester,
  ) async {
    final friend = await project(
      {
        'presence': 'InGame',
        'sameServer': true,
        'serverRegion': 'eu',
        'ship': 'Carrack',
        'location': 'ArcCorp',
      },
      labels: {
        'ship': {'zhHans': '克拉克', 'zhHant': '克拉克號', 'en': 'Anvil Carrack'},
        'location': {'zhHans': '弧光'},
      },
    );
    expect(friend.details, isNotNull);
    final card = SizedBox.square(
      dimension: 200,
      child: HomeFriendCard(friend: friend),
    );
    for (final (locale, server, ship, location) in [
      (const Locale('zh', 'CN'), '同一服务器 · 欧服', '飞船  克拉克', '位置  弧光'),
      (const Locale('zh', 'TW'), '同一伺服器 · 歐服', '飛船  克拉克號', '位置  弧光'),
      (
        const Locale('en', 'US'),
        'Same server · Europe',
        'Ship  Anvil Carrack',
        'At  ArcCorp',
      ),
    ]) {
      await tester.pumpWidget(homeTestApp(Center(child: card), locale: locale));
      await tester.pumpAndSettle();
      expect(find.text(server), findsOneWidget);
      expect(find.text(ship), findsOneWidget);
      expect(find.text(location), findsOneWidget);
    }
  });

  test('Away and AppOnline never expose shared game fields', () async {
    for (final presence in ['Away', 'AppOnline']) {
      final friend = await project({
        'presence': presence,
        'sameServer': true,
        'serverRegion': 'US',
        'ship': 'Carrack',
        'location': 'ArcCorp',
      });
      expect(friend.details, isNull, reason: presence);
    }
  });

  test('unshared or invalid fields and lone labels leave details null', () async {
    for (final fields in <Map<String, Object?>>[
      {},
      {'serverId': 'ignored', 'ship': '', 'location': ''},
      {
        'sameServer': 1,
        'serverRegion': false,
        'ship': 'a\nb',
        'location': 'x' * 513,
      },
    ]) {
      final friend = await project(
        {'presence': 'InGame', ...fields},
        labels: {'ship': {'en': 'Carrack'}},
      );
      expect(friend.details, isNull);
    }
  });

  testWidgets('bad fields are skipped independently and bad labels fall back', (
    tester,
  ) async {
    final friend = await project(
      {
        'presence': 'InGame',
        'sameServer': 'false',
        'serverRegion': 'Local',
        'ship': 'x' * 512,
        'location': 'bad\x7f',
      },
      labels: {
        'ship': {'zhHans': 'bad\t', 'en': 'x' * 513},
        'location': {'zhHans': '弧光'},
      },
    );
    const key = Key('locale');
    await tester.pumpWidget(homeTestApp(const SizedBox(key: key)));
    await tester.pumpAndSettle();
    final details = friend.details!(tester.element(find.byKey(key)));
    expect(details.server, 'Local');
    expect(details.sameServer, isFalse);
    expect(details.ship, 'x' * 512);
    expect(details.location, isNull);
  });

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
  _Port({this.shared = const {'presence': 'InGame'}, this.labels = const {}});
  final Map<String, Object?> shared;
  final Map<String, Map<String, String>> labels;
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
      shared: shared,
      sharedLabels: labels,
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
