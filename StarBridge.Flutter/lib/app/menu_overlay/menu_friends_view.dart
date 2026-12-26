import '../../shared/relay_service_banner.dart';
import 'menu_overlay_locale.dart';
import '../../design_system/components/starbridge_avatar.dart';
import '../../shared/auxiliary_window_memory.dart';

import 'package:flutter/material.dart';

import '../../design_system/styles/future_restraint_style.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../shell/chrome/presence_color.dart';

import 'menu_bridge_style.dart';
import 'menu_loading.dart';
import 'menu_friend_row.dart';
import 'menu_friends_controls.dart';
import 'menu_friends_projection.dart';

export 'menu_friends_projection.dart' show MenuFriend, MenuFriendsView;

// The menu keeps its dark surface even in a light client. Reuse the client's
// dark status tokens and mapping, never the menu's decorative cyan palette.
final _presenceColors = FutureRestraintStyle.resolve(AppearanceMode.dark)
    .colors;
Color menuPresenceColor(String presence, {BuildContext? context}) {
  final colors = context == null
      ? _presenceColors
      : Theme.of(context).extension<StarBridgeTokens>()?.colors ??
            _presenceColors;
  return switch (presence) {
    'inGame' ||
    'online' ||
    'away' ||
    'offline' => presenceColor(colors, 'presence.$presence'),
    'invisible' => colors.offline,
    'manualOffline' => colors.danger,
    _ => context == null ? BridgeInk.muted : MenuBridgeColors.of(context).muted,
  };
}

/// Display capabilities only; the primary engine revalidates every command.
class MenuFriendsPanel extends StatefulWidget {
  const MenuFriendsPanel({
    super.key,
    required this.view,
    required this.onClose,
    this.onProfile,
    this.embedded = false,
    this.inWindow = false,
    this.compact,
    this.onAction,
    this.onChat,
    this.sort = 'onlineFirst',
  });
  final MenuFriendsView view;
  final VoidCallback onClose;
  final ValueChanged<String>? onProfile;
  final ValueChanged<String>? onChat;
  final bool embedded;

  /// True only in the friends small window: its right-click menus close when
  /// the window stops being active. The game menu (also embedded) keeps it off.
  final bool inWindow;

  /// Compact roster rows (about 34 px) shared by the small window and the
  /// game menu. Defaults to [inWindow].
  final bool? compact;
  final String sort;
  final void Function(String action, String key, String value)? onAction;
  @override
  State<MenuFriendsPanel> createState() => _MenuFriendsPanelState();
}

class _MenuFriendsPanelState extends State<MenuFriendsPanel> {
  bool get _compact => widget.compact ?? widget.inWindow;
  AuxiliaryWindowMemory? _windowMemory;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final memory = AuxiliaryWindowScope.maybeOf(context);
    if (identical(memory, _windowMemory)) return;
    _windowMemory?.remove(this);
    _windowMemory = memory;
    offline = memory?.values['friendsOffline'] as bool? ?? true;
    memory?.blockers[this] = () => query.isNotEmpty;
    memory?.readers[this] = () {
      memory.values['friendsOffline'] = offline;
    };
  }

  @override
  void dispose() {
    _windowMemory?.remove(this);
    super.dispose();
  }

  MenuBridgeColors get ink => MenuBridgeColors.of(context);
  Color _statusColor(String value) =>
      menuPresenceColor(value, context: context);

  String query = '';
  bool offline = true;
  // The controls move between the pinned and scrolled layouts as the window
  // height crosses 440; a global key keeps the open filter and its text.
  var _controlsKey = GlobalKey();
  @override
  void didUpdateWidget(MenuFriendsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view.section != widget.view.section ||
        oldWidget.view.scope != widget.view.scope) {
      query = '';
      if (oldWidget.view.scope != widget.view.scope) _controlsKey = GlobalKey();
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final stale = RelayService.presence.blocked || RelayService.friends.blocked;
    final onlineCount = stale
        ? 0
        : view.rows
              .where((r) => ['online', 'inGame', 'away'].contains(r.presence))
              .length;
    final ordered = view.rows.indexed.toList();
    if (view.section == 'friends') {
      int rank(String presence) => switch (presence) {
        'inGame' => 0,
        'online' => 1,
        'away' => 2,
        _ => 3,
      };
      ordered.sort((a, b) {
        final status = stale || widget.sort == 'alphabetical'
            ? 0
            : rank(a.$2.presence).compareTo(rank(b.$2.presence));
        if (status != 0) return status;
        final name = a.$2.name.toLowerCase().compareTo(b.$2.name.toLowerCase());
        return name != 0 ? name : a.$1.compareTo(b.$1);
      });
    }
    // The local filter matches callsign and game ID.
    final needle = query.trim().toLowerCase();
    final rows = ordered
        .map((entry) => entry.$2)
        .where(
          (r) =>
              needle.isEmpty ||
              r.name.toLowerCase().contains(needle) ||
              (view.gameIds[r.key]?.toLowerCase().contains(needle) ?? false),
        );
    bool offlineRow(MenuFriend r) =>
        (r.presence == 'offline' || r.presence == 'unknown') &&
        !view.kept.contains(r.key);
    final showControls = view.interactive && widget.onAction != null;
    final showSanction = showControls && view.sanction != null;
    final content = <Widget>[
      if (stale)
        const RelayServiceBanner([RelayService.friends, RelayService.presence]),
      if (!widget.embedded)
        Row(
          children: [
            Expanded(
              child: Text(
                menuText(context, 'menu.tools.friends'),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            if (view.state == 'ready' && !view.refreshing && onlineCount > 0)
              BridgeCaption(
                menuText(context, 'menu.overlay.friends.onlineCount', {
                  'count': onlineCount,
                }),
              ),
            BridgeMenuAction(
              key: ValueKey('menu-panel-close'),
              label: menuText(context, 'menu.overlay.friends.close'),
              onPressed: widget.onClose,
              padding: EdgeInsets.all(10),
              child: MenuGlyphView(MenuGlyph.close, size: 16),
            ),
          ],
        ),
      if (!widget.embedded) SizedBox(height: 20),
      if (view.state == 'idle' || view.state == 'loading' || view.refreshing)
        MenuLoading(feedback: view.readFeedback),
      if (showControls)
        MenuFriendsControls(
          key: _controlsKey,
          view: view,
          // The small window's bar hands account search and management to
          // the main window; the game menu keeps its own full controls.
          compact: widget.inWindow,
          onAction: widget.onAction!,
          onFilter: (value) =>
              setState(() => query = view.section == 'friends' ? value : ''),
        ),
      if ((view.state != 'ready' || view.refreshing) &&
          !(showSanction && view.requiresRefresh &&
              view.state == 'unavailable' && !view.retrying))
        BridgeCaption(switch (view.state) {
          'idle' || 'loading' => menuText(context, 'friends.loading'),
          'ready' when view.refreshing => menuText(context, 'friends.loading'),
          'unavailable' when view.retrying && !stale => menuText(
            context,
            'menu.overlay.friends.retrying',
          ),
          'signedOut' => menuText(context, 'menu.overlay.friends.signIn'),
          _ =>
            view.requiresRefresh
                ? menuText(context, 'menu.overlay.friends.checkList')
                : menuText(context, 'menu.overlay.friends.unavailable'),
        }),
      if (RelayService.friends.blocked &&
          view.state == 'ready' &&
          view.rows.isNotEmpty)
        LocalServiceStamp(view.syncedAt),
      if (view.retrying)
        for (final row in rows) _person(row),
      if (view.state == 'ready') ...[
        if (!view.interactive)
          StarBridgeFieldFrame(
            key: const ValueKey('menu-friends-filter-frame'),
            builder: (_, focus) => TextField(
              focusNode: focus,
              key: ValueKey('menu-friends-filter'),
              style: DefaultTextStyle.of(context).style,
              cursorColor: ink.blue,
              onChanged: (value) => setState(() => query = value),
              decoration: InputDecoration(
                hintText: menuText(context, 'menu.overlay.friends.filter'),
                hintStyle: TextStyle(color: ink.muted, fontSize: 14),
                filled: true,
                fillColor: ink.field,
                contentPadding: EdgeInsets.all(10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                  borderSide: BorderSide(color: ink.line),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                  borderSide: BorderSide(color: ink.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                  borderSide: BorderSide(color: ink.blue),
                ),
                isDense: true,
              ),
              contextMenuBuilder: starBridgeTextContextMenu,
            ),
          ),
        if (view.section == 'friends') ...[
          // D573/D574: pending requests sit at the top of the friends list and
          // are answered in place; the row still opens the full requests page.
          // With none pending the row is left out (lighter list).
          if (view.incoming > 0 || view.refreshing)
            BridgeMenuAction(
              key: ValueKey('friends-requests'),
              label: menuText(context, 'menu.overlay.friends.requestCount', {
                'count': view.refreshing ? '—' : view.incoming,
              }),
              padding: EdgeInsets.symmetric(
                vertical: _compact ? 6 : 10,
                horizontal: 6,
              ),
              // With no requests the row is a quiet note, not a button; the
              // requests themselves are listed once, on the requests page.
              onPressed:
                  widget.onAction == null ||
                      view.busy ||
                      RelayService.friends.blocked ||
                      view.refreshing ||
                      view.incoming == 0
                  ? null
                  : () => widget.onAction!('section', '', 'incoming'),
              child: Row(
                children: [
                  MenuGlyphView(
                    MenuGlyph.addFriend,
                    size: 18,
                    color: view.incoming > 0 ? ink.amber : ink.muted,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      menuText(context, 'menu.overlay.friends.requests'),
                      style: TextStyle(
                        fontSize: 13,
                        color: view.incoming > 0 ? ink.amber : ink.muted,
                      ),
                    ),
                  ),
                  if (view.refreshing)
                    Text('—', style: TextStyle(fontSize: 12, color: ink.muted))
                  else if (view.incoming > 0) ...[
                    Text(
                      '${view.incoming}',
                      style: TextStyle(color: ink.amber),
                    ),
                    SizedBox(width: 8),
                    MenuGlyphView(MenuGlyph.next, size: 16, color: ink.muted),
                  ] else
                    Text(
                      menuText(context, 'menu.overlay.friends.noRequests'),
                      key: const ValueKey('friends-no-requests'),
                      style: TextStyle(fontSize: 12, color: ink.muted),
                    ),
                ],
              ),
            ),
          for (final row in view.requests) _person(row, request: true),
        ] else if (view.section == 'search')
          ..._searchResults(view)
        else
          _section(
            switch (view.section) {
              'incoming' => menuText(context, 'friends.incoming'),
              'outgoing' => menuText(context, 'menu.overlay.friends.outgoing'),
              'blocked' => menuText(context, 'menu.overlay.friends.blocked'),
              _ => menuText(context, 'menu.overlay.friends.results'),
            },
            view.rows.length,
            view.section == 'incoming' ? ink.amber : ink.blue,
          ),
        if (view.rows.isEmpty && view.section != 'search')
          BridgeCaption(
            view.section == 'friends'
                ? menuText(context, 'menu.overlay.friends.empty')
                : menuText(context, 'menu.overlay.friends.noRecords'),
          ),
        if (view.rows.isNotEmpty && rows.isEmpty)
          BridgeCaption(menuText(context, 'menu.overlay.friends.noMatch')),
        if (view.section != 'friends' && view.section != 'search')
          for (final row in rows)
            _person(row, request: view.section == 'incoming'),
        // A row kept after a command (removed, blocked) stays at the top,
        // outside the presence groups and their counts.
        if (view.section == 'friends')
          for (final row in rows.where((r) => view.kept.contains(r.key)))
            _person(row),
        if (view.section == 'friends' && onlineCount > 0) ...[
          _section(
            menuText(context, 'menu.overlay.friends.online'),
            onlineCount,
            _statusColor('online'),
          ),
          for (final row in rows.where(
            (r) => ['online', 'inGame', 'away'].contains(r.presence),
          ))
            _person(row),
        ],
        if (view.section == 'friends' && stale)
          for (final row in rows.where((r) => !view.kept.contains(r.key)))
            _person(row),
        if (!stale && view.section == 'friends' && rows.any(offlineRow)) ...[
          BridgeMenuAction(
            label: menuText(context, 'menu.overlay.friends.toggleOffline'),
            onPressed: () => setState(() => offline = !offline),
            padding: EdgeInsets.zero,
            child: _section(
              menuText(context, 'menu.overlay.friends.offlineSection'),
              rows.where(offlineRow).length,
              ink.muted,
              // An icon, not a text arrow: every window font draws it.
              leading: MenuGlyphView(
                offline ? MenuGlyph.down : MenuGlyph.next,
                key: ValueKey(
                  offline ? 'friends-offline-open' : 'friends-offline-closed',
                ),
                size: 12,
                color: ink.muted,
              ),
            ),
          ),
          if (offline)
            for (final row in rows.where(offlineRow)) _person(row),
        ],
        SizedBox(height: 12),
        if (!view.interactive)
          BridgeCaption(menuText(context, 'menu.overlay.friends.readOnly')),
      ],
    ];
    Widget column(List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    Widget plate(Widget child) => BridgePlate(
      framed: !widget.embedded,
      padding: EdgeInsets.all(12),
      child: child,
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        if (!bounds.hasBoundedHeight) return plate(column(content));
        final controls = content.indexWhere(
          (item) => item is MenuFriendsControls,
        );
        // Keep identity/search reachable in normal windows; very short windows,
        // large text and confirmations use one scrollable surface instead.
        final pinned =
            !stale &&
            controls >= 0 &&
            bounds.maxHeight >= 440 &&
            MediaQuery.textScalerOf(context).scale(14) <= 21 &&
            (view.feedback.isEmpty || view.feedback.startsWith('success.'));
        if (pinned) {
          return plate(
            column([
              ...content.take(controls + 1),
              Expanded(
                child: SingleChildScrollView(
                  key: ValueKey('menu-scroll-friends'),
                  child: column(content.skip(controls + 1).toList()),
                ),
              ),
            ]),
          );
        }
        return SingleChildScrollView(
          key: ValueKey('menu-scroll-friends'),
          child: plate(column(content)),
        );
      },
    );
  }

  List<Widget> _searchResults(MenuFriendsView view) {
    final friends = view.rows.take(view.matched);
    final others = view.rows.skip(view.matched).toList();
    return [
      if (friends.isNotEmpty) ...[
        _section(
          menuText(context, 'menu.overlay.friends.searchFriends'),
          friends.length,
          ink.muted,
        ),
        for (final row in friends) _person(row),
      ],
      _section(
        menuText(
          context,
          friends.isEmpty
              ? 'menu.overlay.friends.results'
              : 'menu.overlay.friends.searchOthers',
        ),
        others.length,
        ink.blue,
      ),
      for (final row in others) _person(row),
      if (others.isEmpty) ...[
        BridgeCaption(
          friends.isEmpty
              ? menuText(context, 'menu.overlay.friends.noneFound', {
                  'query': view.query,
                })
              : menuText(context, 'menu.overlay.friends.noOthers'),
        ),
        Container(
          margin: EdgeInsets.only(top: 8),
          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          // D1040 甲: the search rule is a raised note, not a ruled-off line.
          decoration: BoxDecoration(
            color: ink.raised,
            borderRadius: BorderRadius.circular(BridgeRadius.control),
          ),
          child: BridgeCaption(
            menuText(context, 'menu.overlay.friends.searchRule'),
          ),
        ),
      ],
    ];
  }

  // The popup (D573) uses slimmer group bands than the game menu.
  Widget _section(
    String label,
    int count,
    Color color, {
    Widget? leading,
  }) => Container(
    margin: EdgeInsets.only(top: _compact ? 6 : 10, bottom: _compact ? 2 : 4),
    padding: EdgeInsets.symmetric(horizontal: 6, vertical: _compact ? 4 : 7),
    width: double.infinity,
    color: color.withValues(alpha: .08),
    child: Row(
      children: [
        if (leading != null) ...[leading, SizedBox(width: 4)],
        Flexible(
          child: Text(
            "$label · ${widget.view.refreshing ? '—' : count}",
            style: TextStyle(fontSize: 12, color: color),
          ),
        ),
      ],
    ),
  );

  Widget _person(MenuFriend row, {bool request = false}) {
    if (widget.view.identityUnavailable.contains(row)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Row(
          children: [
            // D791: rounded square like every avatar, not a circle.
            SizedBox.square(
              dimension: 24,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: ink.line,
                  borderRadius: BorderRadius.circular(starBridgeAvatarRadius),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: BridgeCaption(
                menuText(context, 'menu.overlay.friends.identityUnavailable'),
              ),
            ),
          ],
        ),
      );
    }
    return MenuFriendRow(
      view: widget.view,
      row: row,
      request: request,
      onAction: widget.onAction,
      onChat: widget.onChat,
      onProfile: widget.onProfile,
      inWindow: widget.inWindow,
      compact: _compact,
    );
  }
}
