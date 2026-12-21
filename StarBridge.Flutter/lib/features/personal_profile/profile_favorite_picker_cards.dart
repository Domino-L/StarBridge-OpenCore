import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/ships/ship_catalog_display.dart';
import '../hangar/local_hangar_copy.dart';
import '../hangar/local_hangar_manufacturers.dart';
import '../hangar/local_hangar_port.dart';
import '../hangar/local_hangar_presentation.dart';
import '../hangar/local_hangar_ship_image.dart';
import 'personal_profile_former_badge.dart';
import 'personal_profile_models.dart';
import 'personal_profile_ship_names.dart';
import 'profile_picker_widgets.dart';
import 'profile_slot_picker_drag.dart';

class _ShipArt extends StatelessWidget {
  const _ShipArt(this.ship);
  final PersonalProfileShipSummary? ship;

  @override
  Widget build(BuildContext context) {
    final item = ship;
    if (item == null) {
      return Center(
        child: StarBridgeIcon(
          StarBridgeIconSemantic.hangar,
          color: context.tokens.colors.textSecondary,
          size: 24,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) => LocalHangarShipImage(
        item: LocalHangarPresentation(
          ship: LocalHangarShip(
            id: item.identity.runtimeId,
            title: item.identity.englishName,
          ),
          imageAsset:
              ShipCatalogDisplay.image(item.imageAsset) ?? item.thumbnailAsset,
        ),
        width: box.maxWidth,
        height: box.maxHeight,
        sharp: true,
        fit: BoxFit.cover,
      ),
    );
  }
}

class ProfileFavoriteCard extends StatelessWidget {
  const ProfileFavoriteCard({
    required this.ship,
    required this.slots,
    required this.reason,
    required this.reserved,
    required this.onReason,
    super.key,
  });
  final PersonalProfileShipSummary ship;
  final ProfilePickerSlots slots;
  final String? reason;
  final bool reserved;
  final ValueChanged<bool> onReason;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final identity = ship.identity;
    final id = identity.runtimeId;
    final order = slots.indexOf(id);
    final secondary =
        PersonalProfileShipNames.secondary(context, identity) ??
        LocalHangarManufacturers.find(ship.manufacturer)
            ?.short(LocalHangarCopy(context)) ??
        ship.manufacturer;
    return ProfilePickerCard(
      slots: slots,
      id: id,
      controlKey: Key('profile-favorite-$id'),
      reason: reason,
      onReason: onReason,
      art: _ShipArt(ship),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(child: _ShipArt(ship)),
                if (ship.formerlyOwned)
                  Positioned(
                    top: 4,
                    left: 4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: tokens.surfaces.ground.fill,
                        borderRadius: tokens.shape.small,
                      ),
                      child: ProfileFormerBadge(runtimeId: id),
                    ),
                  ),
                if (order >= 0)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: ProfilePickerNumber(order + 1),
                  ),
                if (reason != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      decoration: BoxDecoration(
                        color: tokens.surfaces.ground.fill,
                        borderRadius: tokens.shape.small,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 3,
                      ),
                      margin: const EdgeInsets.all(4),
                      child: Text(
                        strings.text(
                          reserved
                              ? 'profile.favorites.usedBadge'
                              : 'profile.favorites.modelBadge',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            PersonalProfileShipNames.primary(context, identity),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: tokens.colors.textPrimary,
            ),
          ),
          Text(
            secondary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: tokens.colors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class ProfileFavoriteStrip extends StatelessWidget {
  const ProfileFavoriteStrip({
    required this.slots,
    required this.byId,
    super.key,
  });
  final ProfilePickerSlots slots;
  final Map<String, PersonalProfileShipSummary> byId;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    final text = Theme.of(context).textTheme;
    Widget place(int i) {
      final id = slots[i];
      final ship = byId[id];
      final name = ship == null
          ? strings.text('profile.favorites.unavailable')
          : PersonalProfileShipNames.primary(context, ship.identity);
      return ProfilePickerSlot(
        index: i,
        slots: slots,
        label: name,
        art: _ShipArt(ship),
        child: id == null
            ? DecoratedBox(
                decoration: ShapeDecoration(
                  shape: _DashedBorder(
                    side: BorderSide(
                      color: tokens.colors.textSecondary.withValues(alpha: .5),
                    ),
                  ),
                ),
                child: LayoutBuilder(
                  builder: (_, bounds) => Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      StarBridgeIcon(
                        StarBridgeIconSemantic.add,
                        size: 18,
                        color: tokens.colors.textSecondary,
                      ),
                      if (bounds.maxWidth > 90) ...[
                        const SizedBox(height: 4),
                        Flexible(
                          child: Text(
                            strings.text('profile.favorites.emptySlot'),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              color: tokens.colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            : Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  borderRadius: tokens.shape.small,
                  color: tokens.surfaces.ground.fill,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: IgnorePointer(child: _ShipArt(ship))),
                        const SizedBox(height: 2),
                        Text(
                          name,
                          key: ship == null
                              ? Key('profile-favorite-$id')
                              : null,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    Positioned(
                      top: 2,
                      left: 2,
                      child: ProfilePickerNumber(i + 1),
                    ),
                  ],
                ),
              ),
      );
    }

    return Container(
      key: slots.panel,
      padding: EdgeInsets.all(tokens.space.sm),
      decoration: BoxDecoration(
        color: tokens.colors.textPrimary.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        spacing: tokens.space.sm,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < slots.length; i++)
            Expanded(flex: i == 0 ? 12 : 10, child: place(i)),
          SizedBox(
            width: 88,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '${slots.count} / ${slots.capacity}',
                  key: const Key('profile-favorites-capacity'),
                  style: text.titleSmall?.copyWith(
                    color: tokens.colors.accent,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (slots.outside)
                  Text(
                    strings.text('profile.picker.out'),
                    textAlign: TextAlign.center,
                    style: text.bodySmall?.copyWith(
                      color: tokens.colors.accent,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DashedBorder extends RoundedRectangleBorder {
  const _DashedBorder({required super.side})
    : super(borderRadius: const BorderRadius.all(Radius.circular(6)));
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    final path = getOuterPath(
      rect.deflate(side.width / 2),
      textDirection: textDirection,
    );
    final paint = side.toPaint();
    for (final metric in path.computeMetrics()) {
      for (double i = 0; i < metric.length; i += 9) {
        canvas.drawPath(metric.extractPath(i, i + 5), paint);
      }
    }
  }
}
