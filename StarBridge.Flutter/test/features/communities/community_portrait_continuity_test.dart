import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_holo.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_avatar_cache.dart';
import 'package:starbridge_flutter/features/communities/community_chat_workspace.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_controller.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_image.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';

import '../overlay_settings/overlay_acceptance_polish_test.dart' show polishApp;
import 'community_member_avatar_batch_support.dart';
import 'community_workspace_test.dart' show workspacePayload;
import '../../embedded_avatar_test.dart' show photo;

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aM7sAAAAASUVORK5CYII=';

void main() {
  final other = memberRefOf(1);

  Future<(BatchAvatarPort, CommunityWorkspaceController)> open({
    DateTime Function()? now,
  }) async {
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async => rosterPage(3, target: target);
    final model = CommunityWorkspaceController(port, 'a' * 32, now: now);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    expect(model.image(other), isNotNull);
    return (port, model);
  }

  test('own row uses the account picture without any read', () async {
    final port = BatchAvatarPort()..ownAvatarImageData = photo;
    // The relay names no version and has no picture for the own row. The
    // others carry the same callsign.
    port.reader = (target, _, _) async =>
        rosterPage(3, target: target, withoutAvatar: {0});
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    expect(model.image(memberRefOf(0)), base64Decode(photo.split(',').last));
    expect(port.batches.single, [memberRefOf(1), memberRefOf(2)]);
    expect(port.singles, 0);
    expect(model.image(other), other.codeUnits);

    port.ownAvatarImageData = 'data:image/png;base64,$_png';
    await model.load();
    expect(model.image(memberRefOf(0)), base64Decode(_png));
    port.ownAvatarImageData = null;
    await model.load();
    expect(model.image(memberRefOf(0)), isNull);
    expect(port.batches, hasLength(1));
  });

  test('a broken account picture leaves the own row to the relay', () async {
    final whole = base64Decode(_png);
    for (final broken in [
      [1, 2, 3],
      whole.sublist(0, whole.length - 12),
      whole.sublist(0, 8),
      [0xFF, 0xD8, 0xFF, 0xD9],
    ]) {
      final port = BatchAvatarPort()
        ..ownAvatarImageData = 'data:image/png;base64,${base64Encode(broken)}';
      port.reader = (target, _, _) async => rosterPage(2, target: target);
      final model = CommunityWorkspaceController(port, 'a' * 32);
      addTearDown(port.changes.close);
      addTearDown(model.dispose);
      await model.load();
      expect(model.image(memberRefOf(0)), memberRefOf(0).codeUnits);
      expect(port.batches.single, contains(memberRefOf(0)));
    }
  });

  test('renewal keeps pictures shown; equal bytes keep their object', () async {
    final (port, model) = await open();
    final shown = model.image(other);
    port.gate = Completer<void>();
    final blanks = <int>[];
    model.addListener(() {
      if (model.image(other) == null) blanks.add(port.batches.length);
    });
    var renewal = model.renewReference('c' * 32);
    await pumpEventQueue();
    expect(port.batches, hasLength(2));
    expect(model.targetRef, 'c' * 32);
    expect(model.image(other), same(shown));
    expect(model.imageLoading(other), isFalse);
    expect(model.avatars.isFresh(other, null), isFalse);
    port.gate!.complete();
    await renewal;
    expect(model.image(other), same(shown));

    port.gate = Completer<void>();
    port.answer = (_) => avatarOk([9]);
    renewal = model.renewReference('d' * 32);
    await pumpEventQueue();
    expect(model.image(other), same(shown));
    port.gate!.complete();
    await renewal;
    expect(model.image(other), [9]);
    expect(blanks, isEmpty);
  });

  test('a changed version shows the old picture until the new one', () async {
    final port = BatchAvatarPort();
    var version = 'a' * 64;
    port.reader = (target, _, _) async =>
        rosterPage(3, target: target, version: version);
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    final shown = model.image(other);
    await model.renewReference('c' * 32);
    expect(port.batches, hasLength(1), reason: 'an unchanged version is kept');
    version = 'b' * 64;
    port
      ..gate = Completer<void>()
      ..answer = (_) => avatarOk([9]);
    final reading = model.load();
    await pumpEventQueue();
    expect(port.batches, hasLength(2));
    expect(model.image(other), same(shown));
    expect(model.imageLoading(other), isFalse);
    port.gate!.complete();
    await reading;
    expect(model.image(other), [9]);
  });

  test('an unversioned picture is read again after a minute', () async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, model) = await open(now: () => now);
    now = now.add(const Duration(seconds: 59));
    await model.load();
    expect(port.batches, hasLength(1));
    now = now.add(const Duration(seconds: 1));
    port
      ..gate = Completer<void>()
      ..answer = (_) => avatarOk([9]);
    final reading = model.load();
    await pumpEventQueue();
    expect(port.batches, hasLength(2));
    expect(model.image(other), other.codeUnits);
    port.gate!.complete();
    await reading;
    expect(model.image(other), [9]);
  });

  group('withdrawal', () {
    test('an answer without portrait', () async {
      final (port, model) = await open();
      port.answer = (ref) =>
          ref == other ? avatarNone : avatarOk(ref.codeUnits);
      await model.renewReference('c' * 32);
      expect(model.image(other), isNull);
      expect(model.imageFailed(other), isFalse);
      expect(model.avatars.held(other), isNull);
      expect(model.image(memberRefOf(2)), isNotNull);
    });

    for (final gone in [false, true]) {
      test(gone ? 'a member who left' : 'a roster without avatar', () async {
        final (port, model) = await open();
        port.gate = Completer<void>();
        port.reader = (target, _, _) async => rosterPage(
          3,
          target: target,
          withoutAvatar: gone ? const {} : {1},
          absent: gone ? {1} : const {},
        );
        final renewal = model.renewReference('c' * 32);
        await pumpEventQueue();
        expect(model.image(other), isNull);
        expect(model.imageLoading(other), isFalse);
        expect(model.avatars.held(other), isNull);
        expect(port.batches.last, isNot(contains(other)));
        port.gate!.complete();
        await renewal;
        expect(model.image(other), isNull);
      });
    }

    for (final code in [
      'notAllowed',
      'identityUnavailable',
      'refreshRequired',
    ]) {
      test('$code for the batch clears the page', () async {
        final (port, model) = await open();
        port.failure = CommunityFailure(code);
        await model.renewReference('c' * 32);
        expect(model.workspace, isNull);
        expect(model.error, code);
        expect(model.image(other), isNull);
        expect(model.avatars.held(other), isNull);
      });
    }

    test('an account change during the read', () async {
      final (port, model) = await open();
      port.gate = Completer<void>();
      final renewal = model.renewReference('c' * 32);
      await pumpEventQueue();
      port.changes.add(null);
      expect(model.image(other), isNull);
      expect(model.avatars.held(other), isNull);
      port.gate!.complete();
      await renewal;
      await pumpEventQueue();
      expect(model.workspace, isNull);
      expect(model.image(other), isNull);
      expect(model.avatars.retainedPictures, 0);
    });

    test('a failed renewal', () async {
      final (port, model) = await open();
      port.reader = (_, _, _) async =>
          throw const CommunityFailure('unavailable');
      await model.renewReference('c' * 32);
      expect(model.workspace, isNull);
      expect(model.image(other), isNull);
      expect(model.avatars.held(other), isNull);
    });
  });

  test('an unreachable roster ends unversioned pictures too', () async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, model) = await open(now: () => now);
    final withdrawn = <String>{};
    model.avatars.watchWithdrawals(withdrawn.add);
    port.reader = (_, _, _) async =>
        throw const CommunityFailure('unavailable');
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await model.load(silent: true);
    expect(model.image(other), isNotNull);
    expect(withdrawn, isEmpty);
    now = now.add(const Duration(seconds: 1));
    await model.load(silent: true);
    expect(model.workspace, isNotNull, reason: 'the rows stay');
    expect(model.image(other), isNull);
    expect(withdrawn, contains(other), reason: 'other lists drop their copy');
    expect(port.batches, hasLength(1));
  });

  test('versioned pictures outlast an unreachable roster', () async {
    var now = DateTime.utc(2026, 12, 21);
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async =>
        rosterPage(3, target: target, version: 'a' * 64);
    final model = CommunityWorkspaceController(port, 'a' * 32, now: () => now);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    port.reader = (_, _, _) async =>
        throw const CommunityFailure('unavailable');
    now = now.add(const Duration(minutes: 30));
    await model.load(silent: true);
    expect(model.image(other), isNotNull);
  });

  test('an evicted picture still ends for the lists that show it', () async {
    var now = DateTime.utc(2026, 12, 21);
    final port = BatchAvatarPort();
    final cache = CommunityAvatarCache(now: () => now);
    addTearDown(port.changes.close);
    addTearDown(cache.dispose);
    port.answer = (_) => avatarOk(List.filled(512 * 1024, 1));
    for (var i = 1; i <= 40; i++) {
      await cache.member(port, 'a' * 32, rosterMember(i));
    }
    expect(cache.portrait(port, rosterMember(1)), isNull);
    final withdrawn = <String>[];
    cache.watchWithdrawals(withdrawn.add);
    now = now.add(const Duration(minutes: 10));
    cache.expireUnconfirmed();
    expect(withdrawn, contains(memberRefOf(1)));
    expect(withdrawn, hasLength(40));
    expect(cache.retainedBytes, 0);
  });

  for (final code in ['notAllowed', 'identityUnavailable']) {
    test('$code in another list withdraws every picture', () async {
      final (port, model) = await open();
      port.failure = CommunityFailure(code);
      await expectLater(
        model.avatars.member(
          port,
          model.targetRef,
          rosterMember(9),
          group: Object(),
        ),
        throwsA(isA<CommunityFailure>()),
      );
      expect(model.workspace, isNull);
      expect(model.error, code);
      expect(model.image(other), isNull);
      expect(model.avatars.portrait(port, rosterMember(1)), isNull);
      expect(model.avatars.retainedPictures, 0);
    });
  }

  for (final allowed in [true, false]) {
    test('a retired reference in another list asks the roster '
        '(${allowed ? 'still allowed' : 'refused'})', () async {
      final (port, model) = await open();
      var reads = 0;
      port.reader = (target, _, _) async {
        reads++;
        if (!allowed) throw const CommunityFailure('notAllowed');
        return rosterPage(3, target: target);
      };
      port.failure = const CommunityFailure('refreshRequired');
      final group = Object();
      await Future.wait([
        for (var i = 7; i < 12; i++)
          expectLater(
            model.avatars.member(
              port,
              model.targetRef,
              rosterMember(i),
              group: group,
            ),
            throwsA(isA<CommunityFailure>()),
          ),
      ]);
      await pumpEventQueue();
      expect(reads, 1);
      expect(model.workspace, allowed ? isNotNull : isNull);
      expect(model.image(other), allowed ? isNotNull : isNull);
    });
  }

  for (final joined in [false, true]) {
    test(
      'one person who left another list keeps the page '
      '(${joined ? 'page joined that batch' : 'page asks afterwards'})',
      () async {
        var now = DateTime.utc(2026, 12, 21);
        final (port, model) = await open(now: () => now);
        now = now.add(const Duration(minutes: 1));
        port.refused[memberRefOf(9)] = const CommunityFailure(
          'refreshRequired',
        );
        port.gate = Completer<void>();
        final online = Object();
        final reads = Future.wait([
          for (final i in [1, 9])
            expectLater(
              model.avatars.member(
                port,
                model.targetRef,
                rosterMember(i),
                group: online,
              ),
              throwsA(isA<CommunityFailure>()),
            ),
        ]);
        await pumpEventQueue();
        expect(port.batches.last, [other, memberRefOf(9)]);
        final page = joined ? model.load() : null;
        await pumpEventQueue();
        port.gate!.complete();
        await reads;
        await page;
        await pumpEventQueue();
        expect(model.error, isNull);
        expect(model.workspace, isNotNull);
        expect(model.image(other), other.codeUnits);
        expect(model.imageFailed(other), isFalse);
        expect(
          port.batches.where((batch) => batch.contains(memberRefOf(9))),
          hasLength(1),
          reason: 'the person who left is not asked for again at once',
        );
      },
    );
  }

  for (final code in ['notAllowed', 'identityUnavailable']) {
    test('$code for a person who just left still withdraws all', () async {
      final (port, model) = await open();
      port.gate = Completer<void>();
      port.failure = CommunityFailure(code);
      final read = model.avatars.member(
        port,
        model.targetRef,
        rosterMember(9),
        group: Object(),
      );
      await pumpEventQueue();
      expect(port.batches.last, [memberRefOf(9)]);
      model.avatars.drop(memberRefOf(9));
      port.gate!.complete();
      expect(await read, isNull);
      await pumpEventQueue();
      expect(model.workspace, isNull);
      expect(model.error, code);
      expect(model.avatars.retainedPictures, 0);
    });
  }

  test('pressing refresh during that batch keeps the page too', () async {
    var now = DateTime.utc(2026, 12, 21);
    final port = BatchAvatarPort()
      ..answer = (ref) => ref == other ? avatarFailed : avatarOk(ref.codeUnits);
    port.reader = (target, _, _) async => rosterPage(3, target: target);
    final model = CommunityWorkspaceController(port, 'a' * 32, now: () => now);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    expect(model.imageFailed(other), isTrue);
    now = now.add(const Duration(seconds: 10));
    port.answer = (ref) => avatarOk(ref.codeUnits);
    port.refused[memberRefOf(9)] = const CommunityFailure('refreshRequired');
    port.gate = Completer<void>();
    final online = Object();
    final reads = Future.wait([
      for (final i in [1, 9])
        expectLater(
          model.avatars.member(
            port,
            model.targetRef,
            rosterMember(i),
            group: online,
          ),
          throwsA(isA<CommunityFailure>()),
        ),
    ]);
    await pumpEventQueue();
    expect(port.batches.last, [other, memberRefOf(9)]);
    // The reader's own refresh takes the failed portrait out and asks again.
    final page = model.load();
    await pumpEventQueue();
    port.gate!.complete();
    await reads;
    await page;
    await pumpEventQueue();
    expect(model.error, isNull);
    expect(model.workspace, isNotNull);
    expect(model.image(other), other.codeUnits);
    expect(port.batches.last, [other]);
  });

  test('a picture held after a failed read follows another list', () async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, model) = await open(now: () => now);
    now = now.add(const Duration(minutes: 1));
    port.answer = (_) => avatarFailed;
    await model.load(silent: true);
    expect(model.imageFailed(other), isTrue);
    expect(model.image(other), other.codeUnits, reason: 'held');
    now = now.add(const Duration(seconds: 10));
    port.answer = (_) => avatarOk([9]);
    await model.avatars.member(
      port,
      model.targetRef,
      rosterMember(1),
      group: Object(),
    );
    expect(model.image(other), [9]);
  });

  for (final code in ['notAllowed', 'identityUnavailable']) {
    test('$code for a page already left still withdraws all', () async {
      final port = BatchAvatarPort();
      port.reader = (target, query, _) async => query.isEmpty
          ? rosterPage(3, target: target)
          : rosterPage(6, target: target, query: query, absent: {0, 1, 2});
      port.refused[memberRefOf(0)] = CommunityFailure(code);
      final model = CommunityWorkspaceController(port, 'a' * 32);
      addTearDown(port.changes.close);
      addTearDown(model.dispose);
      final first = port.gate = Completer<void>();
      final old = model.load();
      await pumpEventQueue();
      expect(port.batches, hasLength(1));
      port.gate = null;
      await model.load(search: 'x');
      expect(model.image(memberRefOf(4)), isNotNull);
      first.complete();
      await old;
      await pumpEventQueue();
      expect(model.workspace, isNull);
      expect(model.error, code);
      expect(model.image(memberRefOf(4)), isNull);
      expect(model.avatars.retainedPictures, 0);
    });
  }

  test('a new picture in another list replaces the page copy', () async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, model) = await open(now: () => now);
    port.reader = (_, _, _) async =>
        throw const CommunityFailure('unavailable');
    now = now.add(const Duration(minutes: 1));
    await model.load(silent: true);
    expect(model.image(other), other.codeUnits);
    port.answer = (_) => avatarOk([9]);
    var painted = 0;
    model.addListener(() => painted++);
    await model.avatars.member(
      port,
      model.targetRef,
      rosterMember(1),
      group: Object(),
    );
    expect(model.image(other), [9]);
    expect(painted, 1);
    // The other list keeps confirming it, so the page may keep it too.
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await model.load(silent: true);
    expect(model.image(other), [9]);
    now = now.add(const Duration(seconds: 1));
    await model.load(silent: true);
    expect(model.image(other), isNull);
  });

  test('a background refresh keeps the wait after a failed portrait', () async {
    var now = DateTime.utc(2026, 12, 21);
    final port = BatchAvatarPort()
      ..answer = (ref) => ref == other ? avatarFailed : avatarOk(ref.codeUnits);
    port.reader = (target, _, _) async => rosterPage(3, target: target);
    final model = CommunityWorkspaceController(port, 'a' * 32, now: () => now);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    await model.load();
    expect(model.imageFailed(other), isTrue);
    now = now.add(const Duration(seconds: 2));
    await model.refreshFromActivity();
    await model.refreshFromActivity();
    expect(port.batches, hasLength(1));
    expect(model.imageFailed(other), isTrue);
    await model.load();
    expect(port.batches, hasLength(2), reason: 'the reader pressed refresh');
    now = now.add(const Duration(seconds: 10));
    port.answer = (ref) => avatarOk(ref.codeUnits);
    await model.refreshFromActivity();
    expect(port.batches, hasLength(3));
    expect(model.image(other), isNotNull);
  });

  test('a hidden page sends no further batch until it shows again', () async {
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async => rosterPage(20, target: target);
    port.answer = (ref) => port.batches.length == 1 && ref != memberRefOf(0)
        ? avatarLater
        : avatarOk(ref.codeUnits);
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    final view = Object();
    model.setViewVisible(view, true);
    port.gate = Completer<void>();
    final reading = model.load();
    await pumpEventQueue();
    expect(port.batches, hasLength(1));
    model.setViewVisible(view, false);
    port.gate!.complete();
    await pumpEventQueue();
    expect(port.batches, hasLength(1));
    expect(model.image(memberRefOf(0)), isNotNull);
    // Another visible list still gets the person it asks for, and only that.
    final shared = model.avatars.member(
      port,
      model.targetRef,
      rosterMember(1),
      group: Object(),
    );
    expect(await shared, isNotNull);
    expect(port.batches.last, [other]);
    model.setViewVisible(view, true);
    await reading;
    expect(port.batches, hasLength(3));
    expect(port.batches.last, hasLength(18));
    expect(model.image(memberRefOf(19)), isNotNull);
  });

  test('a page being replaced by another view stays shown', () async {
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async => rosterPage(3, target: target);
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    final before = Object(), after = Object();
    model
      ..setViewVisible(before, true)
      ..setViewVisible(after, true)
      ..setViewVisible(before, false);
    await model.load().timeout(const Duration(seconds: 5));
    expect(model.image(other), isNotNull);
  });

  test('preparing a page needs no view', () async {
    final port = BatchAvatarPort();
    port.reader = (target, _, _) async => rosterPage(3, target: target);
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    model.setViewVisible(Object(), false);
    await model.prefetch().timeout(const Duration(seconds: 5));
    expect(port.batches, hasLength(1));
  });

  testWidgets('a hidden page does not retry a failed roster', (tester) async {
    final port = BatchAvatarPort();
    var reads = 0;
    port.reader = (_, _, _) async {
      reads++;
      throw const CommunityFailure('unavailable');
    };
    final model = CommunityWorkspaceController(port, 'a' * 32);
    addTearDown(port.changes.close);
    addTearDown(model.dispose);
    final view = Object();
    model.setViewVisible(view, true);
    await model.load();
    model.setViewVisible(view, false);
    await tester.pump(const Duration(minutes: 5));
    expect(reads, 1);
    model.setViewVisible(view, true);
    await tester.pump(const Duration(seconds: 6));
    expect(reads, 2);
    model.setViewVisible(view, false);
  });

  testWidgets('a picture that cannot be renewed leaves after ten minutes', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 21);
    final (port, model) = await open(now: () => now);
    port.failure = const CommunityFailure('unavailable');
    await model.renewReference('c' * 32);
    expect(model.image(other), other.codeUnits);
    expect(model.imageFailed(other), isTrue);
    now = now.add(const Duration(minutes: 9, seconds: 59));
    await tester.pump(const Duration(minutes: 9, seconds: 59));
    expect(model.image(other), isNotNull);
    var notified = false;
    model.addListener(() => notified = true);
    now = now.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(model.image(other), isNull);
    expect(notified, isTrue, reason: 'the page must repaint by itself');
  });

  testWidgets('the online pane reads an unversioned portrait each minute', (
    tester,
  ) async {
    var now = DateTime.utc(2026, 12, 21);
    final port = BatchAvatarPort()
      ..answer = (_) => avatarOk(base64Decode(_png));
    final avatars = CommunityAvatarCache(now: () => now);
    addTearDown(port.changes.close);
    addTearDown(avatars.dispose);
    port.reader = (target, query, _) async {
      final payload = workspacePayload(target: target, query: query);
      ((payload['members'] as List).single as Map)
        ..['hasAvatar'] = true
        ..['publicOnline'] = true;
      return CommunityWorkspace.parse(payload);
    };
    await tester.pumpWidget(
      polishApp(
        OrganizationHolo(
          child: SizedBox(
            width: 320,
            height: 600,
            child: CommunityOnlineMembersPane(
              port: port,
              targetRef: 'a' * 32,
              avatars: avatars,
              onAllMembers: () {},
            ),
          ),
        ),
      ),
    );
    Future<void> refresh() async {
      await tester.pump(const Duration(seconds: 15));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Uint8List? shown() => tester
        .widget<CommunityWorkspaceImage>(find.byType(CommunityWorkspaceImage))
        .bytes;
    await refresh();
    expect(port.batches, hasLength(1));
    now = now.add(const Duration(minutes: 1));
    port.answer = (_) => avatarOk(base64Decode(photo.split(',').last));
    await refresh();
    expect(port.batches, hasLength(2));
    expect(shown(), base64Decode(photo.split(',').last));
    // Nothing answers any more: the row lets go after ten minutes.
    port
      ..failure = const CommunityFailure('unavailable')
      ..reader = (_, _, _) async => throw const CommunityFailure('unavailable');
    now = now.add(const Duration(minutes: 9));
    await refresh();
    expect(shown(), isNotNull);
    now = now.add(const Duration(minutes: 1));
    await refresh();
    expect(shown(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the online pane keeps, then withdraws, a renewed portrait', (
    tester,
  ) async {
    final port = BatchAvatarPort()
      ..answer = (_) => avatarOk(base64Decode(_png));
    final avatars = CommunityAvatarCache();
    addTearDown(port.changes.close);
    addTearDown(avatars.dispose);
    port.reader = (target, query, _) async {
      final payload = workspacePayload(target: target, query: query);
      ((payload['members'] as List).single as Map)
        ..['hasAvatar'] = true
        ..['publicOnline'] = true;
      return CommunityWorkspace.parse(payload);
    };
    Widget pane(String ref) => polishApp(
      OrganizationHolo(
        child: SizedBox(
          width: 320,
          height: 600,
          child: CommunityOnlineMembersPane(
            port: port,
            targetRef: ref,
            avatars: avatars,
            onAllMembers: () {},
          ),
        ),
      ),
    );
    CommunityWorkspaceImage image() => tester.widget<CommunityWorkspaceImage>(
      find.byType(CommunityWorkspaceImage),
    );

    await tester.pumpWidget(pane('a' * 32));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(image().bytes, base64Decode(_png));
    expect(port.batches, hasLength(1));

    port
      ..gate = Completer<void>()
      ..answer = (_) => avatarNone;
    avatars.retainCompleted();
    await tester.pumpWidget(pane('c' * 32));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      expect(image().bytes, isNotNull);
      expect(image().loading, isFalse);
    }
    expect(port.batches, hasLength(2));
    port.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(image().bytes, isNull);
    expect(image().loading, isFalse);
    expect(image().loadFailed, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
