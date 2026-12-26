import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/window/menu_attention.dart';
import '../../platform/window/menu_toolbar_preferences.dart';
import '../localization/app_strings.dart';
import 'menu_all_tools_search.dart';
import 'menu_bridge_style.dart';
import 'menu_dock_capacity.dart';
import 'tools/menu_tool_descriptor.dart';
import 'tools/menu_tools.dart';

/// D378 / 方案 5.2: every tool in four groups plus the widget bar, with a
/// search box that takes typing as soon as the panel opens.
class MenuAllToolsPanel extends StatefulWidget {
  const MenuAllToolsPanel({
    super.key,
    required this.preferences,
    required this.capabilities,
    required this.onOpen,
    this.onPreferences,
    this.attention = const MenuAttention(),
    this.openPanels = const {},
    this.hudEnabled,
    this.hangarWidgetAvailable = false,
    this.hangarWidgetShown = false,
    this.onHangarWidget,
    this.dockLayout,
  });
  final MenuToolbarPreferences preferences;

  /// The toolbar's own split; computed here only when it is not known.
  final MenuDockLayout? dockLayout;
  final MenuToolCapabilities capabilities;
  final ValueChanged<String> onOpen;

  /// Pin or unpin; null when settings cannot be saved here.
  final ValueChanged<MenuToolbarPreferences>? onPreferences;
  final MenuAttention attention;
  final Set<String> openPanels;
  final bool? hudEnabled;
  final bool hangarWidgetAvailable, hangarWidgetShown;
  final ValueChanged<bool>? onHangarWidget;

  @override
  State<MenuAllToolsPanel> createState() => _MenuAllToolsPanelState();
}

class _MenuAllToolsPanelState extends State<MenuAllToolsPanel> {
  final _query = TextEditingController();
  final _search = FocusNode(debugLabel: 'menu-all-tools-search');
  String? _notice;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _search.requestFocus();
    });
  }

  @override
  void dispose() {
    _query.dispose();
    _search.dispose();
    super.dispose();
  }

  String _t(String key) => AppStrings.of(context).text(key);

  /// Opening a tool folds the panel away in the same frame; give the search
  /// field's focus back first so nothing reads a focus whose field is gone.
  void _open(String id) {
    _search.unfocus();
    widget.onOpen(id);
  }

  bool _pinned(String id) =>
      widget.preferences.order.contains(id) &&
      !widget.preferences.hidden.contains(id);

  void _togglePin(String id, MenuDockLayout layout) {
    final prefs = widget.preferences;
    if (_pinned(id)) {
      widget.onPreferences?.call(prefs.copyWith(hidden: [...prefs.hidden, id]));
      setState(() => _notice = null);
      return;
    }
    if (layout.full) {
      setState(() => _notice = _t('menu.allTools.full'));
      return;
    }
    widget.onPreferences?.call(
      prefs.copyWith(
        order: prefs.order.contains(id) ? prefs.order : [...prefs.order, id],
        hidden: prefs.hidden.where((item) => item != id).toList(),
      ),
    );
    setState(() => _notice = null);
  }

  /// One plain sentence; empty when there is nothing live to say (方案 5.2).
  String _status(MenuToolDescriptor tool) {
    if (!tool.canOpen(widget.capabilities)) {
      final signedIn = MenuToolCapabilities(
        features: true,
        localTools: widget.capabilities.localTools,
        hangar: widget.capabilities.hangar,
        comms: true,
        relayPages: widget.capabilities.relayPages,
      );
      return tool.canOpen(signedIn)
          ? _t('menu.allTools.signIn')
          : _t('menu.allTools.unavailable');
    }
    if (tool.id == 'hud') {
      return widget.hudEnabled == true ? _t('menu.allTools.on') : '';
    }
    final count = widget.attention.count(tool.id);
    if (count > 0) {
      return _t('menu.toolbar.attention').replaceAll('{count}', '$count');
    }
    return widget.openPanels.contains(tool.id)
        ? _t('menu.allTools.opened')
        : '';
  }

  KeyEventResult _onSearchKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape &&
        _query.text.isNotEmpty) {
      _query.clear();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      node.nextFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    // Split the current preferences: the dock reports its layout during
    // layout, a phase after this build, so its split can be one pin behind.
    final layout = MenuDockLayout.of(
      widget.preferences,
      widget.capabilities,
      menuScreenWidth(context),
      rowLimit: widget.dockLayout?.rowLimit,
    );
    final query = _query.text;
    bool matches(MenuToolDescriptor tool) => menuToolMatches(
      query,
      id: tool.id,
      title: _t(tool.titleKey),
      keywords: tool.keywords,
    );
    final visible = [
      for (final tool in menuTools)
        if ((!tool.hideWhenUnavailable || tool.canOpen(widget.capabilities)) &&
            matches(tool))
          tool,
    ];
    final widgetMatches =
        widget.hangarWidgetAvailable &&
        menuToolMatches(
          query,
          id: 'execHangarWidget',
          title: _t('execHangar.widgetSettings'),
          keywords: menuHangarWidgetKeywords,
        );
    final sections = <(String, List<Widget>)>[];
    if (query.isEmpty) {
      final overflow = [for (final id in layout.overflow) ?menuToolsById[id]];
      if (overflow.isNotEmpty) {
        sections.add((
          _t('menu.allTools.overflow'),
          [for (final tool in overflow) _tile(tool, layout)],
        ));
      }
      for (final group in MenuToolGroup.values) {
        final tools = [
          for (final tool in visible)
            if (tool.group == group && !layout.overflow.contains(tool.id)) tool,
        ];
        if (tools.isNotEmpty) {
          sections.add((
            _t('menu.allTools.group.${group.name}'),
            [for (final tool in tools) _tile(tool, layout)],
          ));
        }
      }
      if (widgetMatches) {
        sections.add((_t('menu.allTools.group.widgets'), [_widgetTile()]));
      }
    } else {
      final found = [
        for (final tool in visible) _tile(tool, layout),
        if (widgetMatches) _widgetTile(),
      ];
      sections.add((
        _t('menu.allTools.found').replaceAll('{count}', '${found.length}'),
        found,
      ));
    }
    final total = menuTools
        .where((t) => !t.hideWhenUnavailable || t.canOpen(widget.capabilities))
        .length;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        key: const ValueKey('menu-all-tools-panel'),
        decoration: BoxDecoration(
          // A reading surface like the windows, so the chrome behind it does
          // not show through.
          color: (ink.light ? ink.window : ink.surface).withValues(alpha: 1),
          // D1052 通透: a plate with round corners; no rule on top, no
          // shadow. It stays opaque because it lies over the menu's own text.
          borderRadius: BorderRadius.circular(BridgeRadius.window),
          border: Border.all(color: ink.edge),
        ),
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
        child: FocusTraversalGroup(
          policy: ReadingOrderTraversalPolicy(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _searchField(ink, query.isEmpty ? total : null),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (title, tiles) in sections) ...[
                        _groupHeader(title, ink),
                        if (tiles.isEmpty)
                          BridgeCaption(_t('menu.allTools.none'))
                        else
                          LayoutBuilder(
                            builder: (context, box) {
                              final columns = box.maxWidth >= 900
                                  ? 4
                                  : box.maxWidth >= 640
                                  ? 3
                                  : 2;
                              final width =
                                  (box.maxWidth - 8 * (columns - 1)) / columns;
                              return Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final tile in tiles)
                                    SizedBox(width: width, child: tile),
                                ],
                              );
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              ),
              if (_notice case final notice?)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: BridgeCaption(
                    notice,
                    key: const ValueKey('menu-all-tools-notice'),
                    color: ink.amber,
                  ),
                ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 22,
                runSpacing: 4,
                children: [
                  for (final key in const ['open', 'pin', 'keys', 'order'])
                    BridgeCaption(_t('menu.allTools.foot.$key')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _searchField(MenuBridgeColors ink, int? total) => DecoratedBox(
    decoration: BoxDecoration(
      color: ink.field,
      borderRadius: BorderRadius.circular(BridgeRadius.plate),
      border: Border.all(color: ink.edge),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        children: [
          MenuGlyphView(MenuGlyph.search, size: 20, color: ink.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Focus(
              onKeyEvent: _onSearchKey,
              skipTraversal: true,
              child: TextField(
                key: const ValueKey('menu-all-tools-search'),
                controller: _query,
                focusNode: _search,
                style: TextStyle(fontSize: 15, color: ink.text),
                cursorColor: ink.blue,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: _t('menu.allTools.search'),
                  hintStyle: TextStyle(fontSize: 15, color: ink.muted),
                ),
                onSubmitted: (_) {
                  final first = menuTools.where(
                    (tool) =>
                        tool.canOpen(widget.capabilities) &&
                        menuToolMatches(
                          _query.text,
                          id: tool.id,
                          title: _t(tool.titleKey),
                          keywords: tool.keywords,
                        ),
                  );
                  if (_query.text.isNotEmpty && first.isNotEmpty) {
                    _open(first.first.id);
                  }
                },
              ),
            ),
          ),
          BridgeCaption(
            total == null
                ? _t('menu.allTools.escHint')
                : _t('menu.allTools.count').replaceAll('{count}', '$total'),
          ),
        ],
      ),
    ),
  );

  Widget _groupHeader(String title, MenuBridgeColors ink) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Row(
      children: [
        // D1040 甲: the heading stands on spacing, no trailing rule.
        BridgeCaption(title),
      ],
    ),
  );

  Widget _tile(MenuToolDescriptor tool, MenuDockLayout layout) {
    final canOpen = tool.canOpen(widget.capabilities);
    final pinned = _pinned(tool.id);
    return _MenuAllToolsTile(
      key: ValueKey('menu-all-tools-${tool.id}'),
      glyph: tool.icon,
      title: _t(tool.titleKey),
      status: _status(tool),
      live: canOpen && (tool.id == 'hud' ? widget.hudEnabled == true : false),
      warn: !canOpen,
      enabled: canOpen,
      corner: pinned ? _t('menu.allTools.pinned') : null,
      hoverCorner: tool.id == 'hud' || widget.onPreferences == null
          ? null
          : _t(pinned ? 'menu.allTools.unpin' : 'menu.allTools.pin'),
      onCorner: tool.id == 'hud' || widget.onPreferences == null
          ? null
          : () => _togglePin(tool.id, layout),
      onPressed: canOpen ? () => _open(tool.id) : null,
    );
  }

  Widget _widgetTile() {
    final shown = widget.hangarWidgetShown;
    final toggle = widget.onHangarWidget == null
        ? null
        : () => widget.onHangarWidget!(!shown);
    return _MenuAllToolsTile(
      key: const ValueKey('menu-all-tools-execHangarWidget'),
      glyph: MenuGlyph.ship,
      title: _t('execHangar.widgetSettings'),
      status: _t('menu.allTools.widgetPlace'),
      live: false,
      warn: false,
      enabled: toggle != null,
      corner: shown ? _t('menu.allTools.widgetShown') : null,
      hoverCorner: toggle == null
          ? null
          : _t(
              shown ? 'menu.allTools.widgetRemove' : 'menu.allTools.widgetAdd',
            ),
      onCorner: toggle,
      onPressed: toggle,
    );
  }
}

class _MenuAllToolsTile extends StatefulWidget {
  const _MenuAllToolsTile({
    super.key,
    required this.glyph,
    required this.title,
    required this.status,
    required this.live,
    required this.warn,
    required this.enabled,
    required this.corner,
    required this.hoverCorner,
    required this.onCorner,
    required this.onPressed,
  });
  final MenuGlyph glyph;
  final String title, status;
  final bool live, warn, enabled;
  final String? corner, hoverCorner;
  final VoidCallback? onCorner, onPressed;
  @override
  State<_MenuAllToolsTile> createState() => _MenuAllToolsTileState();
}

class _MenuAllToolsTileState extends State<_MenuAllToolsTile> {
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final ink = MenuBridgeColors.of(context);
    final text = widget.enabled ? ink.text : ink.muted;
    final corner = _hover && widget.hoverCorner != null
        ? widget.hoverCorner
        : widget.corner;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: ink.raised,
                borderRadius: BorderRadius.circular(BridgeRadius.plate),
              ),
            ),
          ),
          BridgeMenuAction(
            label: widget.status.isEmpty
                ? widget.title
                : '${widget.title} · ${widget.status}',
            selected: _hover && widget.enabled,
            onPressed: widget.onPressed,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                MenuGlyphView(widget.glyph, size: 26, color: text),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 64),
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: text,
                          ),
                        ),
                      ),
                      Text(
                        // An empty status keeps the row height (方案 5.2).
                        widget.status.isEmpty ? ' ' : widget.status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: widget.warn
                              ? ink.amber
                              : widget.live
                              ? ink.green
                              : ink.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (corner != null)
            PositionedDirectional(
              top: 4,
              end: 4,
              child: _hover && widget.onCorner != null
                  ? BridgeMenuAction(
                      key: const ValueKey('menu-all-tools-corner'),
                      label: corner,
                      onPressed: widget.onCorner,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        corner,
                        style: TextStyle(fontSize: 11.5, color: ink.blue),
                      ),
                    )
                  : Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 2,
                      ),
                      child: Text(
                        corner,
                        style: TextStyle(fontSize: 11.5, color: ink.muted),
                      ),
                    ),
            ),
        ],
      ),
    );
  }
}
