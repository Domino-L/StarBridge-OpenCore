import 'dart:typed_data';

import 'community_avatar_cache.dart';
import 'community_own_avatar.dart';
import 'community_workspace_port.dart';

/// Pictures one roster page asks for: (key, kind, member reference).
List<(String, String, String?)> communityImageRequests(
  Object port,
  CommunityWorkspace result, {
  bool preparing = false,
}) {
  // Self first allows the account portrait to be reused immediately.
  // Speculation is bounded to eight portraits from the already-read page;
  // never walk member pages or download banners before navigation.
  final pictured = result.members
      .where((member) => memberHasPortrait(port, member))
      .toList();
  final members = [
    ...pictured.where((member) => member.isSelf),
    ...pictured.where((member) => !member.isSelf),
  ];
  final portraits = preparing ? members.take(8).toList() : members;
  return [
    for (final member in portraits.where((member) => member.isSelf))
      (member.memberRef, 'avatar', member.memberRef),
    if (result.hasLogo) ('logo', 'logo', null),
    for (final member in portraits.where((member) => !member.isSelf))
      (member.memberRef, 'avatar', member.memberRef),
    if (!preparing && result.hasBanner) ('banner', 'banner', null),
    if (!preparing && result.hasBackground) ('background', 'background', null),
  ];
}

Set<String> communityImageKeys(Object port, CommunityWorkspace result) => {
  for (final (key, _, _) in communityImageRequests(port, result)) key,
};

/// Which members of the displayed page may show the previous picture while the
/// next one is read. The pictures themselves stay in the avatar cache.
final class CommunityWorkspacePortraits {
  CommunityWorkspacePortraits(this._port, this._avatars);
  final CommunityWorkspacePort _port;
  final CommunityAvatarCache _avatars;
  final _shown = <String>{}, _own = <String>{};

  Uint8List? held(String key) =>
      _shown.contains(key) ? _avatars.held(key) : null;

  bool isOwn(String key) => _own.contains(key);

  /// Another list read this member again. The page's copy without a content
  /// version, or the held picture it still shows after a failed read, follows;
  /// true when the picture on screen changed.
  bool adopt(
    CommunityWorkspace? page,
    String memberRef,
    Uint8List bytes,
    Map<String, Uint8List> images,
  ) {
    if (identical(images[memberRef], bytes) || !_shown.contains(memberRef)) {
      return false;
    }
    final unversioned = page?.members.any(
      (m) => m.memberRef == memberRef && (m.avatarVersion ?? '').isEmpty,
    );
    if (unversioned != true) return false;
    images[memberRef] = bytes;
    return true;
  }

  /// Applies an accepted roster page to the [images] on screen.
  void accept(
    CommunityWorkspace? previous,
    CommunityWorkspace next,
    Map<String, Uint8List> images,
  ) {
    final own = {
      for (final member in next.members)
        member.memberRef: ?ownMemberAvatarBytes(_port, member),
    };
    _shown
      ..clear()
      ..addAll([
        for (final member in next.members)
          if (member.hasAvatar && !own.containsKey(member.memberRef))
            member.memberRef,
      ]);
    for (final ref in _own) {
      if (!own.containsKey(ref)) images.remove(ref);
    }
    _own
      ..clear()
      ..addAll(own.keys);
    final present = {for (final member in next.members) member.memberRef};
    // Another page or search says nothing about the people it leaves out.
    final gone =
        previous?.query == next.query && previous?.offset == next.offset
        ? previous!.members.where((m) => !present.contains(m.memberRef))
        : const <CommunityWorkspaceMember>[];
    for (final member in [
      ...gone,
      ...next.members.where((member) => !member.hasAvatar),
    ]) {
      _avatars.drop(member.memberRef);
    }
    for (final member in next.members) {
      if (_shown.contains(member.memberRef) &&
          (_avatars.outdated(member.memberRef, member.avatarVersion) ||
              _avatars.superseded(
                member.memberRef,
                member.avatarVersion,
                images[member.memberRef],
              ))) {
        images.remove(member.memberRef);
      }
    }
    images.addAll(own);
  }

  void clear() {
    _shown.clear();
    _own.clear();
  }
}
