import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/friends_strings.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/friends/bridge_friends_adapter.dart';
import 'package:starbridge_flutter/features/friends/example_friends_adapter.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';

Map<String, Object?> directory({String? query}) => {
  'schemaVersion': 1,
  'query': query,
  'refreshedAt': '2026-09-06T12:00:00Z',
  for (final s in FriendsSection.values) s.name: <Object?>[],
  'results': <Object?>[],
};
Map<String, Object?> row(String name) => {
  'callsign': name,
  'gameId': 'Example',
  'relationship': 'friend',
  'updatedAt': '2026-09-06T12:00:00Z',
};
FriendsReadResult ready(String name, {String? query}) => FriendsReadResult(
  FriendsReadState.ready,
  snapshot: parseFriendsSnapshot(
    directory(query: query)
      ..[query == null ? 'friends' : 'results'] = [row(name)],
  ),
);

class PendingPort implements FriendsPort {
  final events = StreamController<void>.broadcast(sync: true);
  final requests = <Completer<FriendsReadResult>>[];
  final queries = <String?>[];
  bool closed = false;
  int cancelled = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<FriendsReadResult> read({String? query}) {
    queries.add(query);
    final request = Completer<FriendsReadResult>();
    requests.add(request);
    return request.future;
  }

  @override
  void cancelPending() {
    cancelled++;
  }

  @override
  Future<void> close() async {
    closed = true;
    await events.close();
  }
}

void main() {
  test('Handle privacy refresh replaces visible value and outage clears stale snapshot', () async {
    final port = PendingPort();
    final model = FriendsModule(port);
    addTearDown(model.dispose);
    var reading = model.refresh();
    port.requests.last.complete(ready('Aurora'));
    await reading;
    expect(model.rows.single.gameId, 'Example');
    reading = model.refresh(silent: true);
    port.requests.last.complete(
      FriendsReadResult(
        FriendsReadState.ready,
        snapshot: parseFriendsSnapshot(
          directory()
            ..['friends'] = [
              {...row('Aurora'), 'gameId': ''},
            ],
        ),
      ),
    );
    await reading;
    expect(model.rows.single.gameId, isEmpty);
    expect(model.rows.single.name, 'Aurora');
    reading = model.refresh(silent: true);
    port.requests.last.complete(
      const FriendsReadResult(FriendsReadState.unavailable),
    );
    await reading;
    expect(model.snapshot, isNull);
    expect(model.rows, isEmpty);
  });
  test('friend chat carries only explicitly shared coarse presence', () {
    for (final entry in <String, String>{
      'AppOnline': 'online',
      'Away': 'away',
      'InGame': 'inGame',
      'Offline': 'offline',
    }.entries) {
      final friend = FriendRow(
        'Fixture',
        'Fixture',
        'friend',
        DateTime(2026),
        shared: {'presence': entry.key, 'serverId': 'private-server'},
      );
      expect(friendSharedConversationPresence(friend), entry.value);
      final request = FriendRow(
        'Fixture',
        'Fixture',
        'incoming',
        DateTime(2026),
        shared: {'presence': entry.key},
      );
      expect(friendSharedConversationPresence(request), isNull);
    }
    expect(
      friendSharedConversationPresence(
        FriendRow('Fixture', 'Fixture', 'friend', DateTime(2026)),
      ),
      isNull,
    );
  });

  test('silent refresh does not cancel an unfinished directory read', () async {
    final port = PendingPort();
    final module = FriendsModule(port);
    final first = module.refresh();
    final cancellations = port.cancelled;
    await module.refresh(silent: true).timeout(const Duration(seconds: 1));
    expect(port.requests.length, 1);
    expect(port.cancelled, cancellations);
    port.requests.single.complete(ready('first'));
    await first;
    expect(module.rows.single.callsign, 'first');
    final next = module.refresh(silent: true);
    expect(module.rows.single.callsign, 'first');
    port.requests.last.complete(ready('updated'));
    await next;
    expect(module.rows.single.callsign, 'updated');
    module.dispose();
  });

  test('invalid silent response clears previously shared directory', () async {
    final port = PendingPort();
    final module = FriendsModule(port);
    final first = module.refresh();
    port.requests.single.complete(ready('first'));
    await first;
    final next = module.refresh(silent: true);
    port.requests.last.complete(ready('wrong query', query: 'other'));
    await next;
    expect(module.state, FriendsReadState.unavailable);
    expect(module.snapshot, isNull);
    module.dispose();
  });

  test(
    'display projection preserves parentheses and refuses malformed groups',
    () {
      final data = directory()
        ..['friends'] = [
          row('呼号')..['avatarImageData'] = 'https://private/avatar',
        ];
      final value = parseFriendsSnapshot(data)
          .groups[FriendsSection.friends]!
          .single;
      expect(value.name, '呼号 (Example)');
      expect(value.avatar, isNull);
      expect(
        () => parseFriendsSnapshot({...data, 'schemaVersion': 2}),
        throwsFormatException,
      );
      expect(
        () => parseFriendsSnapshot({
          ...data,
          'friends': List.filled(2001, row('x')),
        }),
        throwsFormatException,
      );
      expect(
        () => parseFriendsSnapshot({
          ...data,
          'results': [row('x')],
        }),
        throwsFormatException,
      );
      expect(
        () => parseFriendsSnapshot({
          ...data,
          'query': 'xx',
          'incoming': [row('x')..['relationship'] = 'incoming'],
        }),
        throwsFormatException,
      );
      expect(
        () => parseFriendsSnapshot(
          directory()..['friends'] = [row('x')..['relationship'] = 'admin'],
        ),
        throwsFormatException,
      );
    },
  );
  test(
    'search query is bounded and unknown relationship remains non-actionable',
    () {
      final data = directory(query: 'xx')
        ..['results'] = [row('x')..['relationship'] = 'unknown'];
      expect(parseFriendsSnapshot(data).results.single.relationship, 'unknown');
      expect(
        () => parseFriendsSnapshot({
          ...data,
          'results': List.filled(21, row('x')),
        }),
        throwsFormatException,
      );
      expect(
        () => parseFriendsSnapshot({...data, 'query': 'x' * 129}),
        throwsFormatException,
      );
    },
  );
  test('later search wins even if earlier response completes last', () async {
    final port = PendingPort();
    final module = FriendsModule(port);
    module.editQuery('first');
    final first = module.refresh();
    module.editQuery('second');
    final second = module.refresh();
    port.requests[1].complete(ready('second', query: 'second'));
    await second;
    port.requests[0].complete(ready('first', query: 'first'));
    await first;
    expect(module.rows.single.callsign, 'second');
    module.dispose();
  });
  test('typing retires directory; account change clears projection and pending query', () async {
    final port = PendingPort();
    final module = FriendsModule(port);
    final initial = module.refresh();
    module.editQuery('search');
    port.requests[0].complete(ready('old'));
    await initial;
    expect(module.snapshot, isNull);
    final search = module.refresh();
    port.events.add(null);
    expect(module.query, isEmpty);
    expect(module.snapshot, isNull);
    expect(module.accountRevision, 1);
    expect(port.queries.last, isNull);
    port.requests[1].complete(ready('old account', query: 'search'));
    await search;
    expect(module.snapshot, isNull);
    port.requests[2].complete(
      const FriendsReadResult(FriendsReadState.signedOut),
    );
    await Future<void>.delayed(Duration.zero);
    expect(module.state, FriendsReadState.signedOut);
    module.dispose();
  });
  test('invalid search does not dispatch; response mismatch and failures are not empty success', () async {
    final port = PendingPort();
    final module = FriendsModule(port);
    for (final query in ['a', 'a' * 129, 'ab\n']) {
      module.editQuery(query);
      await module.refresh();
    }
    expect(port.requests, isEmpty);
    module.editQuery('valid');
    final read = module.refresh();
    port.requests[0].complete(ready('mismatch', query: 'other'));
    await read;
    expect(module.failure, 'invalidResponse');
    expect(module.snapshot, isNull);
    final failed = module.refresh();
    port.requests[1].completeError(StateError('private error'));
    await failed;
    expect(module.state, FriendsReadState.unavailable);
    expect(module.snapshot, isNull);
    final disposed = module.refresh();
    module.dispose();
    port.requests[2].complete(ready('late', query: 'valid'));
    await disposed;
    expect(port.closed, isTrue);
    expect(module.snapshot, isNull);
  });
  test(
    'all relationship tabs expose their own rows and localization keys match',
    () async {
      final module = FriendsModule(ExampleFriendsAdapter());
      await module.refresh();
      for (final section in FriendsSection.values) {
        module.select(section);
        expect(module.rows, hasLength(1));
        expect(
          module.rows.single.relationship,
          section == FriendsSection.friends ? 'friend' : section.name,
        );
      }
      module.dispose();
      expect(friendsZhTw.keys.toSet(), friendsZhCn.keys.toSet());
      expect(friendsEn.keys.toSet(), friendsZhCn.keys.toSet());
    },
  );

  testWidgets(
    'ordinary friends entry opens a host-backed window without leaking review examples',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      // The home page stays visible behind the window; at 940 px its
      // community shortcut row overflows (home line, reported separately).
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const channel = MethodChannel('starbridge/friends-primary');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show';
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      for (final example in [true, false]) {
        calls.clear();
        final account = InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        );
        final composition = example
            ? AppComposition.forShellReview(
                windowChrome: InMemoryWindowChrome(),
                accountPort: account,
              )
            : AppComposition.forTest(
                windowChrome: InMemoryWindowChrome(),
                accountPort: account,
              );
        // Review examples belong to the module. Detached windows create their
        // own authenticated Host lease, which is unavailable in both fixtures.
        await composition.friends.refresh();
        expect(composition.friends.isExample, example);
        expect(composition.friends.rows, example ? isNotEmpty : isEmpty);
        await tester.pumpWidget(StarBridgeApp(composition: composition));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('top-action-friends')));
        await tester.pumpAndSettle();

        expect(calls.where((call) => call.method == 'show'), hasLength(1));
        final snapshot =
            calls.lastWhere((call) => call.method == 'snapshot').arguments
                as Map;
        final view = jsonDecode(snapshot['view'] as String) as Map;
        expect(jsonEncode(view), isNot(contains('示例好友')));
        expect(view['state'], 'unavailable');
        expect(view['rows'], isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pumpAndSettle();
      }
    },
  );
}
