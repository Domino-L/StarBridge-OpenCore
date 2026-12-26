import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_credit.dart';
import 'profile_wallpaper_packs.dart';
import 'profile_wallpaper_shop.dart';
import 'profile_wallpaper_groups.dart';
import 'profile_wallpaper_tiles.dart';
import 'profile_wallpaper_transfers.dart';

export 'profile_wallpaper_groups.dart' show orderedProfileWallpaperPacks;
export 'profile_wallpaper_tiles.dart' show WallpaperPickerThumbnail;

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
  final Widget? defaultChoice;
  final ValueChanged<String>? onUse;

  @override
  State<ProfileWallpaperDecoration> createState() =>
      _ProfileWallpaperDecorationState();
}

class _ProfileWallpaperDecorationState
    extends State<ProfileWallpaperDecoration> with WidgetsBindingObserver {
  bool _visible = true;

  static bool _isVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_visible == _isVisible(state)) return;
    _visible = _isVisible(state);
    _poll?.cancel();
    _reloadRetry?.cancel();
    _reloadRetry = null;
    if (_visible && _current) {
      if (_reloadPending) {
        unawaited(_reloadPacks());
      } else {
        unawaited(_refresh());
      }
    }
  }

  List<ProfileWallpaperPack>? _packs;
  ProfileWallpaperUnlocks? _unlocks;
  late final _transfers = WallpaperTransfers(
    port: () => widget.port,
    packs: () => _packs,
    unlocks: () => _unlocks,
    isCurrent: () => _current,
    isRouteCurrent: () => ModalRoute.of(context)?.isCurrent ?? true,
    change: setState,
    refreshPack: _refreshPack,
    onUse: (id) => widget.onUse?.call(id),
  );
  late final _tiles = WallpaperTiles(
    transfers: _transfers,
    currentId: () => widget.currentId,
    selectedId: () => widget.selectedId,
    defaultChoice: () => widget.defaultChoice,
    canUse: () => widget.onUse != null,
  );
  Timer? _poll;
  Timer? _reloadRetry;
  bool _reloadPending = false, _reloading = false;
  int _imageRead = 0;
  StreamSubscription<void>? _changes;
  // Each source fails on its own (user 11-23): a missing manifest still lists
  // the built-in wallpapers, unreadable unlocks still list the packs.
  bool _packsFailed = false, _packsLoading = true;
  bool _packsNotConfigured = false;
  bool _unlocksFailed = false, _unlocksLoading = false;
  late final int _generation;

  WallpaperFilter _filter = WallpaperFilter.owned;
  final _expanded = <String>{};

  bool get _current => mounted && widget.port.generation == _generation;

  @override
  void initState() {
    super.initState();
    _visible = _isVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
    _generation = widget.port.generation;
    ProfileWallpaperRefresh.of(widget.port).addListener(_afterRedeem);
    _changes = widget.port.changes.listen((_) {
      if (!_current && mounted) {
        setState(() {});
      } else if (_current) {
        _imageRead++;
        setState(_transfers.localStatus.clear);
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
    if (!_visible || _packsLoading || _reloading || _reloadRetry != null) return;
    _reloading = true;
    try {
      while (_current && _visible && _reloadPending) {
        _reloadPending = false;
        try {
          final packs = await widget.port.packs();
          if (!_current) return;
          if (_reloadPending) continue;
          setState(() {
            _packs = packs;
            _transfers.reconcile(packs);
            _packsFailed = false;
          });
          unawaited(_refresh());
        } on Object {
          // Keep the list, but retry without requiring another event.
          if (!_current) return;
          _reloadPending = true;
          if (!_visible) return;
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
    if (!_visible || !_current) return;
    await Future.wait([
      for (final pack in _packs ?? const <ProfileWallpaperPack>[])
        _refreshPack(pack.id),
      _refreshImage(),
    ]);
    if (_current && _visible) {
      // A manifest retry starts another refresh: keep a single timer.
      _poll?.cancel();
      _poll = Timer(
        Duration(seconds: !_transfers.hasRequests ? 3 : 1),
        () => unawaited(_refresh()),
      );
    }
  }

  Future<void> _refreshPack(String id) async {
    try {
      final status = await widget.port.pack(id);
      if (!_current) return;
      setState(() => _transfers.statusByPack[id] = status);
      await _transfers.checkTransfer(id);
    } on Object {
      // Pack may be withdrawn between manifest and status reads.
    }
  }

  Future<void> _refreshImage() async {
    final read = ++_imageRead;
    try {
      final ids = {widget.selectedId, widget.currentId}..remove('none');
      if (ids.isEmpty) return;
      final statuses = await Future.wait([
        for (final id in ids) widget.port.image(id, visitor: false),
      ]);
      if (_current && read == _imageRead) {
        setState(() {
          _transfers.localStatus.addAll(Map.fromIterables(ids, statuses));
        });
      }
    } on Object {
      // A failed status read does not mean a failed download.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ProfileWallpaperRefresh.of(widget.port).removeListener(_afterRedeem);
    _poll?.cancel();
    _reloadRetry?.cancel();
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final packs = _packs;
    if (!_current) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
            child: WallpaperShopBuilder(
              builder: (context, offers) => WallpaperGroups(
                tiles: _tiles,
                filter: _filter,
                onFilter: (value) => setState(() => _filter = value),
                expandedKeys: _expanded,
                onToggle: (key) => setState(() {
                  if (!_expanded.remove(key)) _expanded.add(key);
                }),
                unlockNotice: _unlocksFailed
                    ? _sourceNotice(
                        context,
                        keyName: 'profile-wallpaper-unlocks-unavailable',
                        message: 'profile.wallpaper.unlocksUnavailable',
                        busy: _unlocksLoading,
                        onRetry: () => unawaited(_readUnlocks()),
                      )
                    : null,
              ).build(context, packs, offers),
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
            PersonalProfileWallpaperCatalog.resolve(id).hasImage ||
            _transfers.localStatus[id]?.readyForUse != true ||
            _transfers.localStatus[id]?.state == 'withdrawn' ||
            _transfers.localStatus[id]?.localPath?.isNotEmpty != true,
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
    return KeyedSubtree(
      key: Key('profile-wallpaper-local-$id'),
      child: _tiles.choice(context, id, width: 154, locked: false),
    );
  }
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
    builder: wallpaperDialogBuilder(context, (context) {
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
    }),
  );
}
