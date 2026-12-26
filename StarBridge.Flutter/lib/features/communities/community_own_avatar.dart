import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'community_workspace_port.dart';

/// Optional, current-account inline image already obtained during sign-in.
/// It is display data only, never membership or authorization evidence.
abstract interface class CommunityOwnAvatarSource {
  String? get ownAvatarImageData;
}

/// The signed-in account's own chat presentation. Showing your own messages
/// needs no author proof, and hiding your profile does not hide it from you.
abstract interface class CommunityOwnIdentitySource
    implements CommunityOwnAvatarSource {
  String? get ownChatName;
}

/// The current account's own avatar bytes, whatever version a message carries.
Uint8List? ownCommunityAvatarBytes(Object source) {
  if (source is! CommunityOwnAvatarSource) return null;
  final data = source.ownAvatarImageData;
  return data == null
      ? null
      : readOwnCommunityAvatar(
          source,
          isSelf: true,
          version: sha256.convert(utf8.encode(data)).toString(),
        );
}

// Rows ask on every build: decode one account picture once per source.
final _ownPictures = Expando<(String, String, Uint8List?)>();

(String, String, Uint8List?)? _ownPicture(Object source) {
  if (source is! CommunityOwnAvatarSource) return null;
  final data = source.ownAvatarImageData;
  if (data == null) {
    _ownPictures[source] = null;
    return null;
  }
  final known = _ownPictures[source];
  if (known != null && known.$1 == data) return known;
  final bytes = ownCommunityAvatarBytes(source);
  return _ownPictures[source] = (
    data,
    sha256.convert(utf8.encode(data)).toString(),
    bytes != null && _isWholePicture(bytes) ? bytes : null,
  );
}

/// A cut off or mislabelled account picture must not replace the relay's own
/// portrait. Checks the file structure only, so the first frame already knows.
bool _isWholePicture(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int word(int at) => at + 4 <= bytes.length ? data.getUint32(at) : -1;
  if (word(0) == 0x89504E47 && word(4) == 0x0D0A1A0A) {
    // Chunks: length, type, content, checksum.
    if (word(12) != 0x49484452 || word(16) <= 0 || word(20) <= 0) return false;
    var pixels = false;
    for (var at = 8; at + 12 <= bytes.length;) {
      final length = word(at), type = word(at + 4);
      if (length > bytes.length - at - 12) return false;
      if (type == 0x49444154 && length > 0) pixels = true;
      if (type == 0x49454E44) return pixels;
      at += length + 12;
    }
    return false;
  }
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return false;
  // Segments up to the scan, then the end marker after it.
  var sized = false;
  for (var at = 2; at + 4 <= bytes.length && bytes[at] == 0xFF;) {
    final marker = bytes[at + 1];
    if (marker == 0xFF) {
      at++;
      continue;
    }
    if (marker == 0xDA) {
      for (var end = bytes.length - 2; sized && end > at + 3; end--) {
        if (bytes[end] == 0xFF && bytes[end + 1] == 0xD9) return true;
      }
      return false;
    }
    sized |=
        marker >= 0xC0 &&
        marker <= 0xCF &&
        !const {0xC4, 0xC8, 0xCC}.contains(marker);
    at += 2 + data.getUint16(at + 2);
  }
  return false;
}

/// The signed-in account's own row shows the account picture, whatever version
/// the roster names. Only the Host's isSelf identifies that row.
Uint8List? ownMemberAvatarBytes(
  Object source,
  CommunityWorkspaceMember member,
) => member.isSelf ? _ownPicture(source)?.$3 : null;

/// Content version of [ownMemberAvatarBytes], null when it has none.
String? ownMemberAvatarVersion(
  Object source,
  CommunityWorkspaceMember member,
) => ownMemberAvatarBytes(source, member) == null
    ? null
    : _ownPicture(source)?.$2;

bool memberHasPortrait(Object source, CommunityWorkspaceMember member) =>
    member.hasAvatar || ownMemberAvatarBytes(source, member) != null;

Uint8List? readOwnCommunityAvatar(
  Object source, {
  required bool isSelf,
  required String? version,
}) {
  if (!isSelf || version == null || source is! CommunityOwnAvatarSource) {
    return null;
  }
  final data = source.ownAvatarImageData;
  if (data == null ||
      data.length > ((512 * 1024 + 2) ~/ 3 * 4) + 24 ||
      !(data.startsWith('data:image/png;base64,') ||
          data.startsWith('data:image/jpeg;base64,'))) {
    return null;
  }
  // Same S2 content-version convention as the authorized member/chat metadata.
  // Never match by callsign, and never replace a newer or historical image.
  final encoded = data.substring(data.indexOf(',') + 1);
  // Older stored avatars may omit the data URI prefix; the account projection
  // adds it. Both matches still prove the exact same bytes, not a guessed user.
  if (sha256.convert(utf8.encode(data)).toString() != version &&
      sha256.convert(utf8.encode(encoded)).toString() != version) {
    return null;
  }
  try {
    final bytes = base64Decode(encoded);
    return bytes.isEmpty || bytes.length > 512 * 1024 ? null : bytes;
  } on FormatException {
    return null;
  }
}
