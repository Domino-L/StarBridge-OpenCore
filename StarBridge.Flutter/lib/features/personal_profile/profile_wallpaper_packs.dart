import 'package:flutter/widgets.dart';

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

/// A live picker re-reads its own account's unlocks after redemption.
/// A newly opened picker already does that in its initial load.
abstract final class ProfileWallpaperRefresh {
  static final _signals = Expando<ValueNotifier<int>>();
  static ValueNotifier<int> of(ProfileWallpaperPacks port) =>
      _signals[port] ??= ValueNotifier(0);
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
