import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/localization/profile_wallpaper_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'profile_wallpaper_packs.dart';
import 'personal_profile_wallpaper_catalog.dart';

/// One transfer session per panel. Read live values after asynchronous calls.
final class WallpaperTransfers {
  WallpaperTransfers({
    required this.port,
    required this.packs,
    required this.unlocks,
    required this.isCurrent,
    required this.isRouteCurrent,
    required this.change,
    required this.refreshPack,
    required this.onUse,
  });

  final ProfileWallpaperPacks Function() port;
  final List<ProfileWallpaperPack>? Function() packs;
  final ProfileWallpaperUnlocks? Function() unlocks;
  final bool Function() isCurrent, isRouteCurrent;
  final ValueChanged<VoidCallback> change;
  final Future<void> Function(String) refreshPack;
  final ValueChanged<String> onUse;

  final pending = <String>{};
  final statusByPack = <String, WallpaperPackStatus>{};
  final localStatus = <String, WallpaperImageStatus>{};
  final _requests = <String, String>{};
  final _failures = <String, WallpaperImageStatus>{};
  final _checking = <String>{};
  String? _wanted;

  String? get wanted => _wanted;
  bool get hasRequests => _requests.isNotEmpty || _wanted != null;

  void reconcile(List<ProfileWallpaperPack> packs) {
    if (!packs.any((p) => p.imageIds.contains(_wanted))) _wanted = null;
    _requests.removeWhere(
      (key, id) => !packs.any((p) => p.id == key && p.imageIds.contains(id)),
    );
  }

  ProfileWallpaperPack packForImage(String id) =>
      packs()!.firstWhere((p) => p.imageIds.contains(id));

  bool running(ProfileWallpaperPack pack) =>
      _requests.containsKey(pack.id) ||
      pack.imageIds.any((id) => localStatus[id]?.state == 'downloading');

  bool _failed(WallpaperImageStatus? status) =>
      status?.state == 'failed' || status?.error != null;

  WallpaperImageStatus? packFailure(ProfileWallpaperPack pack) {
    for (final id in pack.imageIds) {
      if (_failures[id] case final failure?) return failure;
    }
    for (final id in pack.imageIds) {
      if (_failed(localStatus[id])) return localStatus[id];
    }
    return null;
  }

  bool packBusy(ProfileWallpaperPack pack) =>
      _requests.containsKey(pack.id) ||
      (running(pack) && !pack.imageIds.any(_failures.containsKey));

  double progress(Iterable<ProfileWallpaperPack> packs) {
    var total = 0, downloaded = 0;
    for (final pack in packs) {
      final status = statusByPack[pack.id];
      if (status == null || status.totalBytes <= 0) continue;
      total += status.totalBytes;
      downloaded += status.downloadedBytes.clamp(0, status.totalBytes);
    }
    return total == 0 ? 0 : downloaded / total;
  }

  Widget? groupStatus(
    BuildContext context,
    List<String> ids,
    String key,
    Set<ProfileWallpaperPack> packs,
  ) {
    final strings = AppStrings.of(context);
    final failed = packs.where((pack) => packFailure(pack) != null).toList();
    if (failed.isEmpty) {
      if (!packs.any(packBusy)) return null;
      final percent = (progress(packs) * 100).floor();
      return Text(
        "${strings.text('profile.wallpaper.groupDownloading')} · $percent%",
      );
    }
    final reason = reasonFor(strings, packFailure(failed.first)!);
    return Wrap(
      spacing: context.tokens.space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text("${strings.text('profile.wallpaper.groupFailed')} · $reason"),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.secondary,
          controlKey: Key('wallpaper-group-retry-$key'),
          onActivate: (_) async {
            for (final pack in failed) {
              if (!isCurrent() || packFailure(pack) == null) continue;
              final members = ids.where(pack.imageIds.contains);
              final target = members.where((id) => id == _wanted).firstOrNull;
              await choose(pack, target ?? members.first, retryGroup: true);
            }
          },
          child: Text(strings.text('profile.wallpaper.retry')),
        ),
      ],
    );
  }

  void observe(String id, WallpaperImageStatus status) {
    if (!isCurrent() || localStatus[id] == status) return;
    change(() => localStatus[id] = status);
  }

  void use(String id) {
    _wanted = null;
    onUse(id);
  }

  Future<void> choose(
    ProfileWallpaperPack pack,
    String id, {
    bool retryGroup = false,
  }) async {
    final key = pack.id;
    if (!isCurrent() || !canSelectProfileWallpaper(id, unlocks())) return;
    if (!retryGroup) {
      if (localStatus[id]?.readyForUse == true ||
          PersonalProfileWallpaperCatalog.resolve(id).hasImage) {
        use(id);
        return;
      }
      change(() => _wanted = id);
      if (packFailure(pack) != null ||
          packBusy(pack) ||
          pending.contains(key)) {
        return;
      }
    } else if (pending.contains(key)) {
      return;
    }
    change(() {
      _requests[key] = id;
      pending.add(key);
      for (final member in pack.imageIds) {
        _failures.remove(member);
      }
    });
    try {
      // A queued Host job with an error stays stopped until explicitly reset.
      for (final member in pack.imageIds) {
        if (_failed(localStatus[member])) {
          await port().retry(member);
          if (!isCurrent() || _requests[key] != id) return;
        }
      }
      await port().downloadPack(key);
    } on Object {
      if (isCurrent()) {
        change(() {
          _requests.remove(key);
          _failures[id] = const WallpaperImageStatus(
            'failed',
            error: 'command',
          );
        });
      }
      return;
    } finally {
      if (isCurrent()) change(() => pending.remove(key));
    }
    if (isCurrent()) await refreshPack(key);
  }

  // downloadPack acknowledges queueing only. Read the members of active
  // packs so failure of a different image never leaves the target spinning.
  Future<void> checkTransfer(String key) async {
    final pack = packs()?.where((p) => p.id == key).firstOrNull;
    if (pack == null ||
        (!running(pack) &&
            (!pack.imageIds.contains(_wanted) || packFailure(pack) != null)) ||
        pending.contains(key) ||
        !_checking.add(key)) {
      return;
    }
    final target = _requests[key];
    try {
      final states = await Future.wait([
        for (final id in pack.imageIds) port().image(id, visitor: false),
      ]);
      if (!isCurrent() ||
          !packs()!.contains(pack) ||
          _requests[key] != target) {
        return;
      }
      final failure = states.where(_failed).firstOrNull;
      final done = states.every((s) => s.readyForUse);
      change(() {
        localStatus.addAll(Map.fromIterables(pack.imageIds, states));
        if (target == null) return;
        if (failure != null || done) _requests.remove(key);
        if (failure != null) _failures[target] = failure;
      });
      final selected = _wanted;
      if (selected != null &&
          pack.imageIds.contains(selected) &&
          localStatus[selected]?.readyForUse == true &&
          canSelectProfileWallpaper(selected, unlocks()) &&
          isRouteCurrent()) {
        use(selected);
      }
    } on Object {
      // A transient status read failure is retried by the existing poll.
    } finally {
      _checking.remove(key);
    }
  }

  String reasonFor(AppStrings strings, WallpaperImageStatus failure) {
    final key = switch (failure.error) {
      'wallpaper.network' => 'profile.wallpaper.networkError',
      'wallpaper.storage' => 'profile.wallpaper.storageError',
      'command' => 'profile.wallpaper.operationFailed',
      _ =>
        profileWallpaperFailureKey(
              failure.requiredMb != null
                  ? 'wallpaper.disk_full'
                  : failure.error,
            ) ??
            'profile.wallpaper.failed',
    };
    return strings.text(key).replaceAll('{mb}', '${failure.requiredMb ?? 1}');
  }
}
