import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_session.dart';

import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount, DeferredAchievementPort;

void main() {
  testWidgets('hidden recovery, fresh re-entry and offline to online recheck', (
    tester,
  ) async {
    final mode = _Mode();
    final source = _LocalPort();
    final owner = _ObservedAccount(achievementTestAccount(1));
    final shared = AchievementCollectionSession(
      account: owner,
      port: source,
      mode: mode,
    );
    final c = shared.collection;
    void visible() {}
    try {
      source.edges.add(1);
      expect(source.reads, 0);
      c
        ..addListener(visible)
        ..attachPage();
      await shared.activate();
      expect(source.reads, 1);
      source.version++;
      await tester.pump(const Duration(seconds: 3));
      expect(c.value.revision, 2);
      c
        ..detachPage()
        ..removeListener(visible);
      source.version++;
      await tester.pump(const Duration(minutes: 2));
      expect(source.probes, [1]);
      c
        ..addListener(visible)
        ..attachPage();
      await shared.activate();
      expect(c.value.revision, 3);
      expect(source.probes, [1, 2]);
      mode.setOnline(false);
      await tester.pump();
      source.edges.add(1);
      await tester.pump(const Duration(minutes: 2));
      expect(source.probes, [1, 2]);
      expect(c.value.cachedAtUtc, isNotNull);
      mode.setOnline(true);
      await tester.pump();
      source.version++;
      await tester.pump(const Duration(seconds: 3));
      expect(c.value.revision, 4);
      expect(source.probes, [1, 2, 3]);
      expect(source.reads, 3);
    } finally {
      shared.dispose();
      mode.dispose();
      owner.dispose();
      await source.edges.close();
    }
  });

  late _ObservedAccount account;
  late _NotifyingPort port;
  late AchievementCollectionSession session;
  late DateTime now;
  setUp(() {
    account = _ObservedAccount(achievementTestAccount(1));
    port = _NotifyingPort();
    now = DateTime.utc(2026, 10, 15);
    session = AchievementCollectionSession(
      account: account,
      port: port,
      clock: () => now,
    );
  });
  tearDown(() async {
    session.dispose();
    account.dispose();
    await port.close();
  });

  test(
    'construction starts no read; fresh and confirmed empty data are reused',
    () async {
      expect(port.requests, isEmpty);
      final loaded = session.activate();
      _complete(port, 0);
      await loaded;
      expect(session.collection.value.isReady, isTrue);
      expect(session.collection.value.earnedAt, isEmpty);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      await session.activate();
      expect(port.requests, hasLength(1));
      now = now.add(const Duration(seconds: 1));
      final refreshing = session.activate();
      expect(port.requests, hasLength(2));
      expect(session.collection.value.isReady, isTrue);
      expect(session.collection.value.isRefreshing, isTrue);
      final joined = session.activate();
      expect(identical(joined, refreshing), isTrue);
      _complete(port, 1);
      await refreshing;
    },
  );

  test('hidden ordinary changes mark stale, preserving snapshot and presentation epoch', () async {
    final loaded = session.activate();
    _complete(port, 0, earned: true);
    await loaded;
    final epoch = session.viewEpoch;
    port.content.add(null);
    expect(port.requests, hasLength(1));
    expect(session.collection.value.isEarned('first-entry'), isTrue);
    expect(session.viewEpoch, epoch);
    final reopened = session.activate();
    expect(port.requests, hasLength(2));
    _complete(port, 1, earned: true);
    await reopened;
  });

  test(
    'visible notifications join in-flight read and queue only one followup',
    () async {
      void visible() {}
      session.collection.addListener(visible);
      addTearDown(() => session.collection.removeListener(visible));
      final loaded = session.activate();
      for (var i = 0; i < 10; i++) {
        port.content.add(null);
      }
      expect(port.requests, hasLength(1));
      _complete(port, 0, earned: true);
      await loaded;
      await Future<void>.delayed(Duration.zero);
      expect(port.requests, hasLength(2));
      expect(session.collection.value.isEarned('first-entry'), isTrue);
      _complete(port, 1, earned: true);
      await Future<void>.delayed(Duration.zero);
      expect(port.requests, hasLength(2));
    },
  );

  test('hard invalidation clears hidden data and advances presentation epoch and rejects old response', () async {
    final loaded = session.activate();
    _complete(port, 0, earned: true);
    await loaded;
    final epoch = session.viewEpoch;
    final pending = session.collection.refresh();
    port.hard.add(null);
    expect(session.collection.value.earnedAt, isEmpty);
    expect(session.viewEpoch, greaterThan(epoch));
    _complete(port, 1, earned: true);
    await pending;
    expect(session.collection.value.isReady, isFalse);
    expect(port.requests, hasLength(2));
  });

  test('generation and retained selection changes erase content without eager hidden reads', () async {
    final loaded = session.activate();
    _complete(port, 0, earned: true);
    await loaded;
    account.value = achievementTestAccount(2, retainedReadId: 'first');
    expect(session.collection.value.earnedAt, isEmpty);
    expect(port.requests, hasLength(1));
    final next = session.activate();
    final epoch = session.viewEpoch;
    account.value = achievementTestAccount(2, retainedReadId: 'second');
    _complete(port, 1, earned: true);
    await next;
    expect(session.collection.value.earnedAt, isEmpty);
    expect(session.viewEpoch, greaterThan(epoch));
  });

  test('disposing releases subscriptions and ignores pending results and callbacks', () async {
    final pending = session.activate();
    final controller = session.collection;
    session.dispose();
    session.dispose();
    expect(account.subscribed, isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(port.content.hasListener, isFalse);
    expect(port.hard.hasListener, isFalse);
    _complete(port, 0, earned: true);
    await pending;
    expect(controller.value.earnedAt, isEmpty);
    await session.activate();
    expect(port.requests, hasLength(1));
    expect(() => session.collection, throwsStateError);
  });
}

void _complete(_NotifyingPort port, int index, {bool earned = false}) {
  final request = port.requests[index];
  request.completion.complete(
    AchievementCollection(
      generation: request.generation,
      status: AchievementCollectionStatus.ready,
      earnedAt: earned ? {'first-entry': DateTime.utc(2026, 9, 4)} : {},
    ),
  );
}

final class _ObservedAccount extends ValueNotifier<AccountProjection> {
  _ObservedAccount(super.value);
  bool get subscribed => hasListeners;
}

final class _NotifyingPort extends DeferredAchievementPort
    implements
        AchievementCollectionChanges,
        AchievementCollectionInvalidations {
  final content = StreamController<void>.broadcast(sync: true);
  final hard = StreamController<void>.broadcast(sync: true);
  @override
  Stream<void> get changes => content.stream;
  @override
  Stream<void> get invalidations => hard.stream;
  Future<void> close() async {
    await content.close();
    await hard.close();
  }
}

class _Mode extends ChangeNotifier implements ConnectionModeControl {
  @override
  ConnectionModeSnapshot snapshot = const ConnectionModeSnapshot(
    state: ConnectionModeState.online,
  );
  void setOnline(bool online) {
    snapshot = ConnectionModeSnapshot(
      state: online ? ConnectionModeState.online : ConnectionModeState.offline,
      offlineAccount: online
          ? null
          : OfflineAccountDisplay('Fixture', DateTime.utc(2026)),
    );
    notifyListeners();
  }

  @override
  bool get allowsOnlineTraffic => !snapshot.isOffline;
  @override
  bool get failed => false;
  @override
  bool get busy => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
}

class _LocalPort implements AchievementCollectionPort, AchievementRecoveryPort {
  final edges = StreamController<int>.broadcast(sync: true);
  final probes = <int>[];
  int reads = 0, version = 1;
  @override
  Stream<int> get recoveries => edges.stream;
  @override
  Future<AchievementCollection> read({required int generation}) async {
    reads++;
    return AchievementCollection(
      generation: generation,
      status: AchievementCollectionStatus.ready,
      revision: version,
      cachedAtUtc: reads == 2 ? DateTime.utc(2026) : null,
    );
  }

  @override
  Future<AchievementCollection?> readLocal({
    required int generation,
    required int revision,
  }) async {
    probes.add(revision);
    return revision == version
        ? null
        : AchievementCollection(
            generation: generation,
            status: AchievementCollectionStatus.ready,
            revision: version,
          );
  }
}
