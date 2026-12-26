import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../design_system/components/coming_soon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/styles/overlay_appearance_preview.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../points_shop/points_appearance_still.dart';
import '../points_shop/points_scope.dart';
import '../points_shop/points_shop_art.dart';
import 'overlay_workspace_controls.dart';
import 'overlay_workspace_models.dart';
import 'overlay_preset_name.dart';
import 'overlay_workspace_module.dart';
import 'overlay_workspace_schema.dart';
import 'overlay_appearance_configuration_panel.dart';
import 'overlay_appearance_preview_page.dart';
import 'overlay_appearance_qualification.dart';
import 'overlay_appearance_asset_preview.dart';
import 'overlay_nightfall_settings.dart';
import 'overlay_workspace_appearance_table.dart';
import 'overlay_workspace_rules.dart';
import 'overlay_workspace_global_group.dart';

class OverlayWorkspaceAppearanceCenter extends StatefulWidget {
  const OverlayWorkspaceAppearanceCenter({
    required this.projection,
    required this.module,
    required this.onBack,
    this.onOpenGlobal,
    super.key,
  });

  final OverlayWorkspaceProjection projection;
  final OverlayWorkspaceModule module;
  final VoidCallback onBack;

  /// Leaves for the global group, where the whole-visor settings are now.
  final VoidCallback? onOpenGlobal;

  @override
  State<OverlayWorkspaceAppearanceCenter> createState() =>
      _OverlayWorkspaceAppearanceCenterState();
}

class _OverlayWorkspaceAppearanceCenterState
    extends State<OverlayWorkspaceAppearanceCenter> {
  String? _selectedId;

  String get _currentId => overlayWorkspaceCurrentAppearanceId(
    widget.projection.settings!,
    _publishedAppearances,
  );

  List<OverlayWorkspaceAppearance> get _publishedAppearances => widget
      .projection
      .snapshot!
      .appearances
      // 0.7.3 overlay v2: the other appearances are put away until v2.
      .where(
        (appearance) =>
            !overlayAppearancesHiddenUntilV2.contains(appearance.id),
      )
      .where(
        (appearance) =>
            appearance.isReleased ||
            appearance.isPreviewAvailable ||
            widget.projection.snapshot!.appearanceConfigurations.any(
              (configuration) => configuration.appearanceId == appearance.id,
            ),
      )
      .toList(growable: false);

  OverlayWorkspaceAppearance? get _selectedAppearance {
    final appearances = _publishedAppearances;
    if (appearances.isEmpty) return null;
    final currentId = _currentId;
    final selectedId = _selectedId ?? currentId;
    return appearances.cast<OverlayWorkspaceAppearance?>().firstWhere(
      (appearance) => appearance?.id == selectedId,
      orElse: () => appearances.first,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final snapshot = widget.projection.snapshot!;
    final activePreset = snapshot.presets.singleWhere(
      (preset) => preset.id == snapshot.activePresetId,
    );
    final appearanceFields = overlayWorkspaceFieldSpecs
        .where((field) => field.group == 'appearance' && field.field != 'skin')
        .toList(growable: false);
    return SingleChildScrollView(
      key: Key('overlay-appearance-center'),
      padding: EdgeInsetsDirectional.fromSTEB(
        tokens.space.xl,
        tokens.space.lg,
        tokens.space.xl,
        104,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AppearanceHeader(
            presetName: activePreset.shownName(AppStrings.of(context)),
            onBack: widget.onBack,
          ),
          SizedBox(height: tokens.space.lg),
          LayoutBuilder(
            builder: (context, constraints) {
              final catalog = _AppearanceCatalog(
                appearances: _publishedAppearances,
                nativePosters: {
                  for (final config in snapshot.appearanceConfigurations)
                    if (config.preview != null)
                      config.appearanceId: config.preview!.bytes,
                },
                currentId: _currentId,
                selectedId: _selectedAppearance?.id,
                onSelected: (id) => setState(() => _selectedId = id),
              );
              final details = _AppearanceDetails(
                appearance: _selectedAppearance,
                currentId: _currentId,
                busy: widget.projection.busy,
                onApply: (appearance) {
                  widget.module.updateSetting('skin', appearance.id);
                  setState(() => _selectedId = appearance.id);
                },
                settings: OverlayWorkspaceSettingsGroup(
                  header: OverlayWorkspaceGlobalLink(
                    key: Key('overlay-appearance-global-link'),
                    text: AppStrings.of(context)
                        .text('overlay.workspace.global.fromAppearance'),
                    onOpen: widget.onOpenGlobal,
                  ),
                  group: 'appearance',
                  editOwner: (widget.module, snapshot),
                  currentEditOwner: () =>
                      (widget.module, widget.module.projection.value.snapshot),
                  fields: appearanceFields,
                  settings: widget.projection.settings!,
                  appearances: _publishedAppearances,
                  onChanged: widget.module.updateSetting,
                  footer: OverlayNightfallSettings.forModule(widget.module),
                ),
                configuration: _selectedAppearance == null
                    ? null
                    : Column(
                        children: [
                          if (_selectedAppearance!.isPreviewAvailable &&
                              widget.module.appearanceLivePort != null)
                            Padding(
                              padding: EdgeInsets.only(top: tokens.space.md),
                              child: StarBridgeActionButton(
                                key: Key(
                                  'overlay-appearance-live-preview-${_selectedAppearance!.id}',
                                ),
                                onActivate: widget.projection.busy
                                    ? null
                                    : (_) => showOverlayAppearancePreviewPage(
                                        context,
                                        module: widget.module,
                                        port: widget.module.appearanceLivePort!,
                                        appearanceId: _selectedAppearance!.id,
                                      ),
                                child: Text(
                                  AppStrings.of(context).text(
                                    'overlay.workspace.appearance.openLivePreview',
                                  ),
                                ),
                              ),
                            ),
                          for (final config
                              in snapshot.appearanceConfigurations.where(
                                (c) =>
                                    c.appearanceId == _selectedAppearance!.id &&
                                    (overlayAppearancesById[c.appearanceId]
                                            ?.hasAppearanceSettings ??
                                        true),
                              ))
                            Padding(
                              padding: EdgeInsets.only(top: tokens.space.md),
                              child: OverlayAppearanceConfigurationPanel(
                                configuration: config,
                                options: widget.projection.appearanceOptions,
                                enabled:
                                    !widget.projection.busy &&
                                    snapshot.appearanceOptionsEnabled &&
                                    activePreset.storageState != 'corrupt',
                                onChanged:
                                    widget.module.updateAppearanceOptions,
                              ),
                            ),
                        ],
                      ),
              );
              if (constraints.maxWidth < 1120) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    catalog,
                    SizedBox(height: tokens.space.md),
                    details,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: catalog),
                  SizedBox(width: tokens.space.lg),
                  SizedBox(width: 420, child: details),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AppearanceHeader extends StatelessWidget {
  const _AppearanceHeader({required this.presetName, required this.onBack});

  final String presetName;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        StarBridgeIconAction(
          controlKey: const Key('overlay-appearance-center-back'),
          onActivate: (_) => onBack(),
          label: _copy(context, 'overlay.workspace.appearance.back'),
          icon: const StarBridgeIcon(
            StarBridgeIconSemantic.forward,
            textDirection: TextDirection.rtl,
          ),
        ),
        SizedBox(width: tokens.space.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  StarBridgeIcon(
                    StarBridgeIconSemantic.marketplace,
                    size: tokens.icons.medium,
                    color: tokens.colors.accent,
                  ),
                  SizedBox(width: tokens.space.sm),
                  Text(
                    _copy(context, 'overlay.workspace.appearance.centerTitle'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ],
              ),
              SizedBox(height: tokens.space.xs),
              Text(
                _copy(
                  context,
                  'overlay.workspace.appearance.centerDescription',
                ),
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
              SizedBox(height: tokens.space.xs),
              Text(
                _copy(
                  context,
                  'overlay.workspace.appearance.forPreset',
                ).replaceAll('{name}', presetName),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.colors.accent),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AppearanceCatalog extends StatelessWidget {
  const _AppearanceCatalog({
    required this.appearances,
    required this.nativePosters,
    required this.currentId,
    required this.selectedId,
    required this.onSelected,
  });

  final List<OverlayWorkspaceAppearance> appearances;
  final Map<String, Uint8List> nativePosters;
  final String currentId;
  final String? selectedId;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      padding: EdgeInsets.all(tokens.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _copy(context, 'overlay.workspace.appearance.catalog'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          SizedBox(height: tokens.space.xs),
          Text(
            _copy(context, 'overlay.workspace.appearance.catalogHelp'),
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
          SizedBox(height: tokens.space.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth >= 680
                  ? (constraints.maxWidth - tokens.space.md) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: tokens.space.md,
                runSpacing: tokens.space.md,
                children: appearances
                    .map(
                      (appearance) => SizedBox(
                        width: cardWidth,
                        child: _AppearanceCard(
                          appearance: appearance,
                          nativePoster: nativePosters[appearance.id],
                          previewableIds: appearances
                              .where((item) => item.isPreviewAvailable)
                              .map((item) => item.id)
                              .toSet(),
                          selected: selectedId == appearance.id,
                          current: currentId == appearance.id,
                          onPressed: () => onSelected(appearance.id),
                        ),
                      ),
                    )
                    .toList(growable: false),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AppearanceCard extends StatefulWidget {
  const _AppearanceCard({
    required this.appearance,
    required this.previewableIds,
    required this.selected,
    required this.current,
    required this.onPressed,
    this.nativePoster,
  });

  final OverlayWorkspaceAppearance appearance;
  final Set<String> previewableIds;
  final Uint8List? nativePoster;
  final bool selected;
  final bool current;
  final VoidCallback onPressed;

  @override
  State<_AppearanceCard> createState() => _AppearanceCardState();
}

String? _localizedAppearancePrefix(String id) => switch (id) {
  'Verdict' => 'overlay.workspace.appearance.verdict',
  'NightfallSignal' => 'overlay.workspace.appearance.nightfallSignal',
  _ => null,
};

class _AppearanceCardState extends State<_AppearanceCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final appearance = widget.appearance;
    final entry = overlayAppearancesById[appearance.id];
    final selected = widget.selected;
    final tokens = context.tokens;
    final english = Localizations.localeOf(context).languageCode == 'en';
    final copyPrefix = _localizedAppearancePrefix(appearance.id);
    final name = copyPrefix != null
        ? _copy(context, '$copyPrefix.name')
        : english
        ? appearance.displayNameEn
        : appearance.displayNameZh;
    final summary = copyPrefix != null
        ? _copy(context, '$copyPrefix.summary')
        : english
        ? appearance.summaryEn
        : appearance.summaryZh;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: Material(
        color: selected
            ? tokens.colors.accent.withValues(alpha: 0.08)
            : tokens.surfaces.ground.fill,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: selected
                ? tokens.colors.accent
                : tokens.surfaces.panel.border,
            width: selected ? tokens.stroke.strong : tokens.stroke.regular,
          ),
          borderRadius: tokens.shape.medium,
        ),
        clipBehavior: Clip.antiAlias,
        child: StarBridgeActionRow(
          controlKey: Key('overlay-appearance-card-${appearance.id}'),
          semanticSelected: selected,
          onActivate: (_, _) => widget.onPressed(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!appearance.isPreviewAvailable)
                _UnavailableAppearanceSpecimen(appearanceId: appearance.id)
              else
                OverlayAppearanceAssetPreview(
                  key: Key('overlay-appearance-specimen-${appearance.id}'),
                  entry: entry,
                  hovering: _hovering,
                  promo: entry == null
                      ? null
                      : PointsShopArt.resolve('${entry.itemId}.hero'),
                  fallback:
                      appearance.id == 'NightShadow' &&
                          widget.nativePoster == null
                      ? SizedBox(
                          key: const Key(
                            'overlay-appearance-still-NightShadow',
                          ),
                          height: 210,
                          child: PointsNightshadeStill(name: name),
                        )
                      : OverlayAppearancePreview(
                          appearanceId: appearance.id,
                          previewableIds: widget.previewableIds,
                          nativePoster: widget.nativePoster,
                        ),
                ),
              Padding(
                padding: EdgeInsets.all(tokens.space.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        PointsShopAvailabilityBuilder(
                          builder: (context, shopAvailable) =>
                              _AvailabilityBadge(
                                released: appearance.isReleased,
                                previewAvailable: appearance.isPreviewAvailable,
                                available: appearance.isAvailable,
                                isShopAppearance: entry?.entitlement != null,
                                shopAvailable: shopAvailable,
                                current: widget.current,
                              ),
                        ),
                      ],
                    ),
                    SizedBox(height: tokens.space.xs),
                    Text(
                      summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: tokens.colors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UnavailableAppearanceSpecimen extends StatelessWidget {
  const _UnavailableAppearanceSpecimen({required this.appearanceId});

  final String appearanceId;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      key: Key('overlay-appearance-preview-unavailable-$appearanceId'),
      height: 210,
      child: ColoredBox(
        color: tokens.surfaces.ground.fill,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StarBridgeIcon(
                StarBridgeIconSemantic.statusIdentity,
                size: tokens.icons.medium,
                color: tokens.colors.textDisabled,
              ),
              SizedBox(height: tokens.space.sm),
              Text(
                _copy(
                  context,
                  'overlay.workspace.appearance.previewUnavailable',
                ),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: tokens.colors.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AvailabilityBadge extends StatelessWidget {
  const _AvailabilityBadge({
    required this.released,
    required this.previewAvailable,
    required this.available,
    required this.isShopAppearance,
    required this.shopAvailable,
    required this.current,
  });

  final bool released;
  final bool previewAvailable;
  final bool available;
  final bool isShopAppearance;
  final bool shopAvailable;
  final bool current;

  @override
  Widget build(BuildContext context) {
    if (!released && !previewAvailable && !current) {
      return const ComingSoonBadge();
    }
    final tokens = context.tokens;
    final qualificationUnknown = OverlayAppearanceQualification.unknownOf(
      context,
    );
    final color = current
        ? tokens.colors.stateAccent
        : !released
        ? tokens.colors.textSecondary
        : available
        ? tokens.colors.success
        : qualificationUnknown
        ? tokens.colors.textSecondary
        : tokens.colors.warning;
    final text = current
        ? _copy(context, 'overlay.workspace.appearance.inUse')
        : !released
        ? _copy(
            context,
            previewAvailable
                ? 'overlay.workspace.appearance.previewOnly'
                : 'overlay.workspace.appearance.inDevelopment',
          )
        : available
        ? _copy(context, 'overlay.workspace.appearance.available')
        : isShopAppearance
        ? _copy(
            context,
            shopAvailable
                ? 'overlay.workspace.appearance.availableAfterRedemption'
                : 'overlay.workspace.appearance.temporarilyUnavailable',
          )
        : qualificationUnknown
        ? _copy(context, 'overlay.workspace.appearance.qualificationUnknown')
        : _copy(context, 'overlay.workspace.appearance.requiresQualification');
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: tokens.space.sm,
        vertical: tokens.space.xs,
      ),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: tokens.shape.small,
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
      ),
    );
  }
}

class _AppearanceDetails extends StatelessWidget {
  const _AppearanceDetails({
    required this.appearance,
    required this.currentId,
    required this.busy,
    required this.onApply,
    required this.settings,
    this.configuration,
  });

  final OverlayWorkspaceAppearance? appearance;
  final String currentId;
  final bool busy;
  final ValueChanged<OverlayWorkspaceAppearance> onApply;
  final Widget settings;
  final Widget? configuration;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final selected = appearance;
    if (selected == null) return const SizedBox.shrink();
    final english = Localizations.localeOf(context).languageCode == 'en';
    final copyPrefix = _localizedAppearancePrefix(selected.id);
    final name = copyPrefix != null
        ? _copy(context, '$copyPrefix.name')
        : english
        ? selected.displayNameEn
        : selected.displayNameZh;
    final accentTrait = selected.id == 'Verdict' ? 'bloom' : 'signal';
    final traits = copyPrefix != null
        ? [
            _copy(context, '$copyPrefix.motion'),
            _copy(context, '$copyPrefix.$accentTrait'),
            _copy(context, '$copyPrefix.palette'),
          ]
        : english
        ? selected.traitsEn
        : selected.traitsZh;
    final current = currentId == selected.id;
    final entry = overlayAppearancesById[selected.id];
    final redeemable = entry?.entitlement != null && !selected.isAvailable;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StarBridgeSurface(
          role: SurfaceRole.raised,
          padding: EdgeInsets.all(tokens.space.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(name, style: Theme.of(context).textTheme.titleLarge),
              SizedBox(height: tokens.space.sm),
              Wrap(
                spacing: tokens.space.xs,
                runSpacing: tokens.space.xs,
                children: traits
                    .take(3)
                    .map((trait) => Chip(label: Text(trait)))
                    .toList(growable: false),
              ),
              SizedBox(height: tokens.space.md),
              _DetailLine(
                label: _copy(context, 'overlay.workspace.appearance.palette'),
                value: selected.locksTheme
                    ? _copy(
                        context,
                        'overlay.workspace.appearance.fixedPaletteShort',
                      )
                    : _copy(
                        context,
                        'overlay.workspace.appearance.flexiblePalette',
                      ),
              ),
              SizedBox(height: tokens.space.sm),
              _DetailLine(
                label: _copy(
                  context,
                  'overlay.workspace.appearance.transition',
                ),
                value: _copy(
                  context,
                  overlayVisorAppearances.contains(selected.id)
                      ? 'overlay.workspace.appearance.transition.${selected.id}'
                      : 'overlay.workspace.option.${selected.startupTransition}',
                ),
              ),
              SizedBox(height: tokens.space.md),
              if (redeemable)
                PointsShopAvailabilityBuilder(
                  builder: (context, available) => available
                      ? StarBridgeActionButton(
                          key: Key('overlay-appearance-redeem-${selected.id}'),
                          kind: StarBridgeActionKind.primary,
                          onActivate: (_) {
                            openPointsShop(context, focusItemId: entry!.itemId);
                          },
                          child: Text(
                            _copy(
                              context,
                              'overlay.workspace.appearance.redeem',
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                )
              else
                StarBridgeActionButton(
                  key: Key('overlay-appearance-apply-${selected.id}'),
                  kind: StarBridgeActionKind.primary,
                  onActivate:
                      busy ||
                          current ||
                          !selected.isReleased ||
                          !selected.isAvailable
                      ? null
                      : (_) => onApply(selected),
                  child: Text(
                    current
                        ? _copy(context, 'overlay.workspace.appearance.inUse')
                        : !selected.isReleased
                        ? _copy(
                            context,
                            'overlay.workspace.appearance.notReleased',
                          )
                        : selected.isAvailable
                        ? _copy(context, 'overlay.workspace.appearance.apply')
                        : OverlayAppearanceQualification.unknownOf(context)
                        ? _copy(
                            context,
                            'overlay.workspace.appearance.qualificationUnknown',
                          )
                        : _copy(
                            context,
                            'overlay.workspace.appearance.normalAccountLocked',
                          ),
                  ),
                ),
            ],
          ),
        ),
        if (current) ...[SizedBox(height: tokens.space.md), settings],
        ?configuration,
      ],
    );
  }
}

class _DetailLine extends StatelessWidget {
  const _DetailLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: tokens.colors.textSecondary),
          ),
        ),
        SizedBox(width: tokens.space.md),
        Flexible(child: Text(value, textAlign: TextAlign.end)),
      ],
    );
  }
}

String _copy(BuildContext context, String key) =>
    AppStrings.of(context).text(key);
