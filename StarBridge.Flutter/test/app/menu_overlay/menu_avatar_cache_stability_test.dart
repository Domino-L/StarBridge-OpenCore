import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organization_avatars.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart'
    show CommunityFailure;
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/features/communities/community_ships_port.dart';
import 'package:starbridge_flutter/features/communities/community_image_decoder.dart';

import 'menu_chat_media_test.dart' show photo;
import 'menu_organization_ships_test.dart' show FleetPort;

class _FailingFleetPort extends FleetPort {
  @override
  Future<Map<String, Object?>> readMedia(
    String targetRef,
    String kind, {
    String? memberRef,
    required int offset,
    String? version,
  }) async {
    avatarReads++;
    throw const CommunityFailure('unavailable');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'disabled avatar work stays off and retired decodes cannot reappear',
    () async {
      final gate = Completer<void>();
      var decodes = 0;
      final avatars = MenuOrganizationAvatars(
        decoder: (bytes, width) async {
          decodes++;
          await gate.future;
          return decodeCommunityImage(bytes, width);
        },
      );
      addTearDown(avatars.dispose);
      avatars.enabled = false;
      expect(await avatars.logo(photo), isNull);
      expect(decodes, 0);
      avatars.enabled = true;
      final stale = avatars.logo(photo, background: true);
      expect(decodes, 1);
      avatars.enabled = false;
      avatars.enabled = true;
      gate.complete();
      expect(await stale, isNull);
      expect(await avatars.logo(photo), isNotNull);
      expect(decodes, 2);
      avatars.clear();
      final pending = avatars.logo(photo, background: true);
      avatars.clear();
      expect(await pending, isNull);
    },
  );
  test('full logo cache does not evict a hit', () async {
    var decodes = 0;
    final avatars = MenuOrganizationAvatars(
      decoder: (bytes, width) {
        decodes++;
        return decodeCommunityImage(bytes, width);
      },
    );
    addTearDown(avatars.dispose);
    final png = base64Decode(photo.split(',').last);
    final images = [
      for (var i = 0; i < 32; i++)
        'data:image/png;base64,${base64Encode([...png, i])}',
    ];
    final first = avatars.logo(images.first);
    for (final image in images) {
      expect(await avatars.logo(image), isNotNull);
    }
    // A completed hit must stay available even when the capacity is reached.
    // Cache keys are deliberately varied without adding personal media.
    expect(await avatars.logo(images.first), await first);
    expect(decodes, 32);
  });
  test(
    'a foreground decode timeout preserves the pending shared decode',
    () async {
      final gate = Completer<void>();
      var decodes = 0;
      final avatars = MenuOrganizationAvatars(
        decoder: (bytes, width) async {
          decodes++;
          await gate.future;
          return decodeCommunityImage(bytes, width);
        },
      );
      addTearDown(avatars.dispose);
      expect(await avatars.logo(photo), isNull);
      final retry = avatars.logo(photo);
      gate.complete();
      expect(await retry, isNotNull);
      expect(decodes, 1);
    },
  );
  test('own menu row uses the account picture without a read', () async {
    final port = FleetPort()..ownAvatarImageData = photo;
    final avatars = MenuOrganizationAvatars();
    addTearDown(avatars.dispose);
    addTearDown(port.close);
    final member = CommunityWorkspaceMember.parse({
      'memberRef': 'b' * 32,
      'gameName': 'fixture',
      'callsign': '',
      'roleTitle': '',
      'roleColor': '#FFFFFF',
      'isSelf': true,
      'isOwner': false,
      'online': true,
      'hasAvatar': false,
      'avatarVersion': null,
      'liveStatus': 'online',
      'arrivalPendingConfirmation': false,
    });
    final row = avatars.bind({'avatar': null}, port, 'a' * 32, member);
    final picture = await avatars.read(port, 'a' * 32, member);
    expect(picture, isNotNull);
    expect(port.avatarReads, 0);
    final view = avatars.project({
      'organization': {
        'rows': [row],
      },
    });
    expect(
      ((view['organization'] as Map)['rows'] as List).single['avatar'],
      picture,
    );
  });
  test('a failed menu portrait is not read again at once', () async {
    final port = _FailingFleetPort();
    final avatars = MenuOrganizationAvatars();
    addTearDown(avatars.dispose);
    addTearDown(port.close);
    final member = CommunityWorkspaceMember.parse({
      'memberRef': 'c' * 32,
      'gameName': 'fixture',
      'callsign': '',
      'roleTitle': '',
      'roleColor': '#FFFFFF',
      'isSelf': false,
      'isOwner': false,
      'online': true,
      'hasAvatar': true,
      'avatarVersion': 'a' * 64,
      'liveStatus': 'online',
      'arrivalPendingConfirmation': false,
    });
    for (var i = 0; i < 3; i++) {
      expect(await avatars.read(port, 'a' * 32, member), isNull);
    }
    expect(port.avatarReads, 1);
  });
  test(
    'late member result cannot repopulate a cleared account scope',
    () async {
      final port = FleetPort();
      final avatars = MenuOrganizationAvatars();
      addTearDown(avatars.dispose);
      addTearDown(port.close);
      final ship = (await port.readShips(
        'a' * 32,
        query: CommunityShipQuery(text: ''),
      )).ships.first;
      final member = CommunityWorkspaceMember.parse({
        'memberRef': ship.ownerMemberRef,
        'gameName': 'fixture',
        'callsign': '',
        'roleTitle': '',
        'roleColor': '#FFFFFF',
        'isSelf': false,
        'isOwner': false,
        'online': true,
        'hasAvatar': true,
        'avatarVersion': ship.ownerAvatarVersion,
        'liveStatus': 'online',
        'arrivalPendingConfirmation': false,
      });
      final row = avatars.bind(
        <String, Object?>{'avatar': null},
        port,
        'a' * 32,
        member,
      );
      final read = avatars.read(port, 'a' * 32, member);
      avatars.clear();
      expect(await read, isNull);
      expect(
        ((avatars.project({
                      'organization': {
                        'rows': [row],
                      },
                    })['organization']
                    as Map)['rows']
                as List)
            .single['avatar'],
        isNull,
      );
    },
  );
}
