import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/localization/profile_wallpaper_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_credit.dart';
import 'profile_wallpaper_packs.dart';
import 'profile_wallpaper_requirements.dart';

class ProfileWallpaperDecoration extends StatefulWidget {
  const ProfileWallpaperDecoration({
    required this.port,
    required this.currentId,
    required this.selectedId,
    required this.legacy,
    this.defaultChoice,
    this.onUse,
    super.key,
  });

  final ProfileWallpaperPacks port;
  final String currentId, selectedId;
  final Widget legacy;
  // The built-in grid's default tile, shown above the pack list.
  final Widget? defaultChoice;
  final ValueChanged<String>? onUse;

  @override
  State<ProfileWallpaperDecoration> createState() =>
      _ProfileWallpaperDecorationState();
}

class _ProfileWallpaperDecorationState
    extends State<ProfileWallpaperDecoration> {
  List<ProfileWallpaperPack>? _packs;
  ProfileWallpaperUnlocks? _unlocks;
  WallpaperImageStatus? _currentStatus;
  final _pending = <String>{};
  final _requestedPacks = <String>{};
  final _status = <String, WallpaperPackStatus>{};
  final _errors = <String, String>{};
  Timer? _poll;
  Timer? _reloadRetry;
  bool _reloadPending = false, _reloading = false;
  int _imageRead = 0;
  final _localStatus = <String, WallpaperImageStatus>{};
  StreamSubscription<void>? _changes;
  // Each source fails on its own (user 11-23): a missing manifest still lists
  // the built-in wallpapers, unreadable unlocks still list the packs.
  bool _packsFailed = false, _packsLoading = true, _storageOnly = false;
  bool _packsNotConfigured = false;
  bool _unlocksFailed = false, _unlocksLoading = false;
  late final int _generation;

  bool get _current => mounted && widget.port.generation == _generation;

  @override
  void initState() {
    super.initState();
    _generation = widget.port.generation;
    ProfileWallpaperRefresh.of(widget.port).addListener(_afterRedeem);
    _changes = widget.port.changes.listen((_) {
      if (!_current && mounted) {
        setState(() {});
      } else if (_current) {
        _imageRead++;
        setState(_localStatus.clear);
        unawaited(_readUnlocks());
        unawaited(_reloadPacks());
      }
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final packs = await widget.port.packs();
      if (!_current) return;
      setState(() {
        _packs = packs;
        _packsFailed = false;
        _packsNotConfigured = false;
        _packsLoading = false;
      });
      if (_reloadPending) unawaited(_reloadPacks());
      await Future.wait([_readUnlocks(), _refresh()]);
    } on ProfileWallpaperPacksNotConfigured {
      // A preview build has no download sites: list the built-ins and say
      // the packs come with the full release, with no retry (user 11-24).
      if (!_current) return;
      setState(() {
        _packs = const [];
        _packsFailed = false;
        _packsNotConfigured = true;
        _packsLoading = false;
      });
      await Future.wait([_readUnlocks(), _refresh()]);
    } on Object {
      if (_current) {
        setState(() {
          _packsFailed = true;
          _packsLoading = false;
        });
        await _refresh();
      }
    } finally {
      if (_current && _reloadPending) unawaited(_reloadPacks());
    }
  }

  /// Serialize reads, including changes received during the first load.
  Future<void> _reloadPacks() async {
    if (!_current || _packsNotConfigured) return;
    _reloadPending = true;
    if (_packsLoading || _reloading || _reloadRetry != null) return;
    _reloading = true;
    try {
      while (_current && _reloadPending) {
        _reloadPending = false;
        try {
          final packs = await widget.port.packs();
          if (!_current) return;
          if (_reloadPending) continue;
          setState(() {
            _packs = packs;
            _packsFailed = false;
          });
          unawaited(_refresh());
        } on Object {
          // Keep the list, but retry without requiring another event.
          _reloadRetry = Timer(const Duration(seconds: 3), () {
            _reloadRetry = null;
            if (_current) unawaited(_reloadPacks());
          });
          return;
        }
      }
    } finally {
      _reloading = false;
    }
  }

  void _retryPacks() {
    if (!_current || _packsLoading || _reloading) return;
    _reloadRetry?.cancel();
    _reloadRetry = null;
    setState(() => _packsLoading = true);
    unawaited(_load());
  }

  void _afterRedeem() {
    if (_current) unawaited(_readUnlocks());
  }

  int _unlockRevision = 0;
  Future<void> _readUnlocks() async {
    final revision = ++_unlockRevision;
    if (_current) setState(() => _unlocksLoading = true);
    try {
      final unlocks = await widget.port.unlocks();
      if (_current && revision == _unlockRevision) {
        setState(() {
          _unlocks = unlocks;
          _unlocksFailed = false;
        });
      }
    } on Object {
      // Keep the chooser available for catalog-confirmed free wallpapers;
      // only the unlock line shows the failure and its own retry.
      if (_current && revision == _unlockRevision) {
        setState(() => _unlocksFailed = true);
      }
    } finally {
      if (_current && revision == _unlockRevision) {
        setState(() => _unlocksLoading = false);
      }
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      for (final pack in _packs ?? const <ProfileWallpaperPack>[])
        _refreshPack(pack.id),
      _refreshImage(),
    ]);
    if (_current) {
      // A manifest retry starts another refresh: keep a single timer.
      _poll?.cancel();
      _poll = Timer(const Duration(seconds: 3), () => unawaited(_refresh()));
    }
  }

  Future<void> _refreshPack(String id) async {
    try {
      final status = await widget.port.pack(id);
      if (_current) setState(() => _status[id] = status);
    } on Object {
      // Pack may be withdrawn between manifest and status reads.
    }
  }

  Future<void> _refreshImage() async {
    final read = ++_imageRead;
    try {
      final ids = {
        widget.selectedId,
        widget.currentId,
        for (final pack in _packs ?? const <ProfileWallpaperPack>[])
          if (_requestedPacks.contains(pack.id) && pack.imageIds.isNotEmpty)
            pack.imageIds.first,
      }..remove('none');
      if (ids.isEmpty) return;
      final statuses = await Future.wait([
        for (final id in ids) widget.port.image(id, visitor: false),
      ]);
      if (_current && read == _imageRead) {
        final index = statuses.indexWhere(
          (status) => status.error != null || status.requiredMb != null,
        );
        setState(() {
          _localStatus.addAll(Map.fromIterables(ids, statuses));
          _currentStatus = index < 0 ? null : statuses[index];
          _failedImageId = index < 0 ? null : ids.elementAt(index);
        });
      }
    } on Object {
      // A failed status read does not mean a failed download.
    }
  }

  String? _failedImageId;

  Future<void> _command(String id, Future<void> Function() action) async {
    if (!_current || !_pending.add(id)) return;
    setState(() => _errors.remove(id));
    try {
      await action();
      if (id == _failedImageId) {
        await _refreshImage();
      } else {
        await _refreshPack(id);
      }
    } on Object {
      if (_current) {
        setState(() => _errors[id] = 'profile.wallpaper.operationFailed');
      }
    } finally {
      if (_current) setState(() => _pending.remove(id));
    }
  }

  @override
  void dispose() {
    ProfileWallpaperRefresh.of(widget.port).removeListener(_afterRedeem);
    _poll?.cancel();
    _reloadRetry?.cancel();
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final packs = _packs;
    final status = _currentStatus;
    final failure = profileWallpaperFailureKey(
      status?.requiredMb != null ? 'wallpaper.disk_full' : status?.error,
    );
    final failureId = _failedImageId;
    if (!_current) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (failure != null && failureId != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (failure != 'profile.wallpaper.failed')
                Text(
                  strings
                      .text(failure)
                      .replaceAll('{mb}', '${status?.requiredMb ?? 1}'),
                ),
              if (failure == 'profile.wallpaper.diskFull')
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: packs?.isNotEmpty == true
                      ? (_) => setState(() => _storageOnly = !_storageOnly)
                      : null,
                  child: Text(strings.text('profile.wallpaper.clear')),
                )
              else
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  onActivate: _pending.contains(failureId)
                      ? null
                      : (_) => _command(
                          failureId,
                          () => widget.port.retry(failureId),
                        ),
                  child: Text(
                    strings.text(
                      failure == 'profile.wallpaper.failed'
                          ? failure
                          : 'profile.wallpaper.retry',
                    ),
                  ),
                ),
              if (_errors[failureId] case final error?)
                Text(strings.text(error)),
            ],
          ),
        if (packs == null && !_packsFailed)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (packs == null || packs.isEmpty) ...[
          // No verified manifest, or it could not be read: the built-in
          // wallpapers and the one already on this PC stay selectable.
          if (_packsNotConfigured)
            _sourceNotice(
              context,
              keyName: 'profile-wallpaper-packs-coming',
              message: 'profile.wallpaper.packsComing',
              busy: false,
            )
          else
            _sourceNotice(
              context,
              keyName: 'profile-wallpaper-packs-unavailable',
              message: 'profile.wallpaper.packsUnavailable',
              busy: _packsLoading,
              onRetry: _retryPacks,
            ),
          _localChoices(context),
          Expanded(child: widget.legacy),
        ] else
          Expanded(
            child: ListView(
              key: const Key('profile-wallpaper-pack-list'),
              children: [
                if (_unlocksFailed)
                  _sourceNotice(
                    context,
                    keyName: 'profile-wallpaper-unlocks-unavailable',
                    message: 'profile.wallpaper.unlocksUnavailable',
                    busy: _unlocksLoading,
                    onRetry: () => unawaited(_readUnlocks()),
                  ),
                ?widget.defaultChoice,
                if (_storageOnly)
                  StarBridgeActionButton(
                    kind: StarBridgeActionKind.secondary,
                    onActivate: (_) => setState(() => _storageOnly = false),
                    child: Text(strings.text('profile.wallpaper.allPacks')),
                  ),
                for (final pack in orderedProfileWallpaperPacks(
                  packs,
                  _unlocks,
                ))
                  if (!_storageOnly ||
                      (_status[pack.id]?.downloadedBytes ?? 0) > 0)
                    _packCard(context, pack),
              ],
            ),
          ),
        // D604: the ownership line stays at the bottom of both picker dialogs,
        // with or without a pack list.
        const Divider(),
        const ProfileWallpaperOwnershipLine(),
      ],
    );
  }

  Widget _sourceNotice(
    BuildContext context, {
    required String keyName,
    required String message,
    required bool busy,
    VoidCallback? onRetry,
  }) {
    final strings = AppStrings.of(context);
    return Wrap(
      key: Key(keyName),
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        Text(strings.text(message)),
        if (onRetry != null)
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            controlKey: Key('$keyName-retry'),
            onActivate: busy ? null : (_) => onRetry(),
            child: Text(strings.text('profile.wallpaper.retry')),
          ),
      ],
    );
  }

  /// Only Host-confirmed usable originals belong in the local list.
  Widget _localChoices(BuildContext context) {
    final strings = AppStrings.of(context);
    final ids = {widget.currentId, widget.selectedId}
      ..removeWhere(
        (id) =>
            id == PersonalProfileWallpaperCatalog.noneId ||
            PersonalProfileWallpaperCatalog.contains(id) ||
            _localStatus[id]?.readyForUse != true ||
            _localStatus[id]?.state == 'withdrawn' ||
            _localStatus[id]?.localPath?.isNotEmpty != true,
      );
    if (ids.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('profile-wallpaper-local-choices'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          Text(
            strings.text('profile.wallpaper.onThisPc'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final id in ids) _localChoice(context, id),
        ],
      ),
    );
  }

  Widget _localChoice(BuildContext context, String id) {
    final strings = AppStrings.of(context);
    final preset = PersonalProfileWallpaperCatalog.resolve(id);
    return SizedBox(
      key: Key('profile-wallpaper-local-$id'),
      width: 154,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: WallpaperPickerThumbnail(
              id: id,
              port: widget.port,
              selected: id == widget.selectedId,
            ),
          ),
          Text(preset.hasImage ? preset.displayNumber : id),
          if (id == widget.currentId)
            Text(strings.text('profile.wallpaper.inUse'))
          else ...[
            Text(strings.text('profile.wallpaper.selected')),
            if (widget.onUse != null)
              StarBridgeActionButton(
                kind: StarBridgeActionKind.secondary,
                controlKey: Key('profile-wallpaper-target-$id'),
                onActivate: (_) => widget.onUse!(id),
                child: Text(strings.text('profile.wallpaper.use')),
              ),
          ],
        ],
      ),
    );
  }

  Widget _packCard(BuildContext context, ProfileWallpaperPack pack) {
    final strings = AppStrings.of(context);
    final available = <String>[], locked = <String>[];
    for (final id in pack.imageIds) {
      (canSelectProfileWallpaper(id, _unlocks) ? available : locked).add(id);
    }
    final status = _status[pack.id];
    final inUse =
        status?.inUse == true || pack.imageIds.contains(widget.currentId);
    final pending = _pending.contains(pack.id);
    final bytes = status?.downloadedBytes ?? 0;
    final unlockedToDownload =
        status != null &&
        bytes < status.totalBytes &&
        pack.imageIds.any((id) => _unlocks?.imageIds.contains(id) == true);
    String mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);
    return Card(
      key: Key('profile-wallpaper-pack-${pack.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              wallpaperPackName(strings, pack),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                if (status != null)
                  Text(
                    '${strings.text('profile.wallpaper.downloaded')} ${mb(bytes)} / ${mb(status.totalBytes)} MB',
                  ),
                if (inUse) Text(strings.text('profile.wallpaper.inUse')),
                if (unlockedToDownload)
                  Text(
                    strings.text('profile.wallpaper.unlockedDownload'),
                    key: Key('profile-wallpaper-unlocked-download-${pack.id}'),
                  ),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  controlKey: Key('profile-wallpaper-download-${pack.id}'),
                  onActivate:
                      pending || status == null || bytes >= status.totalBytes
                      ? null
                      : (_) => _command(pack.id, () async {
                          await widget.port.downloadPack(pack.id);
                          _requestedPacks.add(pack.id);
                          await _refreshImage();
                        }),
                  child: Text(strings.text('profile.wallpaper.download')),
                ),
                StarBridgeActionButton(
                  kind: StarBridgeActionKind.secondary,
                  controlKey: Key('profile-wallpaper-delete-${pack.id}'),
                  onActivate: pending || inUse || bytes == 0
                      ? null
                      : (_) => _command(
                          pack.id,
                          () => widget.port.deletePack(pack.id),
                        ),
                  child: Text(strings.text('profile.wallpaper.delete')),
                ),
                if (_errors[pack.id] case final error?)
                  Text(strings.text(error)),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final id in available)
                  _choice(context, pack.id, id, locked: false),
                for (final id in locked)
                  _choice(context, pack.id, id, locked: true),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _choice(
    BuildContext context,
    String packId,
    String id, {
    required bool locked,
  }) {
    final strings = AppStrings.of(context);
    final preset = PersonalProfileWallpaperCatalog.resolve(id);
    final description = wallpaperRequirement(strings, packId);
    return SizedBox(
      key: Key('profile-wallpaper-choice-$id'),
      width: 154,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Opacity(
            opacity: locked ? 0.45 : 1,
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: WallpaperPickerThumbnail(
                id: id,
                port: widget.port,
                selected: id == widget.selectedId,
              ),
            ),
          ),
          Text(preset.hasImage ? preset.displayNumber : id),
          if (id == widget.selectedId && id != widget.currentId)
            Text(strings.text('profile.wallpaper.selected')),
          if (locked)
            Text(description, style: Theme.of(context).textTheme.bodySmall)
          else if (id == widget.currentId)
            Text(strings.text('profile.wallpaper.inUse'))
          else if (widget.onUse != null)
            StarBridgeActionButton(
              kind: StarBridgeActionKind.secondary,
              controlKey: Key('profile-wallpaper-target-$id'),
              onActivate: (_) => widget.onUse!(id),
              child: Text(strings.text('profile.wallpaper.use')),
            ),
        ],
      ),
    );
  }
}

List<ProfileWallpaperPack> orderedProfileWallpaperPacks(
  List<ProfileWallpaperPack> packs,
  ProfileWallpaperUnlocks? unlocks,
) {
  bool selectable(ProfileWallpaperPack pack) =>
      pack.imageIds.any((id) => canSelectProfileWallpaper(id, unlocks));
  return [
    ...packs.where(selectable),
    ...packs.where((pack) => !selectable(pack)),
  ];
}

Future<void> openProfileWallpaperManagement(
  BuildContext context,
  ProfileWallpaperPacks port, {
  required String currentId,
  ValueChanged<StarBridgeDialogRoute<void>>? onRouteCreated,
}) async {
  await showStarBridgeDialog<void>(
    context,
    onRouteCreated: onRouteCreated,
    builder: (context) {
      final strings = AppStrings.of(context);
      return Dialog(
        child: SizedBox(
          width: 840,
          height: 680,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strings.text('profile.wallpaper.decorations'),
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                    StarBridgeActionButton(
                      kind: StarBridgeActionKind.secondary,
                      onActivate: (_) => dismissStarBridgeDialog(context),
                      child: Text(strings.text('common.cancel')),
                    ),
                  ],
                ),
                Expanded(
                  child: ProfileWallpaperDecoration(
                    port: port,
                    currentId: currentId,
                    selectedId: currentId,
                    legacy: const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class WallpaperPickerThumbnail extends StatelessWidget {
  const WallpaperPickerThumbnail({
    this.visitor = false,
    required this.id,
    this.port,
    this.selected,
    super.key,
  });

  final String id;
  final ProfileWallpaperPacks? port;
  final bool visitor;
  // Null when the thumbnail is outside the picker.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final bundled = PersonalProfileWallpaperCatalog.resolve(id).assetPath;
    final placeholder = ColoredBox(color: context.tokens.surfaces.raised.fill);
    if (bundled != null) {
      return Image.asset(
        bundled,
        cacheWidth: 640,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    final reader = port ?? ProfileWallpaperScope.of(context);
    if (reader == null || !reader.available) return placeholder;
    return _VerifiedPickerThumbnail(
      key: ValueKey((id, reader, reader.generation, visitor)),
      visitor: visitor,
      id: id,
      port: reader,
      selected: selected,
      placeholder: placeholder,
    );
  }
}

class _VerifiedPickerThumbnail extends StatefulWidget {
  const _VerifiedPickerThumbnail({
    required this.visitor,
    required this.id,
    required this.port,
    required this.selected,
    required this.placeholder,
    super.key,
  });

  final String id;
  final ProfileWallpaperPacks port;
  final bool? selected;
  final Widget placeholder;
  final bool visitor;

  @override
  State<_VerifiedPickerThumbnail> createState() =>
      _VerifiedPickerThumbnailState();
}

class _VerifiedPickerThumbnailState extends State<_VerifiedPickerThumbnail> {
  Future<WallpaperImageStatus>? _status;
  late final StreamSubscription<void> _changes;

  @override
  void initState() {
    super.initState();
    _readStatus();
    _changes = widget.port.changes.listen((_) {
      if (mounted) setState(_readStatus);
    });
  }

  void _readStatus() {
    final port = widget.port;
    _status = port.available
        ? port.image(widget.id, visitor: widget.visitor)
        : null;
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<WallpaperImageStatus>(
    future: _status,
    builder: (context, snapshot) {
      // Retain the verified result during re-reads; withdrawal clears it.
      final path = snapshot.data?.verifiedThumbnailPath;
      return path == null
          ? widget.placeholder
          : Image.file(
              File(path),
              cacheWidth: 640,
              fit: BoxFit.cover,
              frameBuilder: (_, child, frame, _) {
                final selected = widget.selected;
                return frame == null || selected == null
                    ? child
                    : ProfileWallpaperCreditThumbnail(
                        id: widget.id,
                        selected: selected,
                        child: child,
                      );
              },
              errorBuilder: (_, _, _) => widget.placeholder,
            );
    },
  );
}
