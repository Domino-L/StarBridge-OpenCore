import 'local_hangar_port.dart';

/// Saved value for "只用图鉴图"; an absent value means the owner's own image.
const localHangarCatalogImageScope = 'catalog';

extension LocalHangarImageScopeShip on LocalHangarShip {
  bool get catalogImageOnly => imageScope == localHangarCatalogImageScope;
}

/// Per-ship choice of the image others see in shared hangars (user D59/D61).
/// The ship itself always follows the hangar's sharing settings.
abstract interface class LocalHangarImageScopePort {
  bool get imageScopeAvailable;

  /// [scope] is `own` or [localHangarCatalogImageScope]. The local choice is
  /// saved before this returns; [LocalHangarImageScopeResult.synced] says
  /// whether the relay copy was updated too or is still waiting.
  Future<LocalHangarImageScopeResult> setImageScope(String scope);
}

final class LocalHangarImageScopeResult {
  const LocalHangarImageScopeResult({
    required this.catalogOnly,
    required this.synced,
  });
  final bool catalogOnly, synced;
}
