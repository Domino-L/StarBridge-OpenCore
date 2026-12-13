import '../../features/friends/friends_module.dart';
import 'menu_account_avatar.dart';
import 'menu_friends_session_rows.dart';

/// Owns bounded avatar readers for the friend rows currently displayed.
final class MenuFriendAvatarCache {
  MenuFriendAvatarCache(this._onChanged);

  final void Function() _onChanged;
  final _avatars = <String, MenuAccountAvatar>{};

  String? read(FriendRow row) {
    final inline = menuFriendAvatar(row.avatar);
    if (inline != null) return inline;
    final ref = row.targetRef;
    if (ref == null || row.avatar == null) return null;
    if (!_avatars.containsKey(ref) && _avatars.length >= 32) return null;
    return _avatars
        .putIfAbsent(ref, () => MenuAccountAvatar(_onChanged))
        .read(row.avatar);
  }

  void retain(Set<String?> currentRefs) {
    for (final ref
        in _avatars.keys.where((ref) => !currentRefs.contains(ref)).toList()) {
      _avatars.remove(ref)!.dispose();
    }
  }

  void clear() {
    for (final avatar in _avatars.values) {
      avatar.dispose();
    }
    _avatars.clear();
  }
}
