import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_select_form_field.dart';
import '../../features/overlay_settings/overlay_workspace_group_navigation.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../features/settings/v2/settings_layout.dart';
import '../../features/settings/v2/settings_search_field.dart';
import 'menu_overlay_locale.dart';
import 'menu_settings_search.dart';
import 'menu_workspace_controller.dart';

class MenuSettingsNavigation extends StatefulWidget {
  const MenuSettingsNavigation({
    required this.groups,
    required this.externalBrowser,
    required this.workspace,
    super.key,
  });

  final Map<MenuSettingsGroup, List<Widget>> groups;
  final bool externalBrowser;
  final MenuWorkspaceController workspace;

  @override
  State<MenuSettingsNavigation> createState() => _MenuSettingsNavigationState();
}

class _MenuSettingsNavigationState extends State<MenuSettingsNavigation> {
  final _scroll = ScrollController();
  final _query = TextEditingController();
  final _search = FocusNode();
  final _content = FocusNode();
  final _anchors = {
    for (final group in MenuSettingsGroup.values) group: GlobalKey(),
  };
  List<MenuSettingsGroup> _visible = const [];
  MenuSettingsGroup? _selected;
  String _text = '';

  @override
  void initState() {
    super.initState();
    _query.addListener(_filter);
    _scroll.addListener(_track);
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    _content.dispose();
    _scroll.dispose();
    _query.dispose();
    _search.dispose();
    super.dispose();
  }

  // The panel scope itself can own focus after a move or reactivation.
  // Its title bar and resize handles are siblings of the settings body.
  KeyEventResult _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return KeyEventResult.ignored;
    final workspace = widget.workspace;
    if (workspace.isOpen('settings')) {
      if (!workspace.panelsVisible ||
          workspace.activeId != 'settings' ||
          !(_content.enclosingScope?.hasFocus ?? false)) {
        return KeyEventResult.ignored;
      }
    } else if (!_content.hasFocus) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (const SingleActivator(
      LogicalKeyboardKey.keyF,
      control: true,
    ).accepts(event, keyboard)) {
      _search.requestFocus();
      return KeyEventResult.handled;
    }
    if (_query.text.isNotEmpty &&
        const SingleActivator(LogicalKeyboardKey.escape)
            .accepts(event, keyboard)) {
      _query.clear();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _filter() {
    if (_text == _query.text) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _text = _query.text;
      _selected = null;
    });
  }

  void _select(MenuSettingsGroup group) {
    if (_selected != group) setState(() => _selected = group);
  }

  void _jump(String id) {
    final group = MenuSettingsGroup.values.byName(id);
    final target = _anchors[group]!.currentContext?.findRenderObject();
    if (target == null || !_scroll.hasClients || !_visible.contains(group)) {
      return;
    }
    _scroll.position.ensureVisible(target);
    if (group == _visible.first) _scroll.jumpTo(0);
    _select(group);
  }

  void _track() {
    if (_visible.isEmpty) return;
    final p = _scroll.position;
    if (p.extentAfter < .5 && p.pixels > 0) {
      _select(_visible.last);
      return;
    }
    var current = _visible.first;
    for (final group in _visible) {
      final box =
          _anchors[group]!.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) break;
      final top = RenderAbstractViewport.of(box)
          .getOffsetToReveal(box, 0)
          .offset;
      if (top > p.pixels + 1) break;
      current = group;
    }
    _select(current);
  }

  Widget _controls(bool narrow, double height) {
    final tokens = context.tokens;
    final space = tokens.space;
    final category = menuText(context, 'menu.workspace.category');
    final ids = [for (final group in _visible) group.name];
    String label(String id) =>
        MenuSettingsGroup.values.byName(id).label(context);
    final search = SettingsSearchField(
      controller: _query,
      focusNode: _search,
      handleEscape: false,
    );
    return ColoredBox(
      color: narrow ? Colors.transparent : tokens.surfaces.navigation.fill,
      child: Padding(
        padding: narrow
            ? const EdgeInsets.fromLTRB(8, 8, 8, 0)
            : EdgeInsets.fromLTRB(space.md, space.lg, space.md, space.md),
        child: Flex(
          direction: narrow ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: narrow
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.stretch,
          children: [
            if (!narrow && height >= 152) ...[
              Padding(
                padding: EdgeInsetsDirectional.only(start: space.xs),
                child: Semantics(
                  header: true,
                  child: Text(
                    menuText(context, 'settings.title'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
              ),
              SizedBox(height: space.md),
            ],
            Flexible(flex: narrow ? 1 : 0, fit: FlexFit.tight, child: search),
            if (_selected case final selected?) ...[
              SizedBox(width: 8, height: space.md),
              Expanded(
                child: narrow
                    ? StarBridgeSelectFormField<String>(
                        key: ValueKey('menu-local-section-${selected.name}'),
                        identity: 'menu-local-section',
                        controlKey: const Key('menu-local-section-command'),
                        semanticLabel: category,
                        initialValue: selected.name,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          isDense: true,
                          contentPadding: EdgeInsets.all(6),
                        ),
                        items: [
                          for (final id in ids)
                            DropdownMenuItem(
                              value: id,
                              child: Text(
                                label(id),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (id) {
                          if (id != null) _jump(id);
                        },
                      )
                    : OverlayWorkspaceGroupNavigation(
                        keyPrefix: 'menu-local',
                        selected: selected.name,
                        groups: ids,
                        label: label,
                        icon: (id) => MenuSettingsGroup.values.byName(id).icon,
                        settingsRail: true,
                        onSelected: _jump,
                      ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _body(double width) {
    final space = context.tokens.space;
    return SingleChildScrollView(
      key: const Key('menu-local-settings-body'),
      controller: _scroll,
      padding: width >= 960
          ? settingsPagePadding
          : EdgeInsets.symmetric(horizontal: space.md, vertical: space.lg),
      child: Align(
        alignment: AlignmentDirectional.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: settingsContentMaxWidth),
          child: ListTileTheme.merge(
            minTileHeight: settingsRowMinHeight,
            titleTextStyle: Theme.of(context).textTheme.bodyLarge,
            subtitleTextStyle: Theme.of(context).textTheme.bodySmall,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_visible.isEmpty)
                  Center(
                    child: Column(
                      children: [
                        Text(
                          menuText(context, 'menu.overlay.settings.noMatch'),
                        ),
                        const SizedBox(height: 8),
                        StarBridgeActionButton(
                          onActivate: (_) => _query.clear(),
                          child: Text(
                            menuText(context, 'settings.search.clear'),
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final entry in widget.groups.entries)
                  Visibility(
                    key: ValueKey(entry.key),
                    maintainState: true,
                    visible: _visible.contains(entry.key),
                    child: Padding(
                      padding: EdgeInsets.only(
                        top: entry.key == _visible.firstOrNull ? 0 : space.xl,
                      ),
                      child: SettingsGroup(
                        key: _anchors[entry.key],
                        title: entry.key.label(context),
                        rows: [
                          for (final block in entry.value)
                            ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: settingsRowMinHeight,
                              ),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: space.md,
                                  vertical: 12,
                                ),
                                child: block,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _text.trim().toLowerCase();
    _visible = [
      for (final group in widget.groups.keys)
        if (group.matches(
          context,
          query,
          externalBrowser: widget.externalBrowser,
        ))
          group,
    ];
    if (!_visible.contains(_selected)) _selected = _visible.firstOrNull;
    return Focus(
      focusNode: _content,
      autofocus: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 600;
          // Keep both subtrees mounted when resizing across the breakpoint.
          return Flex(
            direction: narrow ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: narrow
                    ? null
                    : box.maxWidth < 960
                    ? 196
                    : 232,
                child: _controls(narrow, box.maxHeight),
              ),
              if (!narrow)
                VerticalDivider(width: context.tokens.stroke.hairline),
              Expanded(
                key: const Key('menu-settings-content'),
                child: _body(box.maxWidth),
              ),
            ],
          );
        },
      ),
    );
  }
}
