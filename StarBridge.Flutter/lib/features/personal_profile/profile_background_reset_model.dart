import 'package:flutter/foundation.dart';

/// Identity is shared by every projection of the same response.
@immutable
final class ProfileBackgroundReset {
  const ProfileBackgroundReset(
    this.previousWallpaperId,
    this.setId, {
    this.reason,
  });

  final String previousWallpaperId;
  final String? setId, reason;

  static ProfileBackgroundReset? tryParse(Object? value) {
    if (value is! Map) return null;
    final previous = value['previousWallpaperId'];
    final set = value['setId'];
    final reason = value['reason'];
    if (previous is! String ||
        previous.length > 80 ||
        previous == 'none' ||
        !RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(previous)) {
      return null;
    }
    if (set != null &&
        (set is! String ||
            set.length > 100 ||
            !RegExp(r'^wallpapers\.[a-z0-9][a-z0-9._-]*$').hasMatch(set))) {
      return null;
    }
    if (reason != null && (reason is! String || reason.length > 40)) {
      return null;
    }
    return ProfileBackgroundReset(
      previous,
      set as String?,
      reason: reason as String?,
    );
  }
}
