import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../personal_profile/profile_wallpaper_packs.dart';
import 'v2/settings_layout.dart';

class WallpaperStorageRow extends StatefulWidget {
  const WallpaperStorageRow({required this.port, super.key});
  final ProfileWallpaperPacks port;
  @override
  State<WallpaperStorageRow> createState() => _WallpaperStorageRowState();
}

class _WallpaperStorageRowState extends State<WallpaperStorageRow> {
  int? _bytes;
  bool _busy = false, _failed = false, _canClear = false;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    _changes = widget.port.changes.listen((_) => _load());
    unawaited(_load());
  }

  @override
  void didUpdateWidget(WallpaperStorageRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.port, widget.port)) {
      unawaited(_changes?.cancel());
      _busy = false;
      _listen();
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    super.dispose();
  }

  Future<void> _load({bool clear = false}) async {
    if (_busy) return;
    final port = widget.port;
    final generation = port.generation;
    bool current() =>
        mounted &&
        identical(port, widget.port) &&
        generation == port.generation;
    setState(() => _busy = true);
    var bytes = 0, canClear = false, failed = false;
    try {
      for (final pack in await port.packs()) {
        if (!current()) return;
        var status = await port.pack(pack.id);
        if (!current()) return;
        if (clear && status.downloadedBytes > 0 && !status.inUse) {
          // The Host checks the live pin again under its deletion lock.
          try {
            await port.deletePack(pack.id);
          } on Object {
            failed = true;
          }
          if (!current()) return;
          status = await port.pack(pack.id);
        }
        bytes += status.downloadedBytes;
        canClear |= status.downloadedBytes > 0 && !status.inUse;
      }
    } on Object {
      failed = true;
    } finally {
      if (current()) {
        setState(() {
          _bytes = failed ? null : bytes;
          _canClear = canClear;
          _failed = failed;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    String text(String id) => strings.text('profile.wallpaper.$id');
    final size = _bytes == null
        ? '…'
        : '${(_bytes! / 1048576).toStringAsFixed(1)} MiB';
    return SettingsRow(
      id: 'wallpaper-storage',
      title: text('storage'),
      hint: _failed ? text('operationFailed') : '$size · ${text('keep')}',
      trailing: StarBridgeActionButton(
        controlKey: const Key('wallpaper-storage-clear'),
        onActivate: _busy || (!_failed && !_canClear)
            ? null
            : (_) => _load(clear: !_failed),
        child: Text(text(_failed ? 'retry' : 'clearCache')),
      ),
    );
  }
}
