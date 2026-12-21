import 'package:flutter/services.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../platform/window/native_viewport_visibility.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'last_online_days.dart';
import 'organization_holo.dart';
import 'organization_member_copy.dart';
import 'organization_member_runtime_cells.dart';
import 'organization_presence_flash.dart';
import 'user_avatar_menu.dart';
export 'organization_member_runtime_cells.dart';

enum OrganizationMemberPresence { unknown, offline, online, away, inGame }

enum OrganizationMemberFilter { all, online, inGame }

class OrganizationMemberColumns {
  const OrganizationMemberColumns({
    this.presence = false,
    this.server = false,
    this.ship = false,
    this.location = false,
  });
  const OrganizationMemberColumns.all()
    : presence = true,
      server = true,
      ship = true,
      location = true;
  final bool presence, server, ship, location;
  List<String> get keys => [
    'member',
    'role',
    if (server) 'server',
    if (ship) 'ship',
    if (location) 'location',
    if (presence) 'presence',
  ];
}

class OrganizationMemberEntry {
  const OrganizationMemberEntry({
    required this.reference,
    required this.identity,
    required this.role,
    this.roleColor,
    this.presence = OrganizationMemberPresence.unknown,
    this.lastOnlineDays,
    this.runtime = const MemberRuntimeCells.empty(),
    this.runtimeUnavailable = false,
    this.presenceLabel,
    this.actions,
    this.contextEntries = const [],
    this.contextLabel = '',
  });
  final String reference, role;

  /// The row's right-click menu (context menu step 3); empty = none.
  final List<StarBridgeMenuEntry> contextEntries;

  /// Screen-reader name of that menu, e.g. "成员操作".
  final String contextLabel;
  final MemberRuntimeCells runtime;
  final bool runtimeUnavailable;
  final String? presenceLabel;
  String get server => runtime.server.text;
  String get ship => runtime.ship.text;
  String get location => runtime.location.text;
  final Widget identity;
  final Color? roleColor;
  final OrganizationMemberPresence presence;
  final int? lastOnlineDays;
  final Widget? actions;
}

/// A single geometry and column order for both organizations and menu surfaces.
class OrganizationMemberRow extends StatelessWidget {
  const OrganizationMemberRow({
    required this.entry,
    required this.columns,
    required this.roleLabel,
    this.showActions = false,
    super.key,
  });
  final OrganizationMemberEntry entry;
  final OrganizationMemberColumns columns;
  final String roleLabel;
  final bool showActions;
  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final holo = OrganizationHolo.of(context);
    final presence = _visiblePresence(entry.presence);
    // 0.7.4 TODO 42: the board's signal for this row, when it really changed.
    final signal = OrganizationPresenceFlashScope.of(context, entry.reference);
    // Keyed by member: a row reused for another member (a custom row without
    // a key, reordered) starts fresh instead of replaying that member's last
    // signal (R1 P1-1).
    Key motionKey(String part) =>
        ValueKey<(String, String)>((entry.reference, part));
    Widget rolling(String column, Widget child) => OrganizationRollingCell(
      key: motionKey(column),
      signal: signal,
      child: child,
    );
    final notInGame = MemberRuntimeCell.placeholder(
      memberBoardText(context, 'notInGame'),
    );
    final runtime = entry.runtimeUnavailable
        ? const MemberRuntimeCells.empty()
        : presence == OrganizationMemberPresence.inGame
        ? entry.runtime
        : MemberRuntimeCells(
            server: notInGame,
            ship: notInGame,
            location: notInGame,
          );
    final cells = <String, Widget>{
      'member': entry.identity,
      'role': OrganizationMemberRoleBadge(
        label: entry.role,
        color: entry.roleColor,
      ),
      'presence': rolling(
        'presence',
        OrganizationMemberStatus(
          presence: presence,
          lastOnlineDays: entry.lastOnlineDays,
          label: entry.presenceLabel,
        ),
      ),
      'server': rolling('server', Text(runtime.server.text)),
      'ship': rolling('ship', Text(runtime.ship.text)),
      'location': rolling('location', Text(runtime.location.text)),
    };
    final row = Container(
      decoration: holo
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: OrganizationHoloColors(context).hair),
              ),
            )
          : BoxDecoration(
              color: tokens.surfaces.raised.fill,
              border: Border.all(
                color: tokens.surfaces.panel.border,
                width: tokens.stroke.hairline,
              ),
              borderRadius: tokens.shape.small,
            ),
      child: Stack(
        children: [
          if (columns.presence)
            PositionedDirectional(
              start: holo ? 4 : 0,
              top: holo ? 14 : 8,
              bottom: holo ? 14 : 8,
              width: holo ? 3 : tokens.space.xxs,
              child: ColoredBox(color: _presenceColor(context, presence)),
            ),
          // Above the background, below the content; never takes hits.
          if (columns.presence)
            Positioned.fill(
              child: OrganizationPresenceFlash(
                key: motionKey('flash'),
                signal: signal,
                color: _presenceColor(context, presence),
                barStart: holo ? 4 : 0,
                barTop: holo ? 14 : 8,
                barBottom: holo ? 14 : 8,
              ),
            ),
          Padding(
            padding: holo
                ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
                : const EdgeInsets.all(16),
            child: Material(
              color: Colors.transparent,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final layout = _MemberColumnLayout(
                    context,
                    columns,
                    constraints.maxWidth,
                    showActions,
                  );
                  if (layout.fits) {
                    return Row(
                      children: [
                        for (final key in columns.keys)
                          layout.cell(key, cells[key]!),
                        const Spacer(),
                        if (showActions)
                          SizedBox(
                            width: layout.actionWidth,
                            child: entry.actions ?? const SizedBox.shrink(),
                          ),
                      ],
                    );
                  }
                  Widget compactCell(String key, Widget value) => SizedBox(
                    width: ((constraints.maxWidth - 16) / 2).clamp(0, 180),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (key.isNotEmpty) ...[
                          Text(
                            key == 'role'
                                ? roleLabel
                                : memberBoardText(context, key),
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: tokens.colors.textSecondary),
                          ),
                          const SizedBox(height: 4),
                        ],
                        value,
                      ],
                    ),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: cells['member']!),
                          if (showActions)
                            entry.actions ??
                                SizedBox(width: layout.actionWidth),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 16,
                        runSpacing: 12,
                        children: [
                          for (final key in columns.keys.skip(1))
                            compactCell(key, cells[key]!),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
    final shown = holo ? _HoloHover(child: row) : row;
    if (entry.contextEntries.isEmpty) return shown;
    return NativeViewportMenu(
      builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
        contextMenu: true,
        closeOnWindowDeactivate: true,
        // The avatar button and "⋯" stay their own screen-reader nodes.
        mergeContextSemantics: false,
        semanticLabel: entry.contextLabel,
        entries: entry.contextEntries,
        onOpen: leaseOpen,
        onClose: leaseClose,
        builder: (context, controller, focus, toggle) =>
            StarBridgeContextRegion(
              focusNode: focus,
              toggle: toggle,
              childOwnsFocus: true,
              child: StarBridgeContextFocus(focusNode: focus, child: shown),
            ),
      ),
    );
  }
}

/// A holo row lights up from its start edge under the pointer.
class _HoloHover extends StatefulWidget {
  const _HoloHover({required this.child});

  final Widget child;

  @override
  State<_HoloHover> createState() => _HoloHoverState();
}

class _HoloHoverState extends State<_HoloHover> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = context.tokens.colors.accent;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: _hover
              ? LinearGradient(
                  colors: [
                    accent.withValues(alpha: .10),
                    accent.withValues(alpha: .02),
                  ],
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

OrganizationMemberPresence _visiblePresence(OrganizationMemberPresence value) =>
    value == OrganizationMemberPresence.unknown
    ? OrganizationMemberPresence.offline
    : value;

/// The state a row shows: unknown (and invisible, which arrives as offline)
/// looks offline. Used by the board to compare rows (0.7.4 TODO 42).
OrganizationMemberPresence organizationVisiblePresence(
  OrganizationMemberPresence value,
) => _visiblePresence(value);

Color _presenceColor(
  BuildContext context,
  OrganizationMemberPresence presence,
) => switch (presence) {
  OrganizationMemberPresence.inGame => context.tokens.colors.success,
  OrganizationMemberPresence.online => context.tokens.colors.info,
  OrganizationMemberPresence.away => context.tokens.colors.warning,
  OrganizationMemberPresence.offline => context.tokens.colors.offline,
  _ => context.tokens.colors.textSecondary,
};

// The same visible-column plan lays out both headings and rows. Identity and
// role stay bounded and aligned when unsupported runtime columns are removed.
class _MemberColumnLayout {
  _MemberColumnLayout(
    BuildContext context,
    this.columns,
    this.available,
    this.actions,
  ) : gap = 12,
      actionWidth = context.tokens.density.controlHeight,
      scale = MediaQuery.textScalerOf(context).scale(14) / 14;
  final OrganizationMemberColumns columns;
  final double available, gap, actionWidth, scale;
  final bool actions;
  double get memberWidth => 260 * scale;
  double get roleWidth => 140 * scale;
  double _minimum(String key) => switch (key) {
    'member' => memberWidth,
    'role' => roleWidth,
    'presence' => 80 * scale,
    'server' => 100 * scale,
    'ship' => 120 * scale,
    _ => 140 * scale,
  };
  double get minimum =>
      columns.keys.fold<double>(0, (sum, key) => sum + _minimum(key) + gap) +
      (actions ? actionWidth : 0);
  bool get fits =>
      available >= (columns.keys.length == 6 ? 800 * scale : minimum);
  double extent(String key) {
    // Original community proportions, referenced to all supported fields.
    // Hiding fields removes their width instead of redistributing it.
    final fullMinimum =
        const OrganizationMemberColumns.all().keys.fold<double>(
          0,
          (sum, key) => sum + _minimum(key) + gap,
        ) +
        (actions ? actionWidth : 0);
    final reference =
        (columns.keys.length < 6 && available < fullMinimum
            ? fullMinimum
            : available) -
        (actions ? actionWidth : 0);
    final weight = switch (key) {
      'member' => 28,
      'role' || 'server' || 'presence' => 14,
      'ship' => 18,
      _ => 16,
    };
    return reference * weight / 104;
  }

  Widget cell(String key, Widget child) => SizedBox(
    width: extent(key),
    child: Padding(
      padding: EdgeInsetsDirectional.only(end: gap),
      child: child,
    ),
  );
}

class OrganizationMemberHeader extends StatelessWidget {
  const OrganizationMemberHeader({
    required this.columns,
    required this.roleLabel,
    this.showActions = false,
    super.key,
  });
  final OrganizationMemberColumns columns;
  final String roleLabel;
  final bool showActions;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final layout = _MemberColumnLayout(
          context,
          columns,
          constraints.maxWidth,
          showActions,
        );
        if (!layout.fits) {
          return const SizedBox.shrink();
        }
        final holo = OrganizationHolo.of(context);
        final style = Theme.of(context).textTheme.bodySmall?.copyWith(
          color: context.tokens.colors.textSecondary,
          letterSpacing: holo ? 2 : null,
        );
        // Holo boards draw the full-width hairline under the heading.
        final heading = Padding(
          padding: holo
              ? const EdgeInsets.only(top: 12, bottom: 8)
              : const EdgeInsets.only(top: 12, bottom: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final key in columns.keys)
                layout.cell(
                  key,
                  Text(
                    key == 'role' ? roleLabel : memberBoardText(context, key),
                    style: style,
                  ),
                ),
              const Spacer(),
              if (showActions)
                SizedBox(
                  width: layout.actionWidth,
                  child: Text(
                    memberBoardText(context, 'actions'),
                    style: style,
                  ),
                ),
            ],
          ),
        );
        return heading;
      },
    ),
  );
}

class OrganizationMemberRoleBadge extends StatelessWidget {
  const OrganizationMemberRoleBadge({
    required this.label,
    this.color,
    super.key,
  });
  final String label;
  final Color? color;
  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    widthFactor: 1,
    child: Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.tokens.space.xs,
        vertical: context.tokens.space.xxs,
      ),
      decoration: OrganizationHolo.of(context)
          ? ShapeDecoration(
              color: color?.withValues(alpha: .08),
              shape: OrganizationHoloBorder(
                cut: 5,
                side: BorderSide(
                  color:
                      color?.withValues(alpha: .6) ??
                      context.tokens.colors.textPrimary.withValues(alpha: .32),
                ),
              ),
            )
          : BoxDecoration(
              color: color?.withValues(alpha: .08),
              border: Border.all(
                color:
                    color?.withValues(alpha: .6) ??
                    context.tokens.surfaces.panel.border,
              ),
            ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.fade,
        softWrap: false,
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: color ?? context.tokens.colors.textPrimary),
      ),
    ),
  );
}

class OrganizationMemberStatus extends StatelessWidget {
  const OrganizationMemberStatus({
    required this.presence,
    this.lastOnlineDays,
    this.label,
    super.key,
  });
  final OrganizationMemberPresence presence;
  final int? lastOnlineDays;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final visible = _visiblePresence(presence);
    final color = _presenceColor(context, visible);
    final label = Text(
      this.label ??
          offlineWithLastOnline(
            memberBoardText(
              context,
              visible == OrganizationMemberPresence.online
                  ? 'appOnline'
                  : visible.name,
            ),
            visible == OrganizationMemberPresence.offline
                ? lastOnlineDays
                : null,
            AppStrings.of(context).locale,
          ),
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
      style: TextStyle(color: color),
    );
    if (!OrganizationHolo.of(context)) return label;
    return Row(
      children: [
        SizedBox.square(dimension: 7, child: ColoredBox(color: color)),
        const SizedBox(width: 8),
        Flexible(child: label),
      ],
    );
  }
}

/// The identity opens a menu for a trusted target or an explicitly disabled
/// profile entry.
class OrganizationMemberIdentity extends StatelessWidget {
  const OrganizationMemberIdentity({
    required this.name,
    required this.avatar,
    this.gameId = '',
    this.statusText,
    this.isSelf = false,
    this.target,
    this.profileDisabledReason,
    this.includeSocialActions = true,
    this.listPresenceKey,
    this.avatarImageData,
    this.avatarBytes,
    this.actions = const [],
    super.key,
  });
  final String name, gameId;
  final String? statusText;
  final String? listPresenceKey;
  final Widget avatar;
  final bool isSelf, includeSocialActions;
  final UserTarget? target;
  final String? profileDisabledReason;
  final String? avatarImageData;
  final Uint8List? avatarBytes;
  final List<AvatarMenuAction> actions;
  @override
  Widget build(BuildContext context) {
    final holo = OrganizationHolo.of(context);
    final identity = Row(
      crossAxisAlignment: holo
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        SizedBox.square(dimension: holo ? 36 : 48, child: avatar),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '$name${isSelf ? ' · ${memberBoardText(context, 'self')}' : ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              if (statusText case final String status)
                Text(
                  status,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (gameId.isNotEmpty && gameId != name)
                Text(
                  gameId,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: holo
                      ? Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: context.tokens.colors.textSecondary,
                        )
                      : Theme.of(context).textTheme.bodyMedium,
                ),
            ],
          ),
        ),
      ],
    );
    if (target == null && profileDisabledReason == null) return identity;
    return UserAvatarMenu(
      hoverName: true,
      name: name,
      target: target == null || target!.query.isNotEmpty || gameId.isEmpty
          ? target
          : UserTarget(
              target!.source,
              target!.reference,
              contextRef: target!.contextRef,
              query: gameId,
            ),
      profileDisabledReason: profileDisabledReason,
      isSelf: isSelf,
      includeSocialActions: includeSocialActions,
      listPresenceKey: listPresenceKey,
      avatarImageData: avatarImageData,
      avatarBytes: avatarBytes,
      actions: actions,
      child: identity,
    );
  }
}

/// The member items every organization's row menu starts with: the profile
/// (the same page the avatar menu opens), then copying the callsign and,
/// when it differs, the game ID.
List<StarBridgeMenuEntry> organizationMemberEntries(
  BuildContext context, {
  required String reference,
  VoidCallback? openProfile,
  String? profileDisabledReason,
  String callsign = '',
  String gameId = '',
}) {
  StarBridgeMenuEntry copy(String key, String value) => StarBridgeMenuEntry(
    id: '$key-$reference',
    label: memberBoardText(context, key),
    group: 'member',
    controlKey: ValueKey('member-menu-$key-$reference'),
    child: Text(memberBoardText(context, key)),
    onActivate: (_) => unawaited(Clipboard.setData(ClipboardData(text: value))),
  );
  final name = callsign.trim(), id = gameId.trim();
  return [
    if (openProfile != null || profileDisabledReason != null)
      StarBridgeMenuEntry(
        id: 'profile-$reference',
        label: memberBoardText(context, 'viewProfile'),
        group: 'member',
        controlKey: ValueKey('member-menu-profile-$reference'),
        child: Text(memberBoardText(context, 'viewProfile')),
        disabledReason: profileDisabledReason,
        onActivate: openProfile == null ? null : (_) => openProfile(),
      ),
    if (name.isNotEmpty) copy('copyCallsign', name),
    if (id.isNotEmpty && id != name) copy('copyGameId', id),
  ];
}
