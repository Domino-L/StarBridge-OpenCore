import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/marketplace_icon.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/styles/achievement_hall_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_shop_models.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_credit.dart';
import 'profile_wallpaper_packs.dart';
import 'profile_wallpaper_shop.dart';
import 'profile_wallpaper_transfers.dart';

final class WallpaperTiles {
  WallpaperTiles({
    required this.transfers,
    required this.currentId,
    required this.selectedId,
    required this.defaultChoice,
    required this.canUse,
  });

  final WallpaperTransfers transfers;
  final String Function() currentId, selectedId;
  final Widget? Function() defaultChoice;
  final bool Function() canUse;
  String? _hoveredId;

  Widget choice(
    BuildContext context,
    String id, {
    required double width,
    required bool locked,
    ProfileWallpaperPack? pack,
    PointsCatalogItem? offer,
    bool unavailable = false,
  }) {
    final strings = AppStrings.of(context);
    final preset = PersonalProfileWallpaperCatalog.resolve(id);
    final name = id == 'none'
        ? strings.text(preset.labelKey)
        : preset.isPicture
        ? preset.displayNumber
        : id;
    final active = !locked && id == currentId();
    final tokens = context.tokens;
    final local = transfers.localStatus[id];
    final busy = pack != null && transfers.packBusy(pack);
    final progress = transfers.progress([?pack]);
    final percent = '${(progress * 100).floor()}%';
    final failure = locked || pack == null ? null : transfers.packFailure(pack);
    final missing =
        !locked &&
        pack != null &&
        !preset.hasImage &&
        local?.readyForUse != true;
    final selected = id == (transfers.wanted ?? selectedId());
    final thumbnail = id == 'none'
        ? defaultChoice()!
        : WallpaperPickerThumbnail(
            // Pack completion does not produce a bridge event.
            key: ValueKey((id, local?.localPath, local?.state == 'withdrawn')),
            id: id,
            port: transfers.port(),
            selected: selected || id == _hoveredId,
            onStatus: (status) => transfers.observe(id, status),
          );
    final label = unavailable
        ? 'profile.wallpaper.unavailable'
        : locked
        ? 'profile.wallpaper.goToShop'
        : 'profile.wallpaper.use';
    final semantics = [
      strings.text(label),
      name,
      if (busy) percent,
      if (active) strings.text('profile.wallpaper.active'),
    ].join(' ');
    void activate(BuildContext context, InteractionSource source) {
      if (locked) {
        openWallpaperShop(context, source, offer?.id);
      } else if (pack == null) {
        transfers.use(id);
      } else {
        unawaited(transfers.choose(pack, id));
      }
    }

    final enabled = locked
        ? !unavailable && canOpenWallpaperShop(context)
        : canUse();
    return SizedBox(
      key: Key('profile-wallpaper-choice-$id'),
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: MouseRegion(
              onEnter: (_) => transfers.change(() => _hoveredId = id),
              onExit: (_) {
                if (_hoveredId == id) transfers.change(() => _hoveredId = null);
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    child: locked
                        ? ColorFiltered(
                            colorFilter: AchievementHallPalette.lockedArt,
                            child: thumbnail,
                          )
                        : thumbnail,
                  ),
                  if (missing && failure == null)
                    Positioned(
                      right: tokens.space.xs,
                      bottom: tokens.space.xs,
                      child: ExcludeSemantics(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: tokens.surfaces.raised.fill,
                            borderRadius: tokens.shape.small,
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(tokens.space.xs),
                            // The group header carries the percentage.
                            child: SizedBox.square(
                              dimension: tokens.icons.small,
                              child: CircularProgressIndicator(
                                value: progress,
                                strokeWidth: tokens.stroke.focusWidth,
                                color: tokens.colors.accent,
                                backgroundColor: tokens.surfaces.status.border,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (active)
                    IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(
                            color: tokens.colors.focusRing,
                            width: tokens.stroke.focusWidth * 2,
                          ),
                        ),
                      ),
                    ),
                  // Keep the feedback face above the opaque image.
                  if (enabled)
                    StarBridgeActionRow(
                      controlKey: Key(
                        'profile-wallpaper-${locked ? "redeem" : "target"}-$id',
                      ),
                      semanticLabel: semantics,
                      semanticSelected: selected,
                      onActivate: activate,
                      child: const SizedBox.expand(),
                    )
                  else
                    Semantics(
                      container: true,
                      label: semantics,
                      liveRegion: busy,
                      child: const SizedBox.expand(),
                    ),
                ],
              ),
            ),
          ),
          ExcludeSemantics(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: tokens.space.xs,
              children: [
                if (locked)
                  MarketplaceIcon(
                    MarketplaceGlyph.locked,
                    size: tokens.space.lg,
                    color: tokens.colors.textSecondary,
                  ),
                Text(name),
                if (active)
                  Text(
                    strings.text('profile.wallpaper.active'),
                    style: Theme.of(context).textTheme.titleSmall
                        ?.copyWith(color: tokens.colors.focusRing),
                  ),
              ],
            ),
          ),
          if (selected && id != currentId())
            Text(
              strings.text(
                transfers.wanted == id
                    ? 'profile.wallpaper.pendingChoice'
                    : 'profile.wallpaper.selected',
              ),
            ),
        ],
      ),
    );
  }
}

class WallpaperPickerThumbnail extends StatelessWidget {
  const WallpaperPickerThumbnail({
    this.visitor = false,
    required this.id,
    this.port,
    this.selected,
    this.onStatus,
    super.key,
  });

  final String id;
  final ProfileWallpaperPacks? port;
  final bool visitor;
  // Null when the thumbnail is outside the picker.
  final ValueChanged<WallpaperImageStatus>? onStatus;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final bundled = PersonalProfileWallpaperCatalog.resolve(id).assetPath;
    final placeholder = Image.asset(
      PersonalProfileWallpaperCatalog.resolve(
        PersonalProfileWallpaperCatalog.pageDefaultId,
      ).assetPath!,
      cacheWidth: 640,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) =>
          ColoredBox(color: context.tokens.surfaces.raised.fill),
    );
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
      onStatus: onStatus,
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
    required this.onStatus,
    super.key,
  });

  final String id;
  final ProfileWallpaperPacks port;
  final bool? selected;
  final ValueChanged<WallpaperImageStatus>? onStatus;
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

  int _revision = 0;
  void _readStatus() {
    final revision = ++_revision;
    final port = widget.port;
    _status = port.available
        ? port.image(widget.id, visitor: widget.visitor).then((value) {
            if (mounted && revision == _revision) {
              widget.onStatus?.call(value);
            }
            return value;
          })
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
      final status = snapshot.data;
      if (status == null || status.state == 'withdrawn') {
        return widget.placeholder;
      }
      final alignment = PersonalProfileWallpaperCatalog.resolve(widget.id)
          .focalAlignment;
      Widget file(String path, Widget fallback, {bool blur = false}) =>
          Image.file(
            File(path),
            cacheWidth: 640,
            fit: BoxFit.cover,
            alignment: alignment,
            errorBuilder: (_, _, _) => fallback,
            frameBuilder: (_, child, frame, _) {
              if (frame == null) return fallback;
              // Blur only the temporary preview, never the verified original.
              final photo = blur
                  ? ClipRect(
                      child: ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 0.9,
                          sigmaY: 0.9,
                          tileMode: TileMode.clamp,
                        ),
                        child: child,
                      ),
                    )
                  : child;
              return widget.selected == null
                  ? photo
                  : ProfileWallpaperCreditThumbnail(
                      id: widget.id,
                      selected: widget.selected!,
                      child: photo,
                    );
            },
          );
      final thumb = status.verifiedThumbnailPath;
      final preview = thumb == null
          ? widget.placeholder
          : file(thumb, widget.placeholder, blur: true);
      return status.localPath == null
          ? preview
          : file(status.localPath!, preview);
    },
  );
}
