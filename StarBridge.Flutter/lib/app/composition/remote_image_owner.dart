import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../shared/remote_image_loader.dart';

/// The original account projection fences the renderer's private image bytes.
/// The Host owns the separate public cache.
final class RemoteImageOwner {
  RemoteImageOwner(this.account, this.loader) {
    account.addListener(_changed);
    _changed();
  }
  final ValueListenable<AccountProjection> account;
  final RemoteImageLoader loader;
  Object? _owner;
  void _changed() {
    final current = account.value;
    final owner = (
      current.generation,
      current.isSignedIn || current.isLegacyAccount,
    );
    if (_owner != owner) {
      _owner = owner;
      loader.selectPrivateImageOwner(owner.$2);
    }
  }

  void dispose() {
    account.removeListener(_changed);
  }
}
