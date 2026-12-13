import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../design_system/icons/standard_icon.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../shared/ships/scm_ship_thumbnail.dart';
import '../../shared/ships/ship_catalog_display.dart';
import '../common/organization_ship_owner.dart';
import '../ships/ship_info_card.dart';
import '../ships/ship_info_card_parts.dart';
import '../ships/ship_info_copy.dart';
import '../ships/ship_info_view.dart';
import 'community_catalog_ship_image.dart';
import 'community_image_decoder.dart';
import 'community_ship_image_port.dart';
import 'community_ship_loaners.dart';
import 'community_ships_copy.dart';
import 'community_ships_port.dart';
import 'community_workspace_image.dart';

/// Presentation for the dialog. The pane still owns all reads and actions.
class CommunityShipInfoCard extends StatefulWidget {
  const CommunityShipInfoCard({
    required this.ship,
    required this.targetRef,
    required this.owner,
    required this.avatar,
    required this.ownerTargetFactory,
    required this.includeSocialActions,
    required this.imageDecoder,
    required this.canReadImage,
    required this.image,
    required this.imageBusy,
    required this.imageFailed,
    required this.close,
    required this.actions,
    this.report,
    super.key,
  });

  final CommunitySharedShip ship;
  final String targetRef, owner;
  final Uint8List? avatar;
  final OrganizationShipOwnerTargetFactory? ownerTargetFactory;
  final bool includeSocialActions, canReadImage, imageBusy, imageFailed;
  final CommunityImageDecoder imageDecoder;
  final CommunityShipImage? image;
  final Widget close;
  final List<Widget> actions;
  final Widget? report;

  @override
  State<CommunityShipInfoCard> createState() => _CommunityShipInfoCardState();
}

enum _ShipArt { shared, catalog }

class _CommunityShipInfoCardState extends State<CommunityShipInfoCard> {
  _ShipArt _art = _ShipArt.shared;

  String t(String key) => communityShipsText(context, key);

  @override
  Widget build(BuildContext context) {
    final ship = widget.ship;
    final copy = ShipInfoCopy(context);
    final name = ship.displayName.isEmpty ? ship.code : ship.displayName;
    final englishName = ship.englishName?.trim();
    final image = widget.image;
    final placeholder = ShipInfoPlaceholder(model: ship.code);
    final rawSpecs = ShipThumbnailScope.of(context)
        ?.specificationsFor(ship.code);
    final canReadImage = widget.canReadImage;
    return ShipInfoCard(
      view: ShipInfoView(
        name: name,
        model: ship.code,
        subtitle:
            englishName == null || englishName.isEmpty || englishName == name
            ? null
            : englishName,
        manufacturer: ship.manufacturer,
        category: ship.displayCategory?.toLowerCase(),
        role: _label(ship.displayRole),
        size: _label(ship.displaySpec),
        status: ship.catalogStatus,
        priceCents: ShipCatalogDisplay.usdCents(ship.catalogPriceUsd),
        hero: IndexedStack(
          sizing: StackFit.expand,
          index: canReadImage && _art == _ShipArt.shared ? 1 : 0,
          children: [
            // Keep the existing catalog fallback mounted during a photo switch.
            CommunityCatalogShipImage(
              model: ship.code,
              asset: ship.catalogImageAsset,
              fit: BoxFit.cover,
              alignment: shipInfoImageAlignment,
              placeholder: placeholder,
            ),
            if (canReadImage)
              CommunityWorkspaceImage(
                key: const Key('community-ship-custom-image'),
                bytes: image?.bytes,
                maxWidth: 1024,
                icon: StandardIconSemantic.rocketLaunch,
                loading: widget.imageBusy,
                loadFailed: widget.imageFailed,
                decoder: widget.imageDecoder,
                placeholder: placeholder,
                crop: image == null
                    ? null
                    : (
                        focusX: image.focusX,
                        focusY: image.focusY,
                        zoom: image.zoom,
                      ),
              ),
          ],
        ),
        heroControl: canReadImage ? _artSwitch(copy) : null,
        specifications: ShipInfoSpecifications.parse(rawSpecs),
        sharer: _sharer(copy),
        extra: [
          CommunityShipLoaners(ship: ship),
          if (widget.imageFailed) Text(t('customImageUnavailable')),
          if (widget.report case final report?)
            Align(alignment: AlignmentDirectional.centerStart, child: report),
        ],
        actions: [ShipInfoCopyNameAction(name), ...widget.actions],
        close: widget.close,
      ),
    );
  }

  String? _label(String? value) =>
      value == null || value.trim().isEmpty || value == 'unknown'
      ? null
      : communityShipDisplayText(context, value);

  Color get _scrim => context.tokens.colors.scrim.withValues(alpha: 1);

  Widget _artSwitch(ShipInfoCopy copy) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: StarBridgeSegmentedControl<_ShipArt>(
      controlKey: const Key('community-ship-image-source'),
      nativeStyle: ButtonStyle(
        foregroundColor: const WidgetStatePropertyAll(Colors.white),
        backgroundColor: WidgetStateProperty.resolveWith(
          // On the art's scrim in every style, so derived from the scrim token.
          (states) => states.contains(WidgetState.selected)
              ? Color.lerp(_scrim, context.tokens.colors.accent, .38)!
              : _scrim.withValues(alpha: .78),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 8),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 26)),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: WidgetStatePropertyAll(
          Theme.of(context).textTheme.labelSmall,
        ),
        side: const WidgetStatePropertyAll(BorderSide(color: Colors.white38)),
        visualDensity: VisualDensity.compact,
      ),
      segments: [
        StarBridgeSegment(value: _ShipArt.shared, label: copy.sharedImage),
        StarBridgeSegment(value: _ShipArt.catalog, label: copy.catalogImage),
      ],
      value: _art,
      onChanged: (selection) => setState(() => _art = selection),
    ),
  );

  Widget _sharer(ShipInfoCopy copy) {
    final ship = widget.ship;
    final tokens = context.tokens;
    final owner = widget.owner;
    return Container(
      key: const Key('ship-info-sharer'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.surfaces.raised.fill,
        borderRadius: tokens.shape.small,
      ),
      child: Wrap(
        spacing: 24,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 260),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OrganizationShipOwner(
                  targetRef: widget.targetRef,
                  ship: ship,
                  name: owner,
                  avatarBytes: widget.avatar,
                  targetFactory: widget.ownerTargetFactory,
                  includeSocialActions: widget.includeSocialActions,
                  child: SizedBox.square(
                    dimension: 40,
                    child: CommunityWorkspaceImage(
                      bytes: widget.avatar,
                      icon: StandardIconSemantic.person,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShipInfoFact(
                        label: copy.sharer,
                        value: owner.isEmpty ? t('unknown') : owner,
                      ),
                      if (ship.ownerGameName.isNotEmpty &&
                          ship.ownerGameName != owner)
                        Text(ship.ownerGameName),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ShipInfoFact(label: t('sharedAt'), value: _date(ship.sharedAt)),
          ShipInfoFact(
            label: t('importedAt'),
            value: _date(ship.hangarImportedAt),
          ),
        ],
      ),
    );
  }

  String _date(DateTime? value) {
    if (value == null) return t('notRecorded');
    final local = value.toLocal();
    String two(int part) => part.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
  }
}
