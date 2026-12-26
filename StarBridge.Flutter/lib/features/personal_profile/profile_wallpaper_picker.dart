import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_wallpaper_catalog.dart';
import 'profile_wallpaper_credit.dart';
import 'profile_wallpaper_decoration.dart';
import 'profile_wallpaper_packs.dart';

class ProfileWallpaperPickerDialog extends StatelessWidget {
  const ProfileWallpaperPickerDialog({
    required this.selectedId,
    required this.currentId,
    super.key,
  });

  final String selectedId, currentId;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final port = ProfileWallpaperScope.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920, maxHeight: 720),
        child: Padding(
          padding: EdgeInsets.all(tokens.space.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.text(
                            port?.available == true
                                ? 'profile.wallpaper.decorations'
                                : 'profile.edit.backgroundPickerTitle',
                          ),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        SizedBox(height: tokens.space.xxs),
                        Text(
                          strings.text(
                            'profile.edit.backgroundPickerDescription',
                          ),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: tokens.colors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  StarBridgeIconAction(
                    controlKey: const Key('profile-background-picker-close'),
                    label: strings.text('common.cancel'),
                    consumeHintEscape: false,
                    onActivate: (source) =>
                        dismissStarBridgeDialog(context, source: source),
                    icon: const StarBridgeIcon(
                      StarBridgeIconSemantic.windowClose,
                    ),
                  ),
                ],
              ),
              SizedBox(height: tokens.space.md),
              if (port != null && port.available)
                Expanded(
                  child: ProfileWallpaperDecoration(
                    port: port,
                    currentId: currentId,
                    selectedId: selectedId,
                    onUse: (id) => dismissStarBridgeDialog(context, result: id),
                    legacy: _legacyGrid(context),
                    defaultChoice: ProfileWallpaperPickerPreview(
                      preset: PersonalProfileWallpaperCatalog.resolve(
                        PersonalProfileWallpaperCatalog.noneId,
                      ),
                    ),
                  ),
                )
              else ...[
                Expanded(child: _legacyGrid(context)),
                const Divider(),
                const ProfileWallpaperOwnershipLine(),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static final _builtIns = PersonalProfileWallpaperCatalog.presets
      .where((preset) => !preset.isPicture || preset.hasImage)
      .toList();

  Widget _legacyGrid(BuildContext context) => GridView.builder(
    key: const Key('profile-background-picker-grid'),
    itemCount: _builtIns.length,
    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 190,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.28,
    ),
    itemBuilder: (context, index) =>
        _choice(context, _builtIns[index]),
  );

  Widget _choice(BuildContext context, PersonalProfileWallpaperPreset preset) =>
      _BackgroundChoice(
        key: Key('profile-wallpaper-choice-${preset.id}'),
        preset: preset,
        selected: selectedId == preset.id,
        onPressed: (source) =>
            dismissStarBridgeDialog(context, source: source, result: preset.id),
      );
}

class _BackgroundChoice extends StatelessWidget {
  const _BackgroundChoice({
    required this.preset,
    required this.selected,
    required this.onPressed,
    super.key,
  });

  final PersonalProfileWallpaperPreset preset;
  final bool selected;
  final ValueChanged<InteractionSource> onPressed;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return DecoratedBox(
      // Static fill belongs below the feedback layer. An opaque child would
      // hide Rail/Glow's pointer press while its animation still runs.
      decoration: BoxDecoration(
        color: tokens.surfaces.status.fill,
        borderRadius: tokens.shape.small,
      ),
      child: StarBridgeActionRow(
        controlKey: Key('profile-wallpaper-target-${preset.id}'),
        semanticSelected: selected,
        semanticLabel:
            "${strings.text('profile.wallpaper.use')} ${preset.hasImage ? preset.displayNumber : strings.text(preset.labelKey)}",
        baseRadius: tokens.shape.radiusSmall,
        onActivate: (_, source) => onPressed(source),
        child: DefaultTextStyle.merge(
          style: DefaultTextStyle.of(context).style,
          child: ExcludeSemantics(
            child: Container(
              padding: EdgeInsets.all(tokens.space.xxs),
              decoration: BoxDecoration(
                borderRadius: tokens.shape.small,
                border: Border.all(
                  color: selected
                      ? tokens.colors.focusRing
                      : tokens.surfaces.status.border,
                  width: selected
                      ? tokens.stroke.focusWidth
                      : tokens.stroke.hairline,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: ProfileWallpaperPickerPreview(preset: preset),
                  ),
                  SizedBox(height: tokens.space.xs),
                  Text(
                    preset.hasImage
                        ? preset.displayNumber
                        : strings.text(preset.labelKey),
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    softWrap: false,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ProfileWallpaperPickerPreview extends StatelessWidget {
  const ProfileWallpaperPickerPreview({required this.preset, super.key});

  final PersonalProfileWallpaperPreset preset;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    // "Default background" shows the picture the page draws for it.
    final drawn = preset.id == PersonalProfileWallpaperCatalog.noneId
        ? PersonalProfileWallpaperCatalog.resolve(
            PersonalProfileWallpaperCatalog.pageDefaultId,
          )
        : preset;
    final placeholder = ColoredBox(color: tokens.surfaces.raised.fill);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: tokens.shape.small,
        child: drawn.assetPath == null
            ? WallpaperPickerThumbnail(id: drawn.id)
            : Image.asset(
                drawn.assetPath!,
                cacheWidth: 640,
                fit: BoxFit.cover,
                alignment: identical(drawn, preset)
                    ? Alignment.center
                    : drawn.focalAlignment,
                errorBuilder: (context, error, stackTrace) => placeholder,
              ),
      ),
    );
  }
}
