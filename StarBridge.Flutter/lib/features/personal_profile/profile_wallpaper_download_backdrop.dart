import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_wallpaper_backdrop.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_packs.dart';

// D60: the stand-in is the bundled page default (sc-4k-exterior-3).
final _defaultAsset = PersonalProfileWallpaperCatalog.resolve(
  PersonalProfileWallpaperCatalog.pageDefaultId,
).assetPath!;

class DownloadableProfileBackdrop extends StatefulWidget {
  const DownloadableProfileBackdrop({
    required this.id,
    required this.visitor,
    this.quiet = false,
    this.lookup,
    this.onFallback,
    this.onCredit,
    super.key,
  });

  final String id;
  final bool visitor, quiet;

  /// Display-only source supplied by the menu for the open owner's profile.
  final WallpaperImageLookup? lookup;

  /// Told whether the default stand-in is drawn, so the page shows its notice.
  final ValueChanged<bool>? onFallback;

  /// Reports whether a verified picture draws a frame for the page credit.
  final ValueChanged<bool>? onCredit;

  @override
  State<DownloadableProfileBackdrop> createState() =>
      _DownloadableProfileBackdropState();
}

class _DownloadableProfileBackdropState
    extends State<DownloadableProfileBackdrop> with WidgetsBindingObserver {
  bool _visible = true;

  static bool _isVisible(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_visible == _isVisible(state)) return;
    _visible = _isVisible(state);
    _timer?.cancel();
    _read++;
    if (_visible &&
        widget.id != PersonalProfileWallpaperCatalog.noneId &&
        (widget.lookup != null || _available)) {
      unawaited(_readStatus(_read, first: _status == null));
    }
  }

  @override
  void initState() {
    super.initState();
    _visible = _isVisible(WidgetsBinding.instance.lifecycleState);
    WidgetsBinding.instance.addObserver(this);
  }

  ProfileWallpaperPacks? _port;
  WallpaperImageStatus? _status;
  final _failedPaths = <String>{};
  Timer? _timer;
  StreamSubscription<void>? _changes;
  int _read = 0;
  int? _generation;
  bool _readFailed = false;
  bool _fade = false, _available = false;
  bool? _reportedFallback;
  bool? _reportedCredit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final port = ProfileWallpaperScope.of(context);
    final portChanged = !identical(_port, port);
    if (portChanged) {
      unawaited(_changes?.cancel());
      _port = port;
      _changes = port?.changes.listen((_) {
        if (!mounted || !identical(_port, port)) return;
        if (_generation != port.generation || _available != port.available) {
          setState(_reset);
        } else if (widget.id != PersonalProfileWallpaperCatalog.noneId &&
            (widget.lookup != null || _available)) {
          _timer?.cancel();
          setState(() => _read++);
          unawaited(_readStatus(_read, first: _status == null));
        }
      });
    }
    if (_read == 0 ||
        portChanged ||
        _generation != port?.generation ||
        _available != (port?.available == true)) {
      _reset();
    }
  }

  @override
  void didUpdateWidget(covariant DownloadableProfileBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        oldWidget.visitor != widget.visitor ||
        oldWidget.lookup != widget.lookup) {
      _reset();
    }
  }

  void _reset() {
    _read++;
    _timer?.cancel();
    _status = null;
    _reportedCredit = null;
    _failedPaths.clear();
    _readFailed = false;
    _fade = false;
    _generation = _port?.generation;
    _available = _port?.available == true;
    if (widget.id != PersonalProfileWallpaperCatalog.noneId &&
        (widget.lookup != null || _available)) {
      unawaited(_readStatus(_read, first: true));
    }
  }

  Future<void> _readStatus(int read, {bool first = false}) async {
    if (!_visible || !mounted || read != _read) return;
    final id = widget.id;
    final visitor = widget.visitor;
    final lookup = widget.lookup;
    final port = _port;
    final generation = _generation;
    bool current() =>
        mounted && _read == read && generation == port?.generation;
    try {
      var status = await (lookup != null
          ? lookup(id)
          : port!.image(id, visitor: visitor));
      if (!current()) return;
      if (lookup == null &&
          first &&
          visitor &&
          status.state == 'thumbnailOnly') {
        setState(() => _status = status);
        status = await port!.downloadImage(id, visitor: true);
      }
      if (!current()) return;
      setState(() {
        if (_status?.localPath != status.localPath) _fade = _status != null;
        _status = status;
      });
      if (const {
        'downloading',
        'failed',
        'thumbnailOnly',
      }.contains(status.state)) {
        _scheduleRead(read, status.state == 'downloading' ? 1 : 10);
      }
    } on Object {
      if (current()) {
        setState(() => _readFailed = true);
        _scheduleRead(read, 10);
      }
    }
  }

  void _scheduleRead(int read, int seconds) {
    if (!_visible || read != _read) return;
    _timer?.cancel();
    _timer = Timer(
      Duration(seconds: seconds),
      () => unawaited(_readStatus(read)),
    );
  }

  void _imageFailed(String path) {
    final read = _read;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && read == _read && !_failedPaths.contains(path)) {
        setState(() => _failedPaths.add(path));
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    unawaited(_changes?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.id;
    final catalog = PersonalProfileWallpaperCatalog.resolve(id);
    final status = _status;
    final withdrawn = status?.state == 'withdrawn';
    String? usable(String? path) =>
        withdrawn || path == null || _failedPaths.contains(path) ? null : path;
    final local = usable(status?.localPath);
    final thumbnail = usable(status?.verifiedThumbnailPath);
    final read = _read;
    // The full image and thumbnail can both contribute during the fade.
    var credit = false;
    void reportCredit() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            read != _read ||
            _generation != _port?.generation ||
            _reportedCredit == credit) {
          return;
        }
        _reportedCredit = credit;
        widget.onCredit?.call(credit);
      });
    }

    void creditFrame() {
      if (credit) return;
      credit = true;
      reportCredit();
    }

    reportCredit();
    final legacy =
        !withdrawn &&
        catalog.id == id &&
        (catalog.hasImage || id == PersonalProfileWallpaperCatalog.noneId);
    if (legacy && local == null) {
      return PersonalProfileWallpaperBackdrop(
        wallpaperId: id,
        quietFailure: widget.quiet,
      );
    }

    final showDefault = id == PersonalProfileWallpaperCatalog.pageDefaultId;
    final readFinished = status != null || _readFailed;
    final noReader = widget.lookup == null && !_available;
    final fallback =
        !showDefault &&
        local == null &&
        thumbnail == null &&
        (readFinished || noReader);
    if (_reportedFallback != fallback) {
      _reportedFallback = fallback;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && id == widget.id && _reportedFallback == fallback) {
          widget.onFallback?.call(fallback);
        }
      });
    }

    Widget photo(
      ImageProvider provider, {
      String? path,
      bool fade = false,
      bool blurred = false,
    }) {
      final image = Image(
        key: ValueKey(provider),
        image: ResizeImage.resizeIfNeeded(blurred ? 640 : 2560, null, provider),
        fit: BoxFit.cover,
        alignment: catalog.focalAlignment,
        errorBuilder: (_, _, _) {
          if (path != null) _imageFailed(path);
          return const SizedBox.shrink();
        },
        frameBuilder: path == null
            ? null
            : (context, child, frame, _) {
                if (!fade) {
                  if (frame != null) creditFrame();
                  return child;
                }
                return TweenAnimationBuilder<double>(
                  key: const Key('profile-wallpaper-fade'),
                  tween: Tween(begin: 0, end: frame == null ? 0 : 1),
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 300),
                  builder: (_, opacity, child) {
                    if (frame != null && opacity > 0) creditFrame();
                    return Opacity(opacity: opacity, child: child);
                  },
                  child: child,
                );
              },
      );
      return blurred
          ? ClipRect(
              key: const Key('profile-wallpaper-thumbnail'),
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                  sigmaX: 9,
                  sigmaY: 9,
                  tileMode: TileMode.clamp,
                ),
                child: image,
              ),
            )
          : image;
    }

    return SizedBox.expand(
      key: Key('profile-wallpaper-${widget.quiet ? 'none' : id}'),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: context.tokens.surfaces.ground.fill),
          if (fallback || (showDefault && local == null && thumbnail == null))
            KeyedSubtree(
              key: fallback ? const Key('profile-wallpaper-fallback') : null,
              child: photo(
                AssetImage(
                  _defaultAsset,
                  bundle: DefaultAssetBundle.of(context),
                ),
              ),
            ),
          if (thumbnail != null && (local == null || _fade))
            photo(FileImage(File(thumbnail)), path: thumbnail, blurred: true),
          if (legacy)
            PersonalProfileWallpaperBackdrop(
              wallpaperId: id,
              quietFailure: true,
            ),
          if (local != null)
            KeyedSubtree(
              key: const Key('profile-wallpaper-local'),
              child: photo(FileImage(File(local)), path: local, fade: _fade),
            ),
          IgnorePointer(
            child: ColoredBox(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.black.withValues(alpha: 0.08)
                  : Colors.white.withValues(alpha: 0.04),
            ),
          ),
        ],
      ),
    );
  }
}
