import 'community_workspace_controller.dart';
import 'community_directory_models.dart';
import 'community_workspace_port.dart';
import 'community_workspace_reads.dart';
import 'community_chat_attention.dart';
import '../../shared/downloadable_image_cache.dart';
import '../../shared/remote_image_disk_cache.dart';

/// Recent account-scoped workspaces, independent of the lifetime of their pages.
/// Not a permissions cache: commands still use the Host's current authorization.
/// Least-recently-used eviction bounds retained lists and media across organizations.
final class CommunityWorkspaceSession implements DownloadableImageCache {
  CommunityWorkspaceSession({
    DateTime Function()? now,
    this.capacity = 4,
    this.attention,
    this.activityImageCache,
  }) : assert(capacity > 0),
       _now = now ?? DateTime.now;

  final DateTime Function() _now;
  late final reads = CommunityWorkspaceReads(_now);
  final int capacity;
  final CommunityChatAttention? attention;
  final RemoteImageDiskCache? activityImageCache;
  // Dart maps preserve insertion order; successful obtain moves an entry last.
  final _recent = <String, CommunityWorkspaceController>{};
  // LRU eviction must not discard a submitted message or its unknown outcome.
  // These remain account-owned until revisited/settled or explicitly cleared by
  // the account/membership boundary. No background resend or persistence.
  final _deliveryOwners = <String, CommunityWorkspaceController>{};
  CommunityWorkspacePort? _port;
  CommunityWorkspaceController? _current;
  String? _organizationKey;
  final _attemptedRoots = <(String, String)>{};
  bool _imagesPaused = false;

  Iterable<CommunityWorkspaceController> get _imageOwners => {
    ..._recent.values,
    ..._deliveryOwners.values,
    ?_current,
  };

  @override
  void beginImageMaintenance() {
    _imagesPaused = true;
    for (final owner in _imageOwners) {
      owner.setImageMaintenancePaused(true);
    }
  }

  @override
  void endImageMaintenance() {
    _imagesPaused = false;
    for (final owner in _imageOwners) {
      owner.setImageMaintenancePaused(false);
    }
  }

  CommunityWorkspaceController? _prepareController(
    CommunityWorkspacePort port,
    String targetRef,
    String organizationKey,
  ) {
    // Speculation never replaces an active account or evicts a user's page.
    if (_port != null && !identical(_port, port)) return null;
    _port = port;
    final existing =
        _recent[organizationKey] ?? _deliveryOwners[organizationKey];
    if (existing != null) {
      return existing.targetRef == targetRef ? existing : null;
    }
    if (_recent.length >= capacity) return null;
    return _recent[organizationKey] = (CommunityWorkspaceController(
      port,
      targetRef,
      attention: attention,
      activityImageCache: activityImageCache,
      now: _now,
      readWorkspace: (target, query, offset, reuse) =>
          reads.read(port, target, query, offset, reuseFresh: reuse),
    )..setImageMaintenancePaused(_imagesPaused));
  }

  Future<void> prefetch(
    CommunityWorkspacePort port,
    String targetRef,
    String organizationKey,
  ) async {
    final model = _prepareController(port, targetRef, organizationKey);
    if (model == null || !_attemptedRoots.add((organizationKey, targetRef))) {
      return;
    }
    await model.prefetch();
  }

  /// Returns after one existing controller batch; no page must be mounted.
  /// A full cache stops speculation instead of churning through memberships.
  /// [includeMedia] false prepares the root and sections only; remaining
  /// portraits/ship media are then loaded when the workspace is opened.
  Future<bool> prepareNextJoined(
    CommunityWorkspacePort port,
    Iterable<CommunityCard> candidates,
    String culture, {
    required bool Function() current,
  }) async {
    // Only the first eligible workspace speculates media.
    var includeMedia = true;
    for (final row in candidates) {
      if (!current()) return false;
      if (row.organizationRef == null ||
          !const {'owner', 'member'}.contains(row.relationship)) {
        continue;
      }
      if (await prepareNext(
        port,
        row.targetRef,
        row.organizationRef!,
        culture,
        includeMedia: includeMedia,
      )) {
        return true;
      }
      includeMedia = false;
    }
    return false;
  }

  Future<bool> prepareNext(
    CommunityWorkspacePort port,
    String targetRef,
    String organizationKey,
    String culture, {
    bool includeMedia = true,
  }) async {
    final model = _prepareController(port, targetRef, organizationKey);
    if (model == null) return false;
    if (model.busy || model.renewingReference) return true;
    if (model.workspace == null) {
      if (_attemptedRoots.contains((organizationKey, targetRef))) return false;
      await prefetch(port, targetRef, organizationKey);
      return true;
    }
    // Editors are explicitly foreground-owned; resume when they are left.
    if (model.selectedSection == 'manage') return false;
    if (model.needsSectionPreparation) {
      await model.prepareNextSection(culture);
      return true;
    }
    if (includeMedia && model.needsMediaPreparation) {
      await model.prepareRemainingMedia();
      return true;
    }
    return false;
  }

  CommunityWorkspaceController obtain(
    CommunityWorkspacePort port,
    String targetRef,
    String? organizationKey,
  ) {
    // A different account adapter or an unverified stable identity must never
    // inherit cached private data, even when the display names happen to match.
    if (!identical(_port, port) || organizationKey == null) clear();
    if (_current != null && _organizationKey == null) {
      _current!.dispose();
      _current = null;
    }
    _port = port;
    _organizationKey = organizationKey;
    final current = organizationKey == null
        ? null
        : (_recent.remove(organizationKey) ??
              _deliveryOwners.remove(organizationKey));
    final result =
        current ??
        CommunityWorkspaceController(
          port,
          targetRef,
          attention: attention,
          activityImageCache: activityImageCache,
          now: _now,
          readWorkspace: (target, query, offset, reuse) =>
              reads.read(port, target, query, offset, reuseFresh: reuse),
        );
    _current = result;
    result.setImageMaintenancePaused(_imagesPaused);
    if (organizationKey != null) {
      _recent[organizationKey] = result;
      while (_recent.length > capacity) {
        final evicted = _recent.keys.first;
        final old = _recent.remove(evicted)!;
        if (old.hasLocalDelivery) {
          _deliveryOwners[evicted] = old;
        } else {
          old.dispose();
        }
        _attemptedRoots.removeWhere((entry) => entry.$1 == evicted);
      }
    }
    return result;
  }

  void clear() {
    reads.clear();
    if (_organizationKey == null) _current?.dispose();
    for (final controller in _recent.values) {
      controller.dispose();
    }
    for (final controller in _deliveryOwners.values) {
      controller.dispose();
    }
    _deliveryOwners.clear();
    _recent.clear();
    _attemptedRoots.clear();
    _port = null;
    _current = null;
    _organizationKey = null;
  }
}
