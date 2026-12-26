import 'dart:async';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'profile_wallpaper_packs.dart';

final class BridgeProfileWallpaperPacks implements ProfileWallpaperPacks, AutomaticWallpaperDownloads {
  const BridgeProfileWallpaperPacks(this.session);
  final BridgeClientSession session;

  @override
  bool get available => session.hostCapabilities.contains('wallpapers.manifest');

  @override
  int get generation => session.activeGeneration;

  @override
  Stream<void> get changes => Stream<void>.multi((listener) {
    final retire = session.observeGenerationChanges((_, _) => listener.add(null));
    final capabilities = session.capabilitiesChanged.listen(listener.add);
    final events = session.events.where((event) => const {
      'account.changed', 'hangarReader.changed', 'achievements.changed',
      'scmAchievements.changed', 'personalProfile.unlocksChanged',
    }.contains(event.name) || (event.name == 'wallpapers.manifestChanged' &&
        event.payload['schemaVersion'] == 1 && event.accountContext == null))
        .listen((_) => listener.add(null));
    listener.onCancel = () async {
      retire();
      await Future.wait([capabilities.cancel(), events.cancel()]);
    };
  });

  Future<Object?> _request(
    String name, [
    Map<String, Object?> fields = const {},
    BridgeAccountContext? owner,
    Duration? timeout,
  ]) async => (await _payload(name, fields, owner, timeout))['result'];

  Future<Map<String, Object?>> _payload(
    String name, [
    Map<String, Object?> fields = const {},
    BridgeAccountContext? owner,
    Duration? timeout,
  ]) async {
    final response = await session.request(
      'wallpapers.$name',
      accountContext: owner,
      timeout: timeout,
      payload: {'schemaVersion': 1, ...fields},
    );
    // Host serializes with "omit null values": `result: null` (no manifest,
    // and every command reply) arrives with no `result` key at all.
    if (response.payload['schemaVersion'] != 1) {
      throw const FormatException('Wallpaper response schema');
    }
    return response.payload;
  }

  @override
  Future<List<ProfileWallpaperPack>> packs() async {
    final payload = await _payload('manifest');
    final result = payload['result'] as Map?;
    if (result == null) {
      // A preview build without download sites says so (user 11-24).
      if (payload['remoteConfigured'] == false) {
        throw const ProfileWallpaperPacksNotConfigured();
      }
      return const [];
    }
    return [
      for (final row in (result['packs'] as List).cast<Map>())
        if (row['withdrawn'] == false)
          ProfileWallpaperPack(row['id'] as String, row['nameKey'] as String, [
            for (final image in (row['images'] as List).cast<Map>())
              image['id'] as String,
          ]),
    ];
  }

  Future<BridgeAccountContext?> _owner() async {
    final before = generation;
    final response = await session.request(
      'account.getCurrent', payload: const {'schemaVersion': 1},
    );
    return before == generation &&
            response.sessionGeneration == before &&
            response.payload['state'] == 'signedIn'
        ? response.accountContext
        : null;
  }

  @override
  Future<ProfileWallpaperUnlocks?> unlocks() async {
    // This optional capability requires the HK self-only account adapter.
    const capability = 'personalProfile.readUnlocks';
    if (!session.hostCapabilities.contains(capability)) return null;
    final before = generation;
    final owner = await _owner();
    if (owner == null || before != generation) return null;
    final response = await session.request(
      capability, accountContext: owner, payload: const {'schemaVersion': 1},
    );
    final responseOwner = response.accountContext;
    if (before != generation ||
        response.sessionGeneration != before ||
        responseOwner?.environment != owner.environment ||
        responseOwner?.authority != owner.authority ||
        responseOwner?.subject != owner.subject ||
        response.payload['schemaVersion'] != 1) {
      return null;
    }
    return ProfileWallpaperUnlocks({
      for (final row in (response.payload['unlocked'] as List).cast<Map>())
        row['itemId'] as String,
    });
  }

  static WallpaperImageStatus _imageStatus(Object? value) {
    final row = value as Map;
    return WallpaperImageStatus(
      row['state'] as String,
      localPath: row['localPath'] as String?,
      thumbnailPath: switch (row['thumbnailPath']) {
        final String path when path.isNotEmpty => path,
        _ => null,
      },
      error: row['error'] as String?,
      requiredMb: row['requiredMb'] as int?,
      readyForUse: row['readyForUse'] == true,
    );
  }

  Future<WallpaperImageStatus> _readImage(
    String name, String id, {required bool visitor}
  ) async => _imageStatus(await _request(name, {
    'imageId': id, 'audience': visitor ? 'visitor' : 'owner',
  }));

  @override
  Future<WallpaperImageStatus> image(String id, {required bool visitor}) =>
      _readImage('imageStatus', id, visitor: visitor);

  @override
  Future<WallpaperImageStatus> downloadImage(String id, {required bool visitor}) =>
      _readImage('downloadImage', id, visitor: visitor);

  Future<WallpaperImageStatus> prepareUse(String id, BridgeAccountContext owner) async =>
      _imageStatus(await _request(
        'prepareUse', {'imageId': id}, owner, const Duration(minutes: 5),
      ));

  @override
  Future<WallpaperPackStatus> pack(String id) async {
    final row = await _request('packStatus', {'packId': id}) as Map;
    return (
      downloadedBytes: row['downloadedBytes'] as int,
      totalBytes: row['totalBytes'] as int,
      inUse: row['inUse'] == true,
    );
  }

  @override
  Future<Set<String>> queueAutomatic(String pack, List<String> imageIds) async {
    final before = generation;
    final owner = imageIds.every(publicWallpaper) ? null : await _owner();
    if (before != generation) return imageIds.toSet();
    final result = await _request('downloadPack', {
      'packId': pack,
      'reason': 'automatic',
      'imageIds': imageIds,
    }, owner);
    if (result == null) return const <String>{};
    return ((result as Map)['skipped'] as List).cast<String>().toSet();
  }

  @override
  Future<void> downloadPack(String id, {bool newlyUnlocked = false}) async {
    final before = generation;
    final owner = newlyUnlocked ? await _owner() : null;
    if (newlyUnlocked && (owner == null || before != generation)) return;
    await _request('downloadPack', {
      'packId': id, 'reason': newlyUnlocked ? 'newlyUnlocked' : 'manual',
    }, owner);
  }

  @override
  Future<void> deletePack(String id) async {
    await _request('deletePack', {'packId': id});
  }

  @override
  Future<void> retry(String id) async {
    await _request('retry', {'imageId': id});
  }

  static WallpaperSettings _preferences(Object? value) {
    final row = value as Map;
    final lines = row['lines'];
    return (
      saved: (line: row['line'] as String, autoDownloadUnlocked: row['autoDownloadUnlocked'] as bool),
      // Optional (Hong Kong-only builds, 11-28); an older Host or a bad value offers every line.
      lines: lines is List && lines.every((line) => line is String) ? lines.cast<String>().toSet() : null,
    );
  }

  @override
  Future<WallpaperSettings> settings() async => _preferences(await _request('readSettings'));

  @override
  Future<WallpaperSettings> saveSettings(WallpaperPreferences settings) async =>
      _preferences(await _request('saveSettings', {
        'line': settings.line, 'autoDownloadUnlocked': settings.autoDownloadUnlocked,
      }));
}
