import '../../shared/relay_service_banner.dart';
import '../../shared/visible_surface.dart';
import '../../design_system/icons/standard_icon.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../shared/ships/ship_category_colors.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../shared/ships/ship_catalog_display.dart';
import '../common/organization_ship_owner.dart';
import 'community_ship_detail_controller.dart';
import 'community_ship_info_card.dart';
import 'community_ships_copy.dart';
import 'community_ships_port.dart';
import 'community_ship_loaners.dart';
import 'community_ship_owner_avatar.dart';
import 'community_workspace_image.dart';
import 'community_catalog_ship_image.dart';
import 'community_visible_refresh.dart';
import 'community_image_decoder.dart';
import 'community_ship_report_port.dart';
import 'community_ship_report_dialog.dart';

/// A shared ship's details. The dialog shows it with a title and close
/// action; the ships page's side column shows it inline (user decision
/// 2026-10-29, option D). Either way the page is reauthorized first.
class CommunityShipDetailPane extends StatefulWidget {
  const CommunityShipDetailPane({
    required this.port,
    required this.page,
    required this.shipRef,
    this.avatar,
    this.ownerTargetFactory = communityShipOwnerTarget,
    this.includeSocialActions = true,
    this.imageDecoder = decodeCommunityImage,
    this.inline = false,
    this.pageIsCurrent = false,
    this.reconcile = false,
    this.onClose,
    this.onRefreshLibrary,
    this.onLibraryStale,
    super.key,
  });
  final CommunityShipsPort port;
  final CommunityShipsPage page;
  final String shipRef;
  final Uint8List? avatar;
  final OrganizationShipOwnerTargetFactory? ownerTargetFactory;
  final bool includeSocialActions;
  final CommunityImageDecoder imageDecoder;

  /// Inline: no title row or close action; the invalidation of the page is
  /// the owner's to handle, not a route to pop.
  final bool inline;

  /// Show [page]'s row without reading again.
  final bool pageIsCurrent;

  /// Inline only: the list on screen no longer covers this ship (another
  /// filter), so nothing else would notice it being withdrawn.
  final bool reconcile;
  final void Function(InteractionSource source)? onClose, onRefreshLibrary;

  /// The ship had to be found again under a new reference: the list it was
  /// picked from is out of date.
  final VoidCallback? onLibraryStale;
  @override
  State<CommunityShipDetailPane> createState() =>
      _CommunityShipDetailPaneState();
}

class _CommunityShipDetailPaneState extends State<CommunityShipDetailPane>
    with
        VisibleSurface<CommunityShipDetailPane>,
        CommunityVisibleRefresh<CommunityShipDetailPane> {
  late final model = CommunityShipDetailController(
    widget.port,
    widget.page,
    widget.shipRef,
    onRelocated: () => widget.onLibraryStale?.call(),
  );
  String t(String key) => communityShipsText(context, key);
  @override
  Duration get communityRefreshInterval =>
      widget.inline ? const Duration(seconds: 60) : const Duration(seconds: 15);
  final _reportParentRetirements = StreamController<void>.broadcast();
  bool _reportOpen = false;
  Future<void> _openReport() async {
    final ship = model.ship, image = model.image, port = widget.port;
    if (_reportOpen ||
        !model.canReportImage ||
        ship == null ||
        image == null ||
        port is! CommunityShipReportPort) {
      return;
    }
    _reportOpen = true;
    await showStarBridgeDialog<void>(
      context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => CommunityShipReportDialog(
        port: port as CommunityShipReportPort,
        ships: widget.port,
        targetRef: widget.page.targetRef,
        shipRef: ship.shipRef,
        version: image.version,
        shipName: ship.displayName,
        parentRetirements: _reportParentRetirements.stream,
      ),
    );
    if (mounted) setState(() => _reportOpen = false);
  }

  @override
  Future<void> refreshVisibleCommunity() async {
    // The right column stays open on every ship page: no polling there, unless
    // the list cannot cover it, and then slowly.
    if (widget.inline && !widget.reconcile) return;
    if (!RelayService.shipImages.blocked && model.error == null) {
      await model.load(background: true);
    }
  }

  @override
  void initState() {
    super.initState();
    model.addListener(_changed);
    unawaited(model.load(fromPage: widget.pageIsCurrent));
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (model.invalidated && !widget.inline) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route?.isActive == true) route!.navigator?.removeRoute(route);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    _reportParentRetirements.add(null);
    unawaited(_reportParentRetirements.close());
    model.removeListener(_changed);
    model.dispose();
    super.dispose();
  }

  String _day(DateTime? value) {
    if (value == null) return t('notRecorded');
    final local = value.toLocal();
    String two(int part) => part.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  /// The side column's layout, as the approved preview (2026-10-29): the
  /// catalog art on top, the name, one line of model facts, then right-
  /// aligned rows for the owner, the sharing date and the price.
  Widget _inlineContent(CommunitySharedShip ship, String owner) {
    final tokens = context.tokens;
    final text = Theme.of(context).textTheme;
    final muted = text.bodySmall?.copyWith(color: tokens.colors.textSecondary);
    final subtitle = ship.subtitleFor(
      Localizations.localeOf(context).languageCode,
    );
    final priced = ShipCatalogDisplay.usdCents(ship.catalogPriceUsd) != null;
    final value = text.bodySmall?.copyWith(fontWeight: FontWeight.w700);
    Widget row(String label, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(t(label), style: muted)),
          child,
        ],
      ),
    );
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClipPath(
            clipper: const _ChamferClipper(14),
            child: Container(
              height: 150,
              color: tokens.surfaces.raised.fill,
              child: CommunityCatalogShipImage(
                model: ship.code,
                asset: ship.catalogImageAsset ?? ship.catalogThumbnailAsset,
                compact: true,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            ship.displayName.isEmpty ? ship.code : ship.displayName,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text.rich(
            TextSpan(
              style: muted,
              children: [
                if (subtitle != null) TextSpan(text: '$subtitle · '),
                TextSpan(
                  text: communityShipDisplayText(context, ship.displaySpec),
                ),
                const TextSpan(text: ' · '),
                TextSpan(
                  text: communityShipDisplayText(context, ship.displayRole),
                  style: TextStyle(
                    color: shipCategoryColor(
                      context,
                      ship.displayCategory?.toLowerCase() ?? 'unknown',
                    ),
                  ),
                ),
                TextSpan(text: ' · ${ship.catalogStatus ?? t('unknown')}'),
              ],
            ),
          ),
          const SizedBox(height: 14),
          row(
            'owner',
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OrganizationShipOwner(
                  targetRef: widget.page.targetRef,
                  ship: ship,
                  name: owner,
                  avatarBytes: widget.avatar,
                  targetFactory: widget.ownerTargetFactory,
                  includeSocialActions: widget.includeSocialActions,
                  listPresenceKey: communityShipPresenceKey(ship),
                  child: CommunityShipOwnerAvatar(
                    ship: ship,
                    bytes: widget.avatar,
                    decoder: widget.imageDecoder,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 6),
                Text(owner.isEmpty ? t('unknown') : owner, style: value),
              ],
            ),
          ),
          row('sharedAt', Text(_day(ship.sharedAt), style: value)),
          row(
            'price',
            Text(
              ShipCatalogDisplay.usdText(ship.catalogPriceUsd) ??
                  t('unpublished'),
              style: value?.copyWith(color: priced ? tokens.colors.info : null),
            ),
          ),
          CommunityShipLoaners(ship: ship),
          if (model.canReadImage) ...[
            const SizedBox(height: 12),
            Text(t('customImage'), style: muted),
            const SizedBox(height: 6),
            SizedBox(
              height: 160,
              child: CommunityWorkspaceImage(
                key: const Key('community-ship-custom-image'),
                bytes: model.image?.bytes,
                maxWidth: 1024,
                icon: StandardIconSemantic.brokenImage,
                loading: model.imageBusy,
                loadFailed: model.imageError != null,
                failureMessage: t('customImageUnavailable'),
                decoder: widget.imageDecoder,
                crop: model.image == null
                    ? null
                    : (
                        focusX: model.image!.focusX,
                        focusY: model.image!.focusY,
                        zoom: model.image!.zoom,
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _closeIcon() => StarBridgeIconAction(
    controlKey: const Key('community-ship-detail-close-icon'),
    label: t('close'),
    onActivate: (source) => widget.onClose?.call(source),
    icon: const StandardIcon(StandardIconSemantic.close),
  );

  Widget _reportAction() => StarBridgeActionButton(
    controlKey: const Key('community-ship-report-image'),
    kind: StarBridgeActionKind.secondary,
    onActivate: RelayService.shipImages.blocked || _reportOpen
        ? null
        : (_) => _openReport(),
    child: Text(t('reportTitle')),
  );

  List<Widget> _actions() => [
    if (model.error == 'shipsChanged')
      StarBridgeActionButton(
        controlKey: const Key('community-ship-detail-refresh-library'),
        kind: StarBridgeActionKind.secondary,
        onActivate: (source) => widget.onRefreshLibrary?.call(source),
        child: Text(t('refreshLibrary')),
      )
    else if (!model.invalidated)
      ListenableBuilder(
        listenable: relayServices,
        builder: (context, _) => StarBridgeActionButton(
          controlKey: const Key('community-ship-detail-retry'),
          kind: StarBridgeActionKind.secondary,
          onActivate: model.busy || RelayService.shipImages.blocked
              ? null
              : (_) => unawaited(model.load()),
          child: Text(RelayService.shipImages.blocked
              ? "${t('imageRetry')} · ${serviceTitle(context, RelayService.shipImages)}"
              : t('imageRetry')),
        ),
      ),
    if (!widget.inline)
      StarBridgeActionButton(
        controlKey: const Key('community-ship-detail-close'),
        onActivate: (source) => widget.onClose?.call(source),
        child: Text(t('close')),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final ship = model.ship;
    final owner = ship == null
        ? ''
        : ship.ownerCallsign.isNotEmpty
        ? ship.ownerCallsign
        : ship.ownerGameName;
    if (!widget.inline && ship != null) {
      return CommunityShipInfoCard(
        key: ValueKey(ship.shipRef),
        ship: ship,
        targetRef: widget.page.targetRef,
        owner: owner,
        avatar: widget.avatar,
        ownerTargetFactory: widget.ownerTargetFactory,
        includeSocialActions: widget.includeSocialActions,
        imageDecoder: widget.imageDecoder,
        canReadImage: model.canReadImage,
        image: model.image,
        imageBusy: model.imageBusy,
        imageFailed: model.imageError != null,
        close: _closeIcon(),
        actions: _actions(),
        report: model.canReportImage ? _reportAction() : null,
      );
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.inline) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  t('detailTitle'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              _closeIcon(),
            ],
          ),
          const Divider(height: 20),
        ],
        Expanded(
          child: ship == null
              ? Center(
                  child: model.busy
                      ? const CircularProgressIndicator()
                      : Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            t(model.error ?? 'unavailable'),
                            textAlign: TextAlign.center,
                          ),
                        ),
                )
              : _inlineContent(ship, owner),
        ),
        const SizedBox(height: 14),
        Wrap(
          alignment: widget.inline ? WrapAlignment.start : WrapAlignment.end,
          spacing: 10,
          runSpacing: 8,
          children: [if (model.canReportImage) _reportAction(), ..._actions()],
        ),
        if (widget.inline)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              t('arrowHint'),
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: context.tokens.colors.textSecondary),
            ),
          ),
      ],
    );
    return widget.inline
        ? content
        : Padding(padding: const EdgeInsets.all(16), child: content);
  }
}

/// Cuts the bottom-end corner, as the holo panels do.
class _ChamferClipper extends CustomClipper<Path> {
  const _ChamferClipper(this.run);
  final double run;
  @override
  Path getClip(Size size) => Path()
    ..lineTo(size.width, 0)
    ..lineTo(size.width, size.height - run)
    ..lineTo(size.width - run, size.height)
    ..lineTo(0, size.height)
    ..close();
  @override
  bool shouldReclip(_ChamferClipper oldClipper) => oldClipper.run != run;
}
