import 'package:flutter/widgets.dart';

import 'personal_profile_wallpaper_catalog.dart';

typedef WallpaperImageLookup = Future<WallpaperImageStatus> Function(String id);

typedef WallpaperPreferences = ({String line, bool autoDownloadUnlocked});

/// Saved preferences plus the download lines this build has; [lines] is null
/// when the Host does not say (older Host), and then every line is offered.
typedef WallpaperSettings = ({WallpaperPreferences saved, Set<String>? lines});
typedef WallpaperPackStatus = ({
  int downloadedBytes,
  int totalBytes,
  bool inUse,
});

final class WallpaperImageStatus {
  const WallpaperImageStatus(
    this.state, {
    this.localPath,
    this.thumbnailPath,
    this.error,
    this.requiredMb,
    this.readyForUse = false,
  });

  final String state;
  final String? localPath, thumbnailPath, error;
  final int? requiredMb;
  final bool readyForUse;

  String? get verifiedThumbnailPath =>
      state == 'withdrawn' ? null : thumbnailPath;
}

final class ProfileWallpaperPack {
  const ProfileWallpaperPack(this.id, this.nameKey, this.imageIds);
  final String id, nameKey;
  final List<String> imageIds;
}

final class ProfileWallpaperUnlocks {
  const ProfileWallpaperUnlocks(this.imageIds);
  final Set<String> imageIds;
}

const freeProfileWallpapers = {
  'sc-21',
  'sc-38',
  'sc-11',
  'w54',
  'w121',
  'w06',
  'w29',
  'w30',
  'w33',
  'w36',
};

bool canSelectProfileWallpaper(String id, ProfileWallpaperUnlocks? unlocks) =>
    freeProfileWallpapers.contains(id) ||
    unlocks?.imageIds.contains(id) == true;

/// Thrown by [ProfileWallpaperPacks.packs] when this build has no download
/// sites (a preview build): no manifest can arrive, so a retry cannot help.
final class ProfileWallpaperPacksNotConfigured implements Exception {
  const ProfileWallpaperPacksNotConfigured();
}

abstract interface class ProfileWallpaperPacks {
  bool get available;
  int get generation;
  Stream<void> get changes;
  Future<List<ProfileWallpaperPack>> packs();
  Future<ProfileWallpaperUnlocks?> unlocks();
  Future<WallpaperImageStatus> image(String id, {required bool visitor});
  Future<WallpaperImageStatus> downloadImage(
    String id, {
    required bool visitor,
  });
  Future<WallpaperPackStatus> pack(String id);
  Future<void> downloadPack(String id, {bool newlyUnlocked = false});
  Future<void> deletePack(String id);
  Future<void> retry(String id);
  Future<WallpaperSettings> settings();
  Future<WallpaperSettings> saveSettings(WallpaperPreferences settings);
}

/// Candidate IDs narrow the request. Only the Host can authorize a transfer.
abstract interface class AutomaticWallpaperDownloads {
  /// Returns candidates the Host skipped so a later observation can retry them.
  Future<Set<String>> queueAutomatic(String pack, List<String> imageIds);
}

bool publicWallpaper(String id) =>
    id == PersonalProfileWallpaperCatalog.pageDefaultId ||
    freeProfileWallpapers.contains(id);

Future<void> queueAutomaticWallpapers(
  ProfileWallpaperPacks port,
  int generation,
  List<ProfileWallpaperPack> packs,
  Set<String> eligible,
  Set<String> requested,
) async {
  bool current() => port.available && port.generation == generation;
  if (port is! AutomaticWallpaperDownloads || !current()) return;
  final automatic = port as AutomaticWallpaperDownloads;
  if (!(await port.settings()).saved.autoDownloadUnlocked) return;
  for (final pack in packs) {
    if (!current()) return;
    final ids = pack.imageIds
        .where((id) => eligible.contains(id) && !requested.contains(id))
        .toList();
    if (ids.isEmpty) continue;
    final skipped = await automatic.queueAutomatic(pack.id, ids);
    if (!current()) return;
    requested.addAll(ids.where((id) => !skipped.contains(id)));
  }
}

/// A live picker re-reads its own account's unlocks after redemption.
/// A newly opened picker already does that in its initial load.
abstract final class ProfileWallpaperRefresh {
  static final _signals = Expando<ValueNotifier<int>>();
  static ValueNotifier<int> of(ProfileWallpaperPacks port) =>
      _signals[port] ??= ValueNotifier(0);
  static Future<void> redeemed(
    ProfileWallpaperPacks? port,
    Iterable<String> ids,
  ) async {
    notify(port);
    if (port == null || !port.available) return;
    final generation = port.generation;
    try {
      final packs = await port.packs();
      if (port.generation != generation || !port.available) return;
      final owned = await port.unlocks();
      if (owned == null) return;
      await queueAutomaticWallpapers(
        port,
        generation,
        packs,
        ids.where(owned.imageIds.contains).toSet(),
        <String>{},
      );
    } on Object {
      // The Host unlock observer can still queue a late manifest.
    }
  }

  static void notify(ProfileWallpaperPacks? port) {
    if (port != null) of(port).value++;
  }
}

class ProfileWallpaperScope extends InheritedWidget {
  const ProfileWallpaperScope({
    required this.port,
    required super.child,
    super.key,
  });
  final ProfileWallpaperPacks? port;

  static ProfileWallpaperPacks? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ProfileWallpaperScope>()?.port;

  @override
  bool updateShouldNotify(ProfileWallpaperScope oldWidget) =>
      port != oldWidget.port;
}
