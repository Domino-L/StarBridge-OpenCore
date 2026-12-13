import 'dart:convert';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/bridge/bridge_public_images.dart';
import '../personal_profile/personal_profile_models.dart';

final publicRsiHandle = RegExp(r'^[A-Za-z0-9_-]{1,60}$');
final publicRsiSid = RegExp(r'^[A-Z0-9]{1,10}$');

Future<Map<String, Object?>?> readPublicOrganization(
  String sid,
  Future<BridgeEnvelope> Function(String, Map<String, Object?>) send,
) async {
  if (!publicRsiSid.hasMatch(sid)) return null;
  try {
    final response = await send('officialFleet.publicOrganization', {
      'schemaVersion': 1,
      'sid': sid,
    });
    final data = response.payload;
    return response.status == 'ok' &&
            data['schemaVersion'] == 1 &&
            data['sid'] == sid &&
            data['profile'] is Map<String, Object?>
        ? {...data['profile'] as Map<String, Object?>, 'name': data['name']}
        : null;
  } on Object {
    return null;
  }
}

Future<PersonalProfileSnapshot> readPublicVisitorProfile(
  BridgeClientSession session,
  String handle, {
  required Future<BridgeEnvelope> Function(String, Map<String, Object?>) send,
  required bool Function() current,
  required Set<BridgeRequestOperation> operations,
}) async {
  const unavailable = PersonalProfileSnapshot.unavailable(
    failureKey: 'profile.error.unavailable',
  );
  if (!current() || !publicRsiHandle.hasMatch(handle)) return unavailable;
  try {
    final response = await send('users.publicRsiProfile', {
      'schemaVersion': 1,
      'handle': handle,
    });
    final data = response.payload;
    final confirmed = data['handle'];
    final name = data['displayName'];
    if (!current() ||
        response.status != 'ok' ||
        data['schemaVersion'] != 1 ||
        confirmed is! String ||
        confirmed.toLowerCase() != handle.toLowerCase() ||
        name is! String ||
        name.isEmpty) {
      return unavailable;
    }
    final sid = data['organizationSid'];
    final org =
        sid is String &&
            session.hostCapabilities.contains(
              'officialFleet.publicOrganization',
            )
        ? await readPublicOrganization(sid, send)
        : null;
    if (!current()) return unavailable;
    String? avatar;
    if (data['avatarUrl'] case final String url
        when session.hostCapabilities.contains('publicImages.open')) {
      final uri = Uri.tryParse(url);
      if (uri != null && isPublicImageSource(uri)) {
        final bytes = await readPublicImage(
          session,
          uri,
          maxBytes: 512 * 1024,
          followRedirects: true,
          current: current,
          operations: operations,
        );
        if (bytes != null && bytes.length >= 8) {
          if (bytes[0] == 0x89 && bytes[1] == 0x50) {
            avatar = 'data:image/png;base64,${base64Encode(bytes)}';
          } else if (bytes[0] == 0xff && bytes[1] == 0xd8) {
            avatar = 'data:image/jpeg;base64,${base64Encode(bytes)}';
          }
        }
      }
    }
    if (!current()) return unavailable;
    final orgName = org?['name'] ?? data['organizationName'];
    return PersonalProfileSnapshot.available(
      callSign: name,
      gameHandle: confirmed,
      about: data['about'] is String ? data['about'] as String : '',
      avatarStyle: 0,
      avatarImageData: avatar,
      wallpaperId: 'none',
      visibility: PersonalProfileVisibility.everyone,
      presenceIntent: PersonalProfilePresenceIntent.none,
      affiliations: [
        if (sid is String && publicRsiSid.hasMatch(sid))
          PersonalProfileAffiliationSummary(
            name: orgName is String && orgName.isNotEmpty ? orgName : sid,
            code: sid,
            kind: PersonalProfileAffiliationKind.officialFleet,
            positionLabelKey: '',
            logoUrl: org?['logoUrl'] as String?,
          ),
      ],
      availabilityWindows: const [],
      timeZoneLabel: '',
      gameplayMinutes: null,
      activityRhythm: PersonalProfileActivityRhythm.casual,
      roles: const [],
      participationInterests: const [],
      supportCapabilities: const [],
      shipWishlist: const [],
      favoriteShips: const [],
      hangarSummary: const PersonalProfileHangarSummary.empty(),
      moduleLayout: const [],
      allowEditing: false,
    );
  } on Object {
    return unavailable;
  }
}
