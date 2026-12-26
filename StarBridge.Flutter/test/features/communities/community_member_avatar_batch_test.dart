import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_avatar_batches.dart';
import 'package:starbridge_flutter/features/communities/community_avatar_cache.dart';
import 'package:starbridge_flutter/features/communities/community_member_avatar_batch_port.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_controller.dart';

import 'bridge_communities_test.dart' show CommunityHarness;
import 'community_media_warmup_test.dart' show PortraitPort;
import 'community_member_avatar_batch_support.dart';
import 'community_navigation_cache_test.dart' show card;

class _WarmupPort extends PortraitPort
    implements CommunityMemberAvatarBatchPort {
  final batches = <List<String>>[];
  @override
  bool get memberAvatarBatchAvailable => true;
  @override
  Future<List<CommunityMemberAvatar>> readMemberAvatars(
    String targetRef,
    List<String> memberRefs,
  ) async {
    batches.add(memberRefs);
    return [for (final ref in memberRefs) avatarOk(ref.codeUnits)];
  }
}

Map<String, Object?> _item(String ref, List<int> bytes) => {
  'memberRef': ref,
  'status': 'ok',
  'version': sha256.convert(bytes).toString(),
  'mimeType': 'image/png',
  'totalBytes': bytes.length,
  'data': base64Encode(bytes),
};

Map<String, Object?> _answer(List<Object?> items) => {
  'schemaVersion': 1,
  'targetRef': 'a' * 32,
  'items': items,
};

void main() {
  final target = 'a' * 32;

  (BatchAvatarPort, CommunityAvatarCache) scope({DateTime Function()? now}) {
    final port = BatchAvatarPort();
    final cache = CommunityAvatarCache(now: now ?? DateTime.now);
    addTearDown(port.changes.close);
    addTearDown(cache.dispose);
    return (port, cache);
  }

  test('a page of twenty people is one batch and no single read', () async {
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async => rosterPage(20, target: target);
    final model = CommunityWorkspaceController(port, target);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    expect(port.batches, hasLength(1));
    expect(port.batches.single, [for (var i = 0; i < 20; i++) memberRefOf(i)]);
    expect(port.singles, 0);
    for (var i = 0; i < 20; i++) {
      expect(model.image(memberRefOf(i)), memberRefOf(i).codeUnits);
      expect(model.imageLoading(memberRefOf(i)), isFalse);
    }
  });

  test('the logo keeps its own read beside the page batch', () async {
    final port = _WarmupPort()..memberCount = 20;
    final module = CommunitiesModule(port);
    addTearDown(module.dispose);
    await module.prefetchWorkspace();
    expect(port.batches.map((batch) => batch.length), [8]);
    expect(port.batches.single.first, 'b' * 32);
    expect(port.reads, ['logo']);
    final model = module.workspaceSession.obtain(
      port,
      card.targetRef,
      card.key,
    );
    await model.enter(card.targetRef);
    expect(port.batches.map((batch) => batch.length), [8, 12]);
    expect(port.batches.expand((batch) => batch).toSet(), hasLength(20));
    expect(port.reads, ['logo', 'banner']);
  });

  test('forty-five people are three batches, two at a time', () async {
    final (port, cache) = scope();
    port.gate = Completer<void>();
    final reads = [
      for (var i = 1; i <= 45; i++) cache.member(port, target, rosterMember(i)),
    ];
    await pumpEventQueue();
    expect(port.batches, hasLength(2));
    port.gate!.complete();
    final pictures = await Future.wait(reads);
    expect(port.batches.map((batch) => batch.length), [20, 20, 5]);
    expect(port.maximumActive, 2);
    expect(pictures.last, memberRefOf(45).codeUnits);
    expect(port.singles, 0);
  });

  test('two batches leave one physical slot for other pictures', () async {
    final (port, cache) = scope();
    port.gate = Completer<void>();
    final reads = [
      for (var i = 1; i <= 60; i++) cache.member(port, target, rosterMember(i)),
    ];
    await pumpEventQueue();
    final logo = Uint8List.fromList([1]);
    expect(await cache.readUncachedMedia(() async => logo), same(logo));
    port.gate!.complete();
    await Future.wait(reads);
  });

  test('the same person and version is read once while in flight', () async {
    final (port, cache) = scope();
    port.gate = Completer<void>();
    final first = cache.member(port, target, rosterMember(1));
    await pumpEventQueue();
    final again = cache.member(port, target, rosterMember(1), retry: true);
    await pumpEventQueue();
    port.gate!.complete();
    expect(await again, same(await first));
    expect(port.batches, hasLength(1));
  });

  test('people that did not fit travel in the next batch', () async {
    final (port, cache) = scope();
    port.answer = (ref) => port.batches.length == 1 && ref == memberRefOf(2)
        ? avatarLater
        : avatarOk(ref.codeUnits);
    final reads = [
      for (var i = 1; i <= 3; i++) cache.member(port, target, rosterMember(i)),
    ];
    expect(await Future.wait(reads), everyElement(isNotNull));
    expect(port.batches, [
      [memberRefOf(1), memberRefOf(2), memberRefOf(3)],
      [memberRefOf(2)],
    ]);
  });

  test('people handed back never exceed the limit of open reads', () async {
    final (port, cache) = scope();
    port.gate = Completer<void>();
    // Every batch settles its first person and hands back the new others.
    port.answer = (ref) {
      final asked = port.batches.where((batch) => batch.contains(ref)).toList();
      return asked.length > 1 || asked.single.first == ref
          ? avatarOk(ref.codeUnits)
          : avatarLater;
    };
    var refused = 0, shown = 0;
    for (var i = 1; i <= 140; i++) {
      cache
          .member(port, target, rosterMember(i))
          .then<void>(
            (_) => shown++,
            onError: (Object _) {
              refused++;
            },
          )
          .ignore();
    }
    await pumpEventQueue();
    expect((shown, refused), (0, 47));
    port.gate!.complete();
    await pumpEventQueue(times: 200);
    expect((shown, refused), (93, 47), reason: 'nobody waiting is lost');
  });

  test('a closed list takes its unsent people along', () async {
    final (port, cache) = scope();
    port.gate = Completer<void>();
    final closed = Object(), other = Object();
    final failures = <Object>[];
    for (var i = 1; i <= 50; i++) {
      cache
          .member(port, target, rosterMember(i), group: closed)
          .then((_) {}, onError: failures.add)
          .ignore();
    }
    final kept = cache.member(port, target, rosterMember(50), group: other);
    await pumpEventQueue();
    expect(port.batches, hasLength(2));
    cache.releasePortraits(closed);
    port.gate!.complete();
    expect(await kept, isNotNull);
    expect(port.batches, hasLength(3));
    expect(port.batches.last, [memberRefOf(50)]);
    expect(failures, hasLength(9));
    // Never sent, so asking again does not wait for a failed read.
    expect(await cache.member(port, target, rosterMember(45)), isNotNull);
  });

  for (final closes in [false, true]) {
    test('a list that ${closes ? 'closes' : 'hides'} while its batch waits '
        'for a slot sends nothing', () async {
      final (port, cache) = scope();
      final slots = Completer<Uint8List?>();
      final busy = [
        for (var i = 0; i < CommunityAvatarBatches.maximumActive + 1; i++)
          cache.readUncachedMedia(() => slots.future),
      ];
      final group = Object();
      Object? failure;
      Uint8List? picture;
      cache
          .member(port, target, rosterMember(1), group: group)
          .then<void>((bytes) => picture = bytes, onError: (e) => failure = e)
          .ignore();
      await pumpEventQueue();
      closes
          ? cache.releasePortraits(group)
          : cache.pausePortraits(group, true);
      slots.complete(null);
      await Future.wait(busy);
      await pumpEventQueue();
      expect(port.batches, isEmpty);
      if (closes) {
        expect(failure, isA<CommunityAvatarUnsent>());
        return;
      }
      cache.pausePortraits(group, false);
      await pumpEventQueue();
      expect(port.batches, hasLength(1));
      expect(picture, isNotNull);
      expect(failure, isNull);
    });
  }

  for (final (evicted, closes) in [
    (false, false),
    (false, true),
    (true, false),
    (true, true),
  ]) {
    test('two lists ask again after a third one failed; the first '
        '${closes ? 'closes' : 'hides'}'
        '${evicted ? ', joined below the cache' : ''}', () async {
      final (port, cache) = scope();
      port
        ..gate = Completer<void>()
        ..refused[memberRefOf(9)] = const CommunityFailure('refreshRequired');
      final asked = Object(), hidden = Object(), visible = Object();
      final failed = Future.wait([
        for (final i in [1, 9])
          expectLater(
            cache.member(port, target, rosterMember(i), group: asked),
            throwsA(isA<CommunityFailure>()),
          ),
      ]);
      await pumpEventQueue();
      cache
          .member(port, target, rosterMember(1), group: hidden, retry: evicted)
          .ignore();
      final shown = cache.member(port, target, rosterMember(1), group: visible);
      closes
          ? cache.releasePortraits(hidden)
          : cache.pausePortraits(hidden, true);
      port.gate!.complete();
      await failed;
      expect(
        await shown.timeout(const Duration(seconds: 5)),
        memberRefOf(1).codeUnits,
      );
      expect(port.batches, [
        [memberRefOf(1), memberRefOf(9)],
        [memberRefOf(1)],
      ]);
    });
  }

  test(
    'the first list is served through the read that replaced its own',
    () async {
      final (port, cache) = scope();
      port
        ..gate = Completer<void>()
        ..refused[memberRefOf(9)] = const CommunityFailure('refreshRequired');
      final online = Object(), hidden = Object();
      final failed = Future.wait([
        for (final i in [1, 9])
          expectLater(
            cache.member(port, target, rosterMember(i), group: online),
            throwsA(isA<CommunityFailure>()),
          ),
      ]);
      await pumpEventQueue();
      // The entry is replaced; the open batch still carries the person.
      cache
          .member(port, target, rosterMember(1), group: hidden, retry: true)
          .ignore();
      final again = cache.member(port, target, rosterMember(1), group: online);
      cache.pausePortraits(hidden, true);
      port.gate!.complete();
      await failed;
      expect(
        await again.timeout(const Duration(seconds: 5)),
        memberRefOf(1).codeUnits,
      );
      expect(port.batches, hasLength(2));
    },
  );

  test('a list that left and came back is still served', () async {
    final (port, cache) = scope();
    port
      ..gate = Completer<void>()
      ..refused[memberRefOf(9)] = const CommunityFailure('refreshRequired');
    final first = Object(), returning = Object(), hidden = Object();
    final failed = Future.wait([
      for (final i in [1, 9])
        expectLater(
          cache.member(port, target, rosterMember(i), group: first),
          throwsA(isA<CommunityFailure>()),
        ),
    ]);
    await pumpEventQueue();
    cache
        .member(port, target, rosterMember(1), group: returning, retry: true)
        .ignore();
    cache.member(port, target, rosterMember(1), group: hidden).ignore();
    cache
      ..pausePortraits(hidden, true)
      ..releasePortraits(returning);
    final again = cache.member(port, target, rosterMember(1), group: returning);
    port.gate!.complete();
    await failed;
    expect(
      await again.timeout(const Duration(seconds: 5)),
      memberRefOf(1).codeUnits,
    );
    expect(port.batches, hasLength(2));
  });

  test('nobody left asks again after a failed batch', () async {
    final (port, cache) = scope();
    port
      ..gate = Completer<void>()
      ..failure = const CommunityFailure('refreshRequired');
    final asked = Object(), closed = Object();
    final failed = expectLater(
      cache.member(port, target, rosterMember(1), group: asked),
      throwsA(isA<CommunityFailure>()),
    );
    await pumpEventQueue();
    final same = expectLater(
      cache.member(port, target, rosterMember(1), group: asked),
      throwsA(isA<CommunityFailure>()),
    );
    final left = expectLater(
      cache.member(port, target, rosterMember(1), group: closed),
      throwsA(isA<CommunityAvatarUnsent>()),
    );
    cache.releasePortraits(closed);
    port.gate!.complete();
    await Future.wait([failed, same, left]);
    await pumpEventQueue();
    expect(port.batches, hasLength(1));
  });

  test('a batch without any answer settles as failed, not again', () async {
    final port = BatchAvatarPort()..answer = (_) => avatarLater;
    port.reader = (target, _, _) async => rosterPage(20, target: target);
    final model = CommunityWorkspaceController(port, target);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load().timeout(const Duration(seconds: 5));
    expect(port.batches, hasLength(1));
    expect(model.workspace, isNotNull);
    expect(model.imageFailed(memberRefOf(3)), isTrue);
    expect(model.imageLoading(memberRefOf(3)), isFalse);
  });

  test('one failed person waits ten seconds; the others are shown', () async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, cache) = scope(now: () => now);
    port.answer = (ref) =>
        ref == memberRefOf(1) ? avatarFailed : avatarOk(ref.codeUnits);
    final failed = expectLater(
      cache.member(port, target, rosterMember(1)),
      throwsA(isA<CommunityFailure>()),
    );
    expect(await cache.member(port, target, rosterMember(2)), isNotNull);
    await failed;
    await expectLater(
      cache.member(port, target, rosterMember(1)),
      throwsA(isA<CommunityFailure>()),
    );
    expect(port.batches, hasLength(1));
    port.answer = (ref) => avatarOk(ref.codeUnits);
    now = now.add(const Duration(seconds: 10));
    expect(await cache.member(port, target, rosterMember(1)), isNotNull);
    expect(port.batches, hasLength(2));
  });

  for (final renewal in [false, true]) {
    test(
      '${renewal ? 'renewal' : 'clear'} ends queued and sent reads',
      () async {
        final (port, cache) = scope();
        port.gate = Completer<void>();
        final reads = [
          for (var i = 1; i <= 60; i++)
            cache
                .member(port, target, rosterMember(i))
                .then((_) => true, onError: (Object _) => false),
        ];
        await pumpEventQueue();
        expect(port.batches, hasLength(2));
        renewal ? cache.retainCompleted() : cache.clear();
        final settled = await Future.wait(reads)
            .timeout(const Duration(seconds: 5));
        expect(settled, everyElement(isFalse));
        port.gate!.complete();
        await pumpEventQueue();
        expect(port.batches, hasLength(2), reason: 'unsent people stay unsent');
        expect(cache.portrait(port, rosterMember(1)), isNull);
        expect(await cache.member(port, target, rosterMember(1)), isNotNull);
      },
    );
  }

  test('scrolling 120 people twice stays within both limits', () async {
    final (port, cache) = scope();
    final picture = Uint8List(200 * 1024);
    port.answer = (_) => avatarOk(picture);
    for (var round = 0; round < 2; round++) {
      for (var page = 0; page < 6; page++) {
        await Future.wait([
          for (var i = 1; i <= 20; i++)
            cache.member(port, target, rosterMember(page * 20 + i)),
        ]);
        expect(cache.retainedPictures, lessThanOrEqualTo(256));
        expect(cache.retainedBytes, lessThanOrEqualTo(16 * 1024 * 1024));
      }
    }
    cache.clear();
    expect(cache.retainedBytes, 0);
    port.answer = (_) => avatarOk([1]);
    for (var i = 1; i <= 300; i += 20) {
      await Future.wait([
        for (var j = i; j < i + 20; j++)
          cache.member(port, target, rosterMember(j)),
      ]);
    }
    expect(cache.retainedPictures, 256);
    expect(cache.retainedBytes, 256);
  });

  test('an older Host keeps the single read with the same pictures', () async {
    Future<BatchAvatarPort> read({required bool batch}) async {
      final port = BatchAvatarPort()..memberAvatarBatchAvailable = batch;
      port.reader = (target, _, _) async => rosterPage(5, target: target);
      final model = CommunityWorkspaceController(port, target);
      addTearDown(port.changes.close);
      addTearDown(model.dispose);
      await model.load();
      for (var i = 0; i < 5; i++) {
        expect(model.image(memberRefOf(i)), memberRefOf(i).codeUnits);
      }
      return port;
    }

    final older = await read(batch: false), newer = await read(batch: true);
    expect((older.batches.length, older.singles), (0, 5));
    expect((newer.batches.length, newer.singles), (1, 0));
  });

  group('Bridge answer', () {
    final refs = ['b' * 32, 'c' * 32];
    CommunityHarness harness(Map<String, Object?> answer) {
      final host = CommunityHarness(
        capabilities: ['communities.memberAvatars'],
        responses: {'communities.memberAvatars': answer},
      );
      addTearDown(host.close);
      return host;
    }

    test('sends only opaque references and keeps the order', () async {
      final host = harness(
        _answer([
          _item(refs[0], [1, 2, 3]),
          {'memberRef': refs[1], 'status': 'none'},
        ]),
      );
      expect(host.adapter.memberAvatarBatchAvailable, isTrue);
      final items = await host.adapter.readMemberAvatars(target, refs);
      expect(items.first.bytes, [1, 2, 3]);
      expect(items.last, avatarNone);
      expect(host.requests.last.name, 'communities.memberAvatars');
      expect(host.requests.last.payload, {
        'schemaVersion': 1,
        'targetRef': target,
        'memberRefs': refs,
      });
    });

    test('one wrong digest fails only that person', () async {
      final host = harness(
        _answer([
          _item(refs[0], [1])..['version'] = '0' * 64,
          _item(refs[1], [2]),
        ]),
      );
      final items = await host.adapter.readMemberAvatars(target, refs);
      expect(items.first, avatarFailed);
      expect(items.last.bytes, [2]);
    });

    for (final entry in <String, Map<String, Object?>>{
      'missing person': _answer([
        _item(refs[0], [1]),
      ]),
      'other order': _answer([
        _item(refs[1], [1]),
        _item(refs[0], [2]),
      ]),
      'other organization': _answer([
        _item(refs[0], [1]),
        _item(refs[1], [2]),
      ])..['targetRef'] = 'd' * 32,
      'unknown status': _answer([
        _item(refs[0], [1]),
        {'memberRef': refs[1], 'status': 'hidden'},
      ]),
      'wrong length': _answer([
        _item(refs[0], [1])..['totalBytes'] = 9,
        _item(refs[1], [2]),
      ]),
      'unknown picture type': _answer([
        _item(refs[0], [1])..['mimeType'] = 'image/svg+xml',
        _item(refs[1], [2]),
      ]),
    }.entries) {
      test('${entry.key} rejects the whole batch', () async {
        final host = harness(entry.value);
        await expectLater(
          host.adapter.readMemberAvatars(target, refs),
          throwsA(
            isA<CommunityFailure>().having(
              (e) => e.code,
              'code',
              'dataInvalid',
            ),
          ),
        );
      });
    }

    test('no request is sent for an empty, repeated or long list', () async {
      final host = harness(_answer(const []));
      for (final list in [
        <String>[],
        [refs[0], refs[0]],
        [for (var i = 0; i < 21; i++) memberRefOf(i)],
      ]) {
        await expectLater(
          host.adapter.readMemberAvatars(target, list),
          throwsA(isA<CommunityFailure>()),
        );
      }
      expect(host.requests, isEmpty);
    });
  });
}
