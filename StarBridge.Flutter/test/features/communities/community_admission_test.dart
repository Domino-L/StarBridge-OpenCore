import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/community_admission_controller.dart';
import 'package:starbridge_flutter/features/communities/community_invite_port.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';

class AdmissionInvites implements CommunityInvitePort {
  final events = StreamController<void>.broadcast(sync: true);
  final calls = <String>[];
  int previews = 0;
  CommunityInviteOutcome result = const CommunityInviteOutcome('accepted');
  Completer<CommunityInvitePreview>? holdPreview;
  Completer<CommunityInviteOutcome>? holdAccept;
  DateTime? expiry;
  bool already = false;
  bool conflict = false;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<CommunityInvitePreview> previewInvite(String code) async {
    previews++;
    if (code == 'bad') throw const CommunityFailure('inviteInvalid');
    return holdPreview == null ? value : holdPreview!.future;
  }

  CommunityInvitePreview get value => CommunityInvitePreview(
    previewRef: '1234567890abcdef1234567890abcdef',
    name: '组织 B',
    code: 'B',
    commander: 'Owner',
    memberCount: 10,
    joinPolicy: 'Open',
    expiresAt: expiry,
    remainingUses: 2,
    alreadyMember: already,
    membershipConflict: conflict,
  );
  @override
  Future<CommunityInviteOutcome> acceptInvite(
    String requestId,
    String previewRef,
  ) async {
    expect(requestId, matches(RegExp(r'^[a-f0-9]{32}$')));
    expect(previewRef, value.previewRef);
    calls.add('accept');
    return holdAccept == null ? result : holdAccept!.future;
  }
}

void main() {
  late AdmissionInvites invites;
  late CommunityAdmissionController model;
  var now = DateTime.utc(2026, 9, 7);
  setUp(() {
    now = DateTime.utc(2026, 9, 7);
    invites = AdmissionInvites();
    model = CommunityAdmissionController(invites, now: () => now);
  });
  tearDown(() async {
    model.dispose();
    await invites.events.close();
  });

  test('S2 membership conflict retains preview without joining', () async {
    invites.conflict = true;
    await model.verify('code');
    expect(model.preview!.membershipConflict, isTrue);
    await model.join();
    expect(model.canJoin, isFalse);
    expect(invites.calls, isEmpty);
  });
  test('a preview is not consent; one join is sent', () async {
    await model.join();
    await model.verify('code');
    expect(invites.calls, isEmpty);
    expect(model.canJoin, isTrue);
    await model.join();
    await model.join();
    expect(invites.calls, ['accept']);
    expect(model.outcome?.status, 'accepted');
  });
  test('changed invite clears old preview', () async {
    await model.verify('code');
    model.clearPreview();
    await model.join();
    expect(model.preview, isNull);
    expect(invites.calls, isEmpty);
    await model.verify('bad');
    expect(model.error, 'inviteInvalid');
  });
  test('already a member never joins', () async {
    invites.already = true;
    await model.verify('code');
    await model.join();
    expect(invites.calls, isEmpty);
  });
  test('expiry at boundary disables joining', () async {
    invites.expiry = now;
    await model.verify('code');
    expect(model.expired, isTrue);
    await model.join();
    expect(invites.calls, isEmpty);
  });
  test('expiry after the preview does not send a join', () async {
    invites.expiry = now.add(const Duration(seconds: 1));
    await model.verify('code');
    expect(model.canJoin, isTrue);
    now = now.add(const Duration(seconds: 2));
    await model.join();
    expect(invites.calls, isEmpty);
  });
  test(
    'unknown outcome locks flow against resending or new previews',
    () async {
      invites.result = const CommunityInviteOutcome(
        'unknown',
        error: 'outcomeUnknown',
      );
      await model.verify('code');
      await model.join();
      await model.join();
      await model.verify('other');
      model.clearPreview();
      expect(invites.previews, 1);
      expect(invites.calls, ['accept']);
      expect(model.outcome?.status, 'unknown');
    },
  );
  test('duplicate click while joining is pending cannot send twice', () async {
    await model.verify('code');
    invites.holdAccept = Completer();
    final joining = model.join();
    await model.join();
    invites.holdAccept!.complete(invites.result);
    await joining;
    expect(invites.calls, ['accept']);
  });
  test('account change discards a late preview', () async {
    invites.holdPreview = Completer();
    final pending = model.verify('code');
    invites.events.add(null);
    invites.holdPreview!.complete(invites.value);
    await pending;
    expect(model.invalidated, isTrue);
    expect(model.preview, isNull);
  });
  test('account change discards a late answer to joining', () async {
    await model.verify('code');
    invites.holdAccept = Completer();
    final pending = model.join();
    invites.events.add(null);
    invites.holdAccept!.complete(invites.result);
    await pending;
    expect(model.outcome, isNull);
    expect(model.canJoin, isFalse);
  });
}
