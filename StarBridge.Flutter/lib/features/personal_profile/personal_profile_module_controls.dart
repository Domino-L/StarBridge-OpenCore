import 'package:flutter/material.dart';

import 'dart:async';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../points_shop/points_scope.dart';
import '../points_shop/points_shop_models.dart' show favoriteShowcaseSlotItemId;
import 'personal_profile_models.dart';
import 'personal_profile_favorite_modules.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_showcases.dart';
import 'profile_showcase_extensions.dart';

String personalProfileModuleTitleKey(String moduleId) =>
    switch (PersonalProfileModuleIds.typeOf(moduleId)) {
      ProfileFavoriteModules.addAction => 'profile.ships.title',
      ProfileFavoriteModules.limitNotice => 'profile.ships.moduleLimit',
      ProfileFavoriteModules.unlockAction => 'profile.ships.moduleLimitUnlock',
      PersonalProfileModuleIds.favoriteShips => 'profile.ships.title',
      PersonalProfileModuleIds.hangarSummary => 'profile.hangar.title',
      PersonalProfileModuleIds.skilledRoles => 'profile.position.title',
      final id when ProfileAchievementSlots.ids.contains(id) =>
        'profile.showcase.achievements',
      PersonalProfileShowcaseIds.tradeCard => 'profile.showcase.tradeCard',
      _ => 'profile.module.unavailable',
    };

class PersonalProfileModuleControls extends StatelessWidget {
  const PersonalProfileModuleControls({
    required this.item,
    required this.onRemove,
    this.onMoveUp,
    this.onMoveDown,
    this.onEditShips,
    super.key,
  });

  final PersonalProfileModuleLayoutItem item;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onRemove;
  final VoidCallback? onEditShips;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onEditShips != null)
          SizedBox.square(
            dimension: tokens.density.controlHeight * .8,
            child: StarBridgeIconAction(
              controlKey: Key('profile-module-edit-${item.moduleId}'),
              constraints: BoxConstraints.tightFor(
                width: tokens.density.compactControlHeight,
                height: tokens.density.compactControlHeight,
              ),
              padding: EdgeInsets.all(tokens.space.xs),
              onActivate: (_) => onEditShips!(),
              label: strings.text(
                ProfileAchievementSlots.ids.contains(item.moduleId)
                    ? 'profile.achievements.pick'
                    : 'profile.favorites.edit',
              ),
              icon: StarBridgeIcon(
                StarBridgeIconSemantic.edit,
                size: tokens.icons.small,
              ),
            ),
          ),
        // Single column (2026-11-02): order instead of a cell size.
        for (final (up, onMove) in [(true, onMoveUp), (false, onMoveDown)])
          SizedBox.square(
            dimension: tokens.density.controlHeight * .8,
            child: StarBridgeIconAction(
              controlKey: Key(
                'profile-module-${up ? 'up' : 'down'}-${item.moduleId}',
              ),
              constraints: BoxConstraints.tightFor(
                width: tokens.density.compactControlHeight,
                height: tokens.density.compactControlHeight,
              ),
              padding: EdgeInsets.all(tokens.space.xs),
              onActivate: onMove == null ? null : (_) => onMove(),
              label: profileShowcaseCopy(context, up ? 'moveUp' : 'moveDown'),
              icon: RotatedBox(
                quarterTurns: up ? 2 : 0,
                child: StarBridgeIcon(
                  StarBridgeIconSemantic.menuDown,
                  size: tokens.icons.small,
                ),
              ),
            ),
          ),
        SizedBox(width: tokens.space.xs),
        SizedBox.square(
          dimension: tokens.density.controlHeight * .8,
          child: StarBridgeIconAction(
            controlKey: Key('profile-module-remove-${item.moduleId}'),
            constraints: BoxConstraints.tightFor(
              width: tokens.density.compactControlHeight,
              height: tokens.density.compactControlHeight,
            ),
            padding: EdgeInsets.all(tokens.space.xs),
            onActivate: (_) => onRemove(),
            label: strings.text('profile.layout.remove'),
            icon: StarBridgeIcon(
              StarBridgeIconSemantic.remove,
              size: tokens.icons.small,
            ),
          ),
        ),
      ],
    );
  }
}

class PersonalProfileAddModuleButton extends StatelessWidget {
  const PersonalProfileAddModuleButton({
    required this.hiddenModuleIds,
    required this.onSelected,
    this.compact = false,
    this.favoriteLimit = ProfileFavoriteModules.maxModules,
    super.key,
  });

  final List<String> hiddenModuleIds;
  final ValueChanged<String> onSelected;
  final bool compact;
  final int favoriteLimit;

  @override
  Widget build(BuildContext context) {
    if (favoriteLimit < ProfileFavoriteModules.maxModules &&
        hiddenModuleIds.contains(ProfileFavoriteModules.limitNotice)) {
      return PointsShopAvailabilityBuilder(builder: _buildButton);
    }
    return _buildButton(context, false);
  }

  Widget _buildButton(BuildContext context, bool offerUnlock) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    final entries = ProfileFavoriteModules.addMenuItems(hiddenModuleIds);
    if (offerUnlock) {
      entries.insert(
        entries.indexOf(ProfileFavoriteModules.limitNotice) + 1,
        ProfileFavoriteModules.unlockAction,
      );
    }
    String label(String id) =>
        id == ProfileFavoriteModules.limitNotice &&
            favoriteLimit < ProfileFavoriteModules.maxModules
        ? strings
              .text('profile.ships.moduleLimitOwned')
              .replaceAll('{n}', '$favoriteLimit')
        : strings.text(personalProfileModuleTitleKey(id));
    final enabled = hiddenModuleIds.isNotEmpty;
    // The limit row only explains; the button still looks idle without others.
    final actionable = entries.any(
      (id) => id != ProfileFavoriteModules.limitNotice,
    );
    return NativeViewportMenu(
      builder: (onOpen, onClose) => StarBridgeMenuAnchor(
        enabled: enabled,
        retainExitContent: enabled,
        semanticLabel: strings.text('profile.layout.addModule'),
        onOpen: onOpen,
        onClose: onClose,
        entries: [
          for (final moduleId in entries)
            StarBridgeMenuEntry(
              id: ('profile-add-module', moduleId),
              label: label(moduleId),
              onActivate: moduleId == ProfileFavoriteModules.limitNotice
                  ? null
                  : (source) => unawaited(
                      runStarBridgeActivation<void>(source, () {
                        if (moduleId == ProfileFavoriteModules.unlockAction) {
                          openPointsShop(
                            context,
                            focusItemId: favoriteShowcaseSlotItemId,
                          );
                        } else {
                          onSelected(moduleId);
                        }
                      }),
                    ),
              child: Text(label(moduleId)),
            ),
        ],
        builder: (_, _, focus, toggle) => StarBridgeTooltip(
          message: strings.text('profile.layout.addModule'),
          child: StarBridgeActionRow(
            controlKey: const Key('profile-add-module-anchor'),
            focusNode: focus,
            onActivate: enabled ? (_, source) => toggle(source) : null,
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? tokens.space.sm : tokens.space.md,
                vertical: tokens.space.sm,
              ),
              decoration: BoxDecoration(
                color: tokens.surfaces.status.fill,
                borderRadius: tokens.shape.small,
                border: Border.all(
                  color: tokens.surfaces.status.border,
                  width: tokens.stroke.hairline,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.add,
                    size: tokens.icons.small,
                    color: !actionable
                        ? tokens.colors.textDisabled
                        : tokens.colors.accent,
                  ),
                  if (!compact) ...[
                    SizedBox(width: tokens.space.xs),
                    Text(
                      strings.text('profile.layout.addModule'),
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: !actionable ? tokens.colors.textDisabled : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
