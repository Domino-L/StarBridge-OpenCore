import 'package:flutter/material.dart';

import '../../design_system/brand/brand_lockup.dart';
import '../../design_system/brand/brand_lockup_spec.dart';
import 'menu_bridge_style.dart';
import 'menu_chrome_hint.dart';
import 'menu_native_popup.dart';
import 'menu_dock_capacity.dart';
import 'menu_dock_label.dart';
import 'tools/menu_tools.dart';
import 'tools/menu_tool_descriptor.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../platform/window/menu_toolbar_preferences.dart';
import '../localization/app_strings.dart';
import '../shell/widgets/attention_badge.dart';
import '../../platform/window/menu_attention.dart';

double _labelWidth(double cellWidth, EdgeInsets padding) =>
    cellWidth - padding.horizontal;

/// One brand-bearing rail. Open and foreground are independent window states.
class BridgePreviewDock extends StatelessWidget {
  const BridgePreviewDock({
    super.key,
    required this.selected,
    required this.onToggle,
    this.openPanels = const {},
    this.featuresEnabled = false,
    this.localToolsEnabled = false,
    this.onRecover,
    this.preferences = const MenuToolbarPreferences(),
    this.attention = const MenuAttention(),
    this.hudBusy = false,
    this.execHangarEnabled = false,
    this.relayPages = const {},
    this.recoveryIdentities = const {},
    this.allToolsOpen = false,
    this.onAllTools,
    this.allToolsLink,
    this.onLayout,
  });
  final String? selected;
  final ValueChanged<String> onToggle;
  final ValueChanged<String>? onRecover;
  final Set<String> openPanels;
  final bool featuresEnabled;
  final bool localToolsEnabled;
  final MenuToolbarPreferences preferences;
  final MenuAttention attention;
  final bool hudBusy;
  final bool execHangarEnabled;

  /// Client pages the menu can show now (they need the page relay).
  final Set<String> relayPages;

  /// Opaque current panel leases, supplied by the workspace; never persisted.
  final Map<String, Object> recoveryIdentities;

  /// D378: the fixed last cell. It can never be unpinned or hidden.
  final bool allToolsOpen;
  final VoidCallback? onAllTools;

  /// The all-tools panel follows this anchor (above or below the toolbar).
  final LayerLink? allToolsLink;

  /// The split this frame used, so the all-tools panel lists exactly the
  /// tools the toolbar could not show.
  final ValueChanged<MenuDockLayout>? onLayout;
  int count(String panel) =>
      preferences.showUnreadBadges ? attention.count(panel) : 0;
  String label(BuildContext context, String panel) {
    final strings = AppStrings.of(context);
    final title = strings.text(menuToolsById[panel]!.titleKey);
    return count(panel) == 0
        ? title
        : '$title · ${strings.text('menu.toolbar.attention').replaceAll('{count}', '${count(panel)}')}';
  }

  String _dockTitle(BuildContext context, MenuToolDescriptor tool) {
    final strings = AppStrings.of(context);
    if (preferences.density == 'compact') {
      final key = tool.shortTitleKey;
      final short = strings.text(key);
      if (short != key && short.isNotEmpty) return short;
    }
    return strings.text(tool.titleKey);
  }

  MenuToolCapabilities get _capabilities => MenuToolCapabilities(
    features: featuresEnabled,
    localTools: localToolsEnabled,
    hangar: execHangarEnabled,
    relayPages: relayPages,
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final layout = MenuDockLayout.of(
        preferences,
        _capabilities,
        menuScreenWidth(context),
        rowLimit: box.maxWidth,
      );
      onLayout?.call(layout);
      return _build(context, layout);
    },
  );

  Widget _build(BuildContext context, MenuDockLayout layout) {
    final cellWidth = menuDockCellWidth(preferences.density);
    final padding = EdgeInsets.symmetric(
      vertical: preferences.density == 'compact' ? 10 : 16,
      horizontal: 4,
    );
    final allTitle = AppStrings.of(context).text('menu.allTools.title');
    final labels = <String, DockLabelMetrics>{};
    DockLabelMetrics? allLabel;
    var lines = 1;
    if (preferences.labels != 'iconsOnly') {
      final width = _labelWidth(cellWidth, padding);
      final baseStyle = DefaultTextStyle.of(context).style;
      final direction = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final locale = Localizations.maybeLocaleOf(context);
      DockLabelMetrics measure(String title) => MenuDockLabel.measure(
        title,
        width: width,
        baseStyle: baseStyle,
        direction: direction,
        scaler: scaler,
        locale: locale,
      );

      allLabel = measure(allTitle);
      lines = allLabel.lines;
      for (final (panel, tool, _) in layout.shown) {
        final metrics = measure(_dockTitle(context, tool));
        labels[panel] = metrics;
        if (metrics.lines > lines) lines = metrics.lines;
      }
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 920),
            child: Row(
              children: [
                Expanded(
                  child: Divider(
                    color: MenuBridgeColors.of(context).line,
                    endIndent: 18,
                  ),
                ),
                const BrandLockup(scale: BrandLockupScale.navigationExpanded),
                Expanded(
                  child: Divider(
                    color: MenuBridgeColors.of(context).line,
                    indent: 18,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _anchor(
            DecoratedBox(
              // D1040 甲: a rounded strip with a soft edge, no base rule.
              decoration: BoxDecoration(
                color: BridgeInk.dockFill,
                borderRadius: BorderRadius.circular(BridgeRadius.window),
                border: Border.all(color: MenuBridgeColors.of(context).edge),
              ),
              child: KeyedSubtree(
                key: const ValueKey('menu-visual-dock'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final (panel, tool, canOpen) in layout.shown) ...[
                      SizedBox(
                        width: cellWidth,
                        child: MenuNativePopup(
                          identity: recoveryIdentities[panel] ?? panel,
                          contextMenu: true,
                          enabled:
                              panel != 'hud' &&
                              openPanels.contains(panel) &&
                              onRecover != null,
                          label: AppStrings.of(context)
                              .text('menu.overlay.window.recover'),
                          entries: [
                            StarBridgeMenuEntry(
                              id: 'recover',
                              label: AppStrings.of(context)
                                  .text('menu.overlay.window.recover'),
                              child: Text(
                                AppStrings.of(context)
                                    .text('menu.overlay.window.recover'),
                              ),
                              onActivate: (_) {
                                if (context.mounted &&
                                    panel != 'hud' &&
                                    openPanels.contains(panel) &&
                                    onRecover != null) {
                                  onRecover!(panel);
                                }
                              },
                            ),
                          ],
                          builder: (context, controller, focus, toggle) =>
                              _DockContextFocus(
                                key: ValueKey('menu-context-focus-$panel'),
                                node: focus,
                                primaryEnabled: canOpen,
                                contextEnabled:
                                    panel != 'hud' &&
                                    openPanels.contains(panel) &&
                                    onRecover != null,
                                child: Builder(
                                  builder: (context) => DecoratedBox(
                                    // A cell that cannot open still shows
                                    // keyboard focus: a whole round ring.
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(
                                        BridgeRadius.control,
                                      ),
                                      border:
                                          !canOpen && Focus.of(context).hasFocus
                                          ? Border.all(
                                              color: MenuBridgeColors.of(
                                                context,
                                              ).blue,
                                            )
                                          : null,
                                    ),
                                    child: GestureDetector(
                                      excludeFromSemantics: true,
                                      onSecondaryTapDown: (_) =>
                                          toggle(InteractionSource.pointer),
                                      child: MenuChromeHint(
                                        visible: !controller.isOpen,
                                        message: label(context, panel),
                                        child: BridgeMenuAction(
                                          focusNode: canOpen ? focus : null,
                                          key: ValueKey(
                                            'menu-tool-${tool.icon.name}',
                                          ),
                                          label: label(context, panel),
                                          selected: selected == panel,
                                          onPressed: canOpen
                                              ? () => onToggle(panel)
                                              : null,
                                          padding: padding,
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              AttentionIconBadge(
                                                key: ValueKey(
                                                  'menu-attention-$panel',
                                                ),
                                                count: count(panel),
                                                child: MenuGlyphView(
                                                  tool.icon,
                                                  size: 27,
                                                  color: selected == panel
                                                      ? BridgeInk.blue
                                                      : BridgeInk.text,
                                                ),
                                              ),
                                              if (labels[panel] case final m?) ...[
                                                const SizedBox(height: 9),
                                                MenuDockLabel(
                                                  m,
                                                  lines: lines,
                                                ),
                                              ],
                                              const SizedBox(height: 5),
                                              Container(
                                                key: ValueKey(
                                                  'menu-open-${tool.icon.name}',
                                                ),
                                                // D1040 甲: an open window
                                                // is a small dot, not a bar.
                                                width: 4,
                                                height: 4,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color:
                                                      openPanels.contains(panel)
                                                      ? BridgeInk.blue
                                                      : Colors.transparent,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ),
                      ),
                    ],
                    _AllToolsCell(
                      width: cellWidth,
                      padding: padding,
                      title: allTitle,
                      metrics: allLabel,
                      lines: lines,
                      open: allToolsOpen,
                      more: layout.overflow.length,
                      onPressed: onAllTools,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _anchor(Widget child) => allToolsLink == null
      ? child
      : CompositedTransformTarget(link: allToolsLink!, child: child);

  Iterable<(String, MenuToolDescriptor, bool)> get orderedTools sync* {
    for (final id in preferences.order) {
      final tool = menuToolsById[id];
      if (tool == null || preferences.hidden.contains(id)) continue;
      final canOpen = tool.canOpen(_capabilities);
      if (!tool.hideWhenUnavailable || canOpen) {
        yield (tool.id, tool, canOpen);
      }
    }
  }
}

/// Keep an independently available context action keyboard-reachable when its
/// primary command changes availability. The anchor node migrates between the
/// original button and this fallback; restore only focus that it already held.
class _DockContextFocus extends StatefulWidget {
  const _DockContextFocus({
    required this.node,
    required this.primaryEnabled,
    required this.contextEnabled,
    required this.child,
    super.key,
  });
  final FocusNode node;
  final bool primaryEnabled, contextEnabled;
  final Widget child;
  @override
  State<_DockContextFocus> createState() => _DockContextFocusState();
}

class _DockContextFocusState extends State<_DockContextFocus> {
  int _generation = 0;
  @override
  void didUpdateWidget(_DockContextFocus old) {
    super.didUpdateWidget(old);
    final generation = ++_generation;
    if (old.node == widget.node &&
        old.primaryEnabled != widget.primaryEnabled &&
        widget.node.hasFocus &&
        (widget.primaryEnabled || widget.contextEnabled)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            generation == _generation &&
            widget.node.context != null &&
            (widget.primaryEnabled || widget.contextEnabled)) {
          widget.node.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: widget.primaryEnabled ? null : widget.node,
    canRequestFocus: !widget.primaryEnabled && widget.contextEnabled,
    skipTraversal: widget.primaryEnabled,
    child: widget.child,
  );
}

/// “全部工具”: always last, never hidden. The badge counts pinned tools that
/// do not fit on this screen (方案 5.1).
class _AllToolsCell extends StatelessWidget {
  const _AllToolsCell({
    required this.width,
    required this.padding,
    required this.title,
    required this.metrics,
    required this.lines,
    required this.open,
    required this.more,
    required this.onPressed,
  });
  final double width;
  final EdgeInsets padding;
  final String title;
  final DockLabelMetrics? metrics;
  final int lines;
  final bool open;
  final int more;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final label = more == 0
        ? title
        : '$title · ${strings.text('menu.allTools.more').replaceAll('{count}', '$more')}';
    final ink = MenuBridgeColors.of(context);
    final cell = SizedBox(
      width: width,
      child: MenuChromeHint(
        visible: true,
        message: label,
        child: BridgeMenuAction(
          key: const ValueKey('menu-tool-allTools'),
          label: label,
          selected: open,
          onPressed: onPressed,
          padding: padding,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  MenuGlyphView(
                    MenuGlyph.grid,
                    size: 27,
                    color: open ? ink.blue : ink.text,
                  ),
                  if (more > 0)
                    PositionedDirectional(
                      top: -6,
                      start: 20,
                      child: DecoratedBox(
                        key: const ValueKey('menu-all-tools-more'),
                        decoration: BoxDecoration(
                          color: ink.amber,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            '+$more',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: ink.onAccent,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (metrics case final labelMetrics?) ...[
                const SizedBox(height: 9),
                MenuDockLabel(labelMetrics, lines: lines),
              ],
              // Same height as a tool cell's gap plus its open dot.
              const SizedBox(height: 9),
            ],
          ),
        ),
      ),
    );
    return cell;
  }
}
