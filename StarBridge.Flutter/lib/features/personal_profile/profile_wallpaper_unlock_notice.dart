import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import 'profile_wallpaper_decoration.dart';
import 'profile_wallpaper_packs.dart';
import 'profile_wallpaper_requirements.dart';

class ProfileWallpaperUnlockNotice extends StatefulWidget {
  const ProfileWallpaperUnlockNotice({
    required this.child,
    required this.currentWallpaper,
    super.key,
  });

  final Widget child;
  final ValueGetter<String> currentWallpaper;

  @override
  State<ProfileWallpaperUnlockNotice> createState() =>
      _ProfileWallpaperUnlockNoticeState();
}

class _ProfileWallpaperUnlockNoticeState
    extends State<ProfileWallpaperUnlockNotice> {
  ProfileWallpaperPacks? _port;
  StreamSubscription<void>? _changes;
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _notice;
  final _requested = <String>{};
  Set<String>? _known;
  int? _generation;
  bool _reading = false, _pending = false;
  StarBridgeDialogRoute<void>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final port = ProfileWallpaperScope.of(context);
    if (identical(_port, port)) return;
    unawaited(_changes?.cancel());
    _port = port;
    _generation = null;
    _known = null;
    _changes = port?.changes.listen((_) => _refresh());
    _refresh();
  }

  void _refresh() {
    final port = _port;
    if (port == null) return;
    if (_generation != port.generation) {
      _requested.clear();
      _known = null;
      _generation = port.generation;
      _notice?.close();
      _notice = null;
      if (_route case final route?) {
        retireStarBridgeDialog(route, includeClosing: true);
      }
      _route = null;
    }
    if (!port.available) return;
    if (_reading) {
      _pending = true;
    } else {
      unawaited(_read(port, port.generation));
    }
  }

  Future<void> _read(ProfileWallpaperPacks port, int generation) async {
    _reading = true;
    bool current() =>
        mounted && identical(_port, port) && port.generation == generation;
    try {
      final packs = await port.packs();
      if (!current()) return;
      ProfileWallpaperUnlocks? unlocks;
      try {
        unlocks = await port.unlocks();
      } on Object {
        // Public images remain eligible without an account response.
      }
      if (!current()) return;
      final eligible = {
        ...?unlocks?.imageIds,
        for (final pack in packs) ...pack.imageIds.where(publicWallpaper),
      };
      try {
        await queueAutomaticWallpapers(
          port, generation, packs, eligible, _requested,
        );
      } on Object {
        // A settings or queue failure must not suppress unlock notices.
      }
      if (!current() || unlocks == null) return;
      final previous = _known;
      _known = unlocks.imageIds;
      if (previous == null) return;
      final added = unlocks.imageIds.difference(previous);
      if (added.isEmpty) return;
      final unlocked = packs
          .where((pack) => pack.imageIds.any(added.contains))
          .toList();
      if (unlocked.isEmpty) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (current() && (ModalRoute.of(context)?.isCurrent ?? true)) {
          _show(port, unlocked);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    } on Object {
      // The next confirmed change can refresh the baseline.
    } finally {
      _reading = false;
      if (_pending && mounted) {
        _pending = false;
        _refresh();
      }
    }
  }

  void _show(ProfileWallpaperPacks port, List<ProfileWallpaperPack> unlocked) {
    final strings = AppStrings.of(context);
    final names = unlocked
        .map((pack) => wallpaperPackName(strings, pack))
        .join(', ');
    final generation = port.generation;
    _notice?.close();
    _notice = showStarBridgeSnackBar(
      context,
      SnackBar(
        content: Text(
          strings
              .text('profile.wallpaper.unlocked')
              .replaceAll('{packs}', names),
        ),
        action: SnackBarAction(
          label: strings.text('profile.wallpaper.decorations'),
          onPressed: () {
            if (mounted &&
                identical(_port, port) &&
                port.generation == generation &&
                (ModalRoute.of(context)?.isCurrent ?? true)) {
              unawaited(
                openProfileWallpaperManagement(
                  context,
                  port,
                  currentId: widget.currentWallpaper(),
                  onRouteCreated: (route) => _route = route,
                ),
              );
            }
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
