import '../../shared/relay_services.dart';
import '../../features/common/sanction_notice.dart';
import 'menu_overlay_locale.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import 'menu_native_popup.dart';
import 'menu_chrome_hint.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'package:flutter/services.dart';

import 'menu_bridge_style.dart';
import 'menu_friends_view.dart';
import 'menu_comms_panel.dart' show MenuInlineAvatar;
import '../presence/manual_presence_widgets.dart';

/// One wording for both the main window and the friends panel.
String menuFriendActionLabel(BuildContext? context, String action) =>
    menuFriendsCommands.contains(action)
    ? menuText(context, 'friends.action.$action')
    : '';

const menuFriendsCommands = {
  'send',
  'accept',
  'reject',
  'cancel',
  'remove',
  'block',
  'unblock',
};

class MenuFriendsControls extends StatefulWidget {
  const MenuFriendsControls({
    super.key,
    required this.view,
    required this.onAction,
    this.onFilter,
    this.compact = false,
  });
  final MenuFriendsView view;

  /// D573 (friends popup): no own profile block (the account menu has the
  /// presence switch) and one slim bar with 筛选 / 添加 instead of the search
  /// field and 管理. Adding people and the lists go to the main window.
  final bool compact;
  final void Function(String action, String key, String value) onAction;
  final ValueChanged<String>? onFilter;
  @override
  State<MenuFriendsControls> createState() => _MenuFriendsControlsState();
}

class _MenuFriendsControlsState extends State<MenuFriendsControls> {
  MenuBridgeColors get ink => MenuBridgeColors.of(context);
  Color _statusColor(String value) =>
      menuPresenceColor(value, context: context);

  late final _query = TextEditingController(text: widget.view.query);
  final _feedbackAnchor = GlobalKey();
  @override
  void didUpdateWidget(MenuFriendsControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.view.query != widget.view.query ||
        oldWidget.view.section != widget.view.section) {
      _query.text = widget.view.query;
      // Review P2: a section change also folds the popup's local filter.
      if (oldWidget.view.section != widget.view.section) _filtering = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onFilter?.call(_query.text);
      });
    }
    final anchor =
        _pageFeedback(widget.view.feedback) &&
            widget.view.feedback != oldWidget.view.feedback
        ? _feedbackAnchor
        : null;
    if (anchor != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final target = anchor.currentContext;
        if (target != null) {
          unawaited(Scrollable.ensureVisible(target, alignment: .15));
        }
      });
    }
  }

  bool _filtering = false;
  // D573 follow-up: the window finds accounts itself (the main-window page is
  // gone); 添加 folds out one search row above the roster.
  bool _adding = false;
  final _account = TextEditingController();

  Widget _refreshButton(MenuFriendsView view, {bool compact = false}) {
    final label = menuText(context, 'menu.overlay.friends.refresh');
    return MenuChromeHint(
      message: label,
      child: BridgeMenuAction(
        key: const ValueKey('friends-refresh-'),
        label: label,
        onPressed: view.busy || RelayService.friends.blocked
            ? null
            : () => widget.onAction('refresh', '', ''),
        padding: EdgeInsets.all(compact ? 6 : 8),
        child: MenuGlyphView(
          MenuGlyph.refresh,
          size: compact ? 16 : 18,
          color: ink.muted,
        ),
      ),
    );
  }

  Widget _compactBar(MenuFriendsView view) {
    Widget icon(
      String id,
      String label,
      MenuGlyph glyph,
      VoidCallback? on, {
      bool active = false,
    }) => MenuChromeHint(
      message: label,
      child: BridgeMenuAction(
        key: ValueKey(id),
        label: label,
        onPressed: on,
        padding: const EdgeInsets.all(6),
        child: MenuGlyphView(
          glyph,
          size: 16,
          color: active ? ink.blue : ink.muted,
        ),
      ),
    );
    final filter = menuText(context, 'menu.overlay.friends.filter');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 30,
          child: Row(
            children: [
              Expanded(
                child: view.section == 'friends'
                    ? Text(
                        menuText(context, 'menu.overlay.friends.friendCount', {
                          'count': view.state == 'ready' && !view.refreshing
                              ? view.rows
                                    .where((r) => !view.kept.contains(r.key))
                                    .length
                              : '—',
                        }),
                        key: const ValueKey('friends-count'),
                        style: TextStyle(fontSize: 12, color: ink.muted),
                      )
                    : BridgeMenuAction(
                        key: const ValueKey('friends-section-friends'),
                        label: menuText(context, 'menu.overlay.friends.back'),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        onPressed: view.busy || RelayService.friends.blocked
                            ? null
                            : () => widget.onAction('section', '', 'friends'),
                        child: Text(
                          menuText(context, 'menu.overlay.friends.backArrow'),
                          style: TextStyle(color: ink.blue, fontSize: 12),
                        ),
                      ),
              ),
              if (view.requiresRefresh) _refreshButton(view, compact: true),
              if (view.section == 'friends')
                icon(
                  'friends-filter-toggle',
                  filter,
                  MenuGlyph.search,
                  () => setState(() {
                    _filtering = !_filtering;
                    if (_filtering) _adding = false;
                    if (!_filtering) {
                      _query.clear();
                      widget.onFilter?.call('');
                    }
                  }),
                  active: _filtering,
                ),
              icon(
                'friends-add-toggle',
                menuText(context, 'menu.overlay.friends.addFriend'),
                MenuGlyph.addFriend,
                RelayService.friends.blocked
                    ? null
                    : () => setState(() {
                        _adding = !_adding;
                        if (_adding && _filtering) {
                          _filtering = false;
                          _query.clear();
                          widget.onFilter?.call('');
                        }
                      }),
                active: _adding,
              ),
              _manage(view, compact: true),
            ],
          ),
        ),
        if (_adding) _accountRow(view),
        if (_filtering && view.section == 'friends')
          StarBridgeFieldFrame(
            key: const ValueKey('friends-filter-frame'),
            builder: (_, focus) => TextField(
              focusNode: focus,
              autofocus: true,
              key: const ValueKey('friends-filter'),
              controller: _query,
              style: TextStyle(fontSize: 13, color: ink.text),
              onChanged: widget.onFilter,
              decoration: InputDecoration(
                hintText: filter,
                hintStyle: TextStyle(color: ink.muted, fontSize: 13),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 7,
                ),
                filled: true,
                fillColor: ink.field,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                  borderSide: BorderSide(color: ink.line),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(BridgeRadius.control),
                  borderSide: BorderSide(color: ink.blue),
                ),
              ),
              contextMenuBuilder: starBridgeTextContextMenu,
            ),
          ),
      ],
    );
  }

  /// 管理 ▾: incoming / outgoing (撤回) / blocked (解除屏蔽) sections, shared by
  /// the in-game panel and the window (same ids, D-window-only follow-up).
  Widget _manage(MenuFriendsView view, {bool compact = false}) =>
      MenuNativePopup(
        identity: (view.scope, 'manage'),
        label: menuText(context, 'menu.overlay.friends.manage'),
        entries: [
          for (final section in {
            'incoming': menuText(context, 'friends.incoming'),
            'outgoing': menuText(context, 'menu.overlay.friends.outgoing'),
            'blocked': menuText(context, 'menu.overlay.friends.blocked'),
          }.entries)
            StarBridgeMenuEntry(
              id: 'friends-section-${section.key}',
              selected: view.section == section.key,
              controlKey: ValueKey('friends-section-${section.key}'),
              label: section.value,
              onActivate: view.busy || RelayService.friends.blocked
                  ? null
                  : (_) => widget.onAction('section', '', section.key),
              child: Text(section.value),
            ),
        ],
        builder: (context, controller, focus, toggle) => BridgeMenuAction(
          focusNode: focus,
          key: const ValueKey('friends-manage'),
          label: menuText(context, 'menu.overlay.friends.manage'),
          // The compact header row is 30 px; the outlined box needs 3 px
          // of it, not 6, or its text is cut at the bottom.
          padding: compact
              ? const EdgeInsets.symmetric(horizontal: 4, vertical: 3)
              : const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
          onPressed: () => toggle(currentStarBridgeActivationSource),
          // An outlined button with a drawn arrow, not blue text with a
          // "▾" character (WG1-5).
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: ink.blue.withValues(alpha: .55)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 1, 5, 1),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    menuText(context, 'menu.overlay.friends.manageMenu'),
                    style: TextStyle(
                      fontSize: compact ? 12 : 13,
                      height: 1.3,
                      color: ink.blue,
                    ),
                  ),
                  const SizedBox(width: 2),
                  MenuGlyphView(MenuGlyph.down, size: 14, color: ink.blue),
                ],
              ),
            ),
          ),
        ),
      );

  /// The window's account search (D573 follow-up): one field and a search
  /// button under the slim bar; results replace the roster with a back link,
  /// as in the in-game panel.
  Widget _accountRow(MenuFriendsView view) {
    final hint = menuText(context, 'menu.overlay.friends.searchHint');
    void search(InteractionSource source) => runStarBridgeSynchronousActivation(
      source,
      () => widget.onAction('search', '', _account.text.trim()),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: StarBridgeFieldFrame(
              key: const ValueKey('friends-account-field-frame'),
              builder: (_, focus) => TextField(
                focusNode: focus,
                autofocus: true,
                key: const ValueKey('friends-account-search'),
                controller: _account,
                readOnly: view.busy || RelayService.friends.blocked,
                style: TextStyle(fontSize: 13, color: ink.text),
                onSubmitted: view.busy || RelayService.friends.blocked
                    ? null
                    : (_) => search(InteractionSource.keyboard),
                textInputAction: TextInputAction.search,
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (oldValue, newValue) =>
                        newValue.text.length <= 128 ? newValue : oldValue,
                  ),
                ],
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: TextStyle(color: ink.muted, fontSize: 13),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 7,
                  ),
                  filled: true,
                  fillColor: ink.field,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(BridgeRadius.control),
                    borderSide: BorderSide(color: ink.line),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(BridgeRadius.control),
                    borderSide: BorderSide(color: ink.blue),
                  ),
                ),
                contextMenuBuilder: starBridgeTextContextMenu,
              ),
            ),
          ),
          MenuChromeHint(
            message: menuText(context, 'menu.overlay.friends.searchEnter'),
            child: BridgeMenuAction(
              key: const ValueKey('friends-search'),
              label: menuText(context, 'menu.overlay.friends.search'),
              onPressed: view.busy || RelayService.friends.blocked
                  ? null
                  : () => widget.onAction('search', '', _account.text.trim()),
              padding: const EdgeInsets.all(6),
              child: MenuGlyphView(MenuGlyph.search, size: 16, color: ink.blue),
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _query.dispose();
    _account.dispose();
    super.dispose();
  }

  /// Command results are shown on their own row; the page keeps only the
  /// messages that belong to no single row.
  static bool _pageFeedback(String feedback) =>
      feedback.isNotEmpty && !feedback.startsWith('success.');

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (view.self case final own? when !widget.compact) ...[
          Row(
            children: [
              MenuInlineAvatar(
                source: view.identity?.avatar,
                name: view.identity?.name,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      view.identity?.name.isNotEmpty == true
                          ? view.identity!.name
                          : menuText(context, 'menu.overlay.friends.myStatus'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (view.identity?.handle.isNotEmpty == true)
                      Text(
                        view.identity!.handle.startsWith('@')
                            ? view.identity!.handle
                            : '@${view.identity!.handle}',
                        style: TextStyle(fontSize: 12, color: ink.muted),
                      ),
                    MenuNativePopup(
                      identity: (view.scope, own.key, 'presence'),
                      label: menuText(
                        context,
                        'menu.overlay.friends.changePresence',
                      ),
                      enabled: own.change && !own.busy,
                      entries: [
                        for (final mode in ['online', 'invisible'])
                          StarBridgeMenuEntry(
                            id: 'friends-presence-$mode',
                            // Keyboard opening lands on the current mode; in
                            // game or away is still the online mode.
                            selected: switch (own.status) {
                              'presence.invisible' => mode == 'invisible',
                              'presence.online' ||
                              'presence.inGame' ||
                              'presence.away' => mode == 'online',
                              _ => false,
                            },
                            label: menuText(
                              context,
                              'menu.overlay.friends.$mode',
                            ),
                            onActivate: own.change && !own.busy
                                ? (_) =>
                                      widget.onAction('presence', own.key, mode)
                                : null,
                            child: Text(
                              menuText(context, 'menu.overlay.friends.$mode'),
                              style: TextStyle(color: _statusColor(mode)),
                            ),
                          ),
                      ],
                      builder: (context, controller, focus, toggle) =>
                          BridgeMenuAction(
                            focusNode: focus,
                            label: menuText(
                              context,
                              'menu.overlay.friends.changePresence',
                            ),
                            padding: EdgeInsets.symmetric(vertical: 6),
                            onPressed: own.change && !own.busy
                                ? () =>
                                      toggle(currentStarBridgeActivationSource)
                                : null,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _statusColor(
                                      own.status.replaceFirst('presence.', ''),
                                    ),
                                  ),
                                ),
                                SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    manualPresenceText(context, own.status),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: _statusColor(
                                        own.status.replaceFirst(
                                          'presence.',
                                          '',
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                SizedBox(width: 4),
                                MenuGlyphView(
                                  MenuGlyph.down,
                                  size: 16,
                                  color: ink.muted,
                                ),
                              ],
                            ),
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (own.busy)
            BridgeCaption(menuText(context, 'menu.overlay.friends.switching')),
          if (own.failed)
            BridgeCaption(
              menuText(context, 'menu.overlay.friends.statusFailed'),
            ),
          SizedBox(height: 12),
        ],
        if (widget.compact)
          _compactBar(view)
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: StarBridgeFieldFrame(
                  key: const ValueKey('friends-account-field-frame'),
                  builder: (_, focus) => TextField(
                    focusNode: focus,
                    key: ValueKey('friends-account-search'),
                    controller: _query,
                    readOnly: view.busy || RelayService.friends.blocked,
                    style: TextStyle(
                      fontSize: 13,
                      color: ink.text,
                      fontFamily: 'Source Sans 3',
                      fontFamilyFallback: ['Source Han Sans CN'],
                    ),
                    onChanged: widget.onFilter,
                    onSubmitted: view.busy || RelayService.friends.blocked
                        ? null
                        : (value) => runStarBridgeSynchronousActivation(
                            InteractionSource.keyboard,
                            () => widget.onAction('search', '', value),
                          ),
                    textInputAction: TextInputAction.search,
                    inputFormatters: [
                      TextInputFormatter.withFunction(
                        (oldValue, newValue) =>
                            newValue.text.length <= 128 ? newValue : oldValue,
                      ),
                    ],
                    decoration: InputDecoration(
                      hintText: menuText(
                        context,
                        'menu.overlay.friends.searchHint',
                      ),
                      hintStyle: TextStyle(
                        color: ink.muted,
                        fontSize: 13,
                        fontFamily: 'Source Sans 3',
                        fontFamilyFallback: ['Source Han Sans CN'],
                      ),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 10,
                      ),
                      filled: true,
                      fillColor: ink.field,
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          BridgeRadius.control,
                        ),
                        borderSide: BorderSide(color: ink.line),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(
                          BridgeRadius.control,
                        ),
                        borderSide: BorderSide(color: ink.blue),
                      ),
                    ),
                    contextMenuBuilder: starBridgeTextContextMenu,
                  ),
                ),
              ),
              MenuChromeHint(
                message: menuText(context, 'menu.overlay.friends.searchEnter'),
                child: BridgeMenuAction(
                  key: ValueKey('friends-search'),
                  label: menuText(context, 'menu.overlay.friends.search'),
                  onPressed: view.busy || RelayService.friends.blocked
                      ? null
                      : () => widget.onAction('search', '', _query.text),
                  padding: EdgeInsets.all(8),
                  child: MenuGlyphView(
                    MenuGlyph.search,
                    size: 18,
                    color: ink.blue,
                  ),
                ),
              ),
              _refreshButton(view),
            ],
          ),
          SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: view.section == 'friends'
                    ? Text(
                        menuText(context, 'menu.overlay.friends.friendCount', {
                          'count': view.state == 'ready' && !view.refreshing
                              ? view.rows
                                    .where((r) => !view.kept.contains(r.key))
                                    .length
                              : '—',
                        }),
                        key: const ValueKey('friends-count'),
                        style: TextStyle(fontSize: 12, color: ink.muted),
                      )
                    : BridgeMenuAction(
                        key: ValueKey('friends-section-friends'),
                        label: menuText(context, 'menu.overlay.friends.back'),
                        padding: EdgeInsets.symmetric(vertical: 8),
                        onPressed: view.busy || RelayService.friends.blocked
                            ? null
                            : () => widget.onAction('section', '', 'friends'),
                        child: Text(
                          menuText(context, 'menu.overlay.friends.backArrow'),
                          style: TextStyle(color: ink.blue, fontSize: 13),
                        ),
                      ),
              ),
              _manage(view),
            ],
          ),
        ],
        if (view.busy)
          BridgeCaption(menuText(context, 'menu.overlay.friends.busy')),
        if (view.sanction case final restriction?)
          SanctionNotice(
            restriction,
            key: _feedbackAnchor,
            onOpen: () => widget.onAction('accountSafety', '', ''),
          )
        else if (_pageFeedback(view.feedback))
          BridgeCaption(key: _feedbackAnchor, switch (view.feedback) {
            'invalidSearch' => menuText(
              context,
              'menu.overlay.friends.invalidSearch',
            ),
            'expired' => menuText(context, 'menu.overlay.friends.expired'),
            'rejected' => menuText(context, 'menu.overlay.friends.rejected'),
            'unknown' => menuText(context, 'menu.overlay.friends.unknown'),
            'reviewed' => menuText(context, 'menu.overlay.friends.reviewed'),
            _ => menuText(context, 'menu.overlay.friends.completed', {
              'action': menuFriendActionLabel(
                context,
                view.feedback.replaceFirst('success.', ''),
              ),
            }),
          }),
        if (view.requiresRefresh && view.sanction == null)
          BridgeCaption(
            menuText(context, 'menu.overlay.friends.reviewRequired'),
          ),
        SizedBox(height: 12),
      ],
    );
  }
}
