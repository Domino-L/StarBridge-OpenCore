import 'dart:async';

import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../app/localization/app_strings.dart';

import '../../app/shell/widgets/attention_badge.dart';
import '../../app/shell/shell_layout_mode.dart';
import '../../design_system/icons/starbridge_muted_mark.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/styles/org_sidebar_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'community_directory_models.dart';
import 'community_logo.dart';
import 'community_sidebar_status.dart';

class CommunityShortcutRow extends StatefulWidget {
  const CommunityShortcutRow({
    required this.community,
    required this.iconOnly,
    required this.selected,
    this.unread = 0,
    this.muted = false,
    this.presence,
    this.presenceStaleSince,
    this.rally,
    this.rallySightings,
    this.rallyAlerts = true,
    this.doNotDisturb = false,
    this.cacheDetails,
    this.onActivate,
    this.focusNode,
    this.now = DateTime.now,
    super.key,
  }) : assert(rally == null || rallySightings != null);

  static const height = 50.0;
  final CommunityCard community;
  final bool iconOnly, selected, muted, rallyAlerts, doNotDisturb;
  final int unread;
  final CommunityPresenceCount? presence;

  /// Set when the count is the last one read, older than the sidebar
  /// freshness or after a failed read: when it was counted, so the row says
  /// how old it is ("3 分钟前"; "稍前" was unclear, user 11-28).
  final DateTime? presenceStaleSince;
  final CommunitySidebarRally? rally;
  final CommunitySidebarRallySightings? rallySightings;
  final String? cacheDetails;
  final void Function(BuildContext, InteractionSource)? onActivate;

  /// The right-click menu's focus node, so the row stays one Tab stop.
  final FocusNode? focusNode;
  final DateTime Function() now;

  @override
  State<CommunityShortcutRow> createState() => _CommunityShortcutRowState();
}

class _CommunityShortcutRowState extends State<CommunityShortcutRow>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 600),
  )..addStatusListener(_sweepChanged);
  bool _sweepCreated = false, _sweeping = false;
  Timer? _minute, _ageTick;
  int _remaining = 0;

  void _sweepChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed && _sweeping) {
      setState(() => _sweeping = false);
    }
  }

  bool get _highlighted =>
      _remaining > 0 && (!widget.muted || widget.rallyAlerts);

  @override
  void initState() {
    super.initState();
    _syncMinute();
    _syncAge();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSweep();
  }

  @override
  void didUpdateWidget(covariant CommunityShortcutRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rally?.id != widget.rally?.id ||
        oldWidget.rally?.expiresAt != widget.rally?.expiresAt ||
        oldWidget.now != widget.now) {
      if (oldWidget.rally?.id != widget.rally?.id) _stopSweep();
      _syncMinute();
      if (_remaining == 0) _stopSweep();
    }
    if (oldWidget.presenceStaleSince != widget.presenceStaleSince ||
        oldWidget.now != widget.now) {
      _syncAge();
    }
    _syncSweep();
  }

  // The stale age text changes once a minute; the timer runs only while the
  // row shows a stale count.
  void _syncAge() {
    _ageTick?.cancel();
    _ageTick = null;
    final since = widget.presenceStaleSince;
    if (since == null || widget.presence == null) return;
    final age = widget.now().difference(since);
    final next = Duration(minutes: age.inMinutes + 1) - age;
    _ageTick = Timer(next, () => setState(_syncAge));
  }

  void _stopSweep() {
    if (!_sweeping) return;
    _sweeping = false;
    _sweep.stop();
  }

  void _syncSweep() {
    final rally = widget.rally;
    if (rally == null || _remaining == 0) return;
    final first = widget.rallySightings!.observe(rally);
    final motionAllowed =
        _highlighted &&
        !widget.iconOnly &&
        !widget.doNotDisturb &&
        !MediaQuery.disableAnimationsOf(context) &&
        !resolveStarBridgeInteraction(context).reduceMotion &&
        TickerMode.valuesOf(context).enabled;
    if (!motionAllowed) {
      _stopSweep();
    } else if (first) {
      _sweepCreated = true;
      _sweeping = true;
      _sweep.forward(from: 0);
    }
  }

  void _syncMinute() {
    _minute?.cancel();
    final rally = widget.rally;
    final now = widget.now();
    _remaining = rally?.minutesAt(now) ?? 0;
    if (rally == null || _remaining == 0) return;
    _minute = Timer(rally.untilMinuteChanges(now, _remaining), () {
      setState(() {
        _syncMinute();
        if (_remaining == 0) _stopSweep();
      });
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    _ageTick?.cancel();
    if (_sweepCreated) _sweep.dispose();
    super.dispose();
  }

  /// Narrower than this the logo, gap, unread count and the two counts do
  /// not fit beside a name, so the row shows only its logo. The sidebar never
  /// rests this narrow open (224 px); it guards any narrow host so the row
  /// cannot overflow (12-06 red-white stripe report).
  static const double _minTextWidth = 120;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _buildRow(
      context,
      constraints.maxWidth < 180,
      widget.iconOnly || constraints.maxWidth < _minTextWidth,
    ),
  );

  Widget _buildRow(BuildContext context, bool compact, bool logoOnly) {
    final row = widget.community;
    final tokens = context.tokens;
    final palette = OrgSidebarPalette.of(context);
    final text = Theme.of(context).textTheme.bodySmall;
    final strings = AppStrings.of(context);
    String t(String key) => strings.text('communities.sidebar$key');
    final presence = widget.presence;
    // A read zero is shown too: a blank row looked like it vanished (user
    // 11-27); only an organization never read shows no count.
    final counts = presence == null
        ? null
        : t('Presence')
              .replaceAll('{inGame}', '${presence.inGame}')
              // D1618: online here means online and not in game, so the two
              // numbers add up to the online total.
              .replaceAll(
                '{online}',
                '${presence.online > presence.inGame ? presence.online - presence.inGame : 0}',
              );
    final staleSince = widget.presenceStaleSince;
    final age = counts == null || staleSince == null
        ? null
        : _presenceAge(t, widget.now().difference(staleSince));
    final people = age == null
        ? counts
        : t('PresenceStale')
              .replaceAll('{presence}', counts!)
              .replaceAll('{age}', age);
    final rally = _remaining == 0
        ? null
        : t('Rally').replaceAll('{minutes}', '$_remaining');
    final status = rally ?? people;
    final muteLabel = t('Muted');
    final tooltip = [
      row.name,
      ?rally,
      ?people,
      if (age != null) t('PresenceStaleTooltip').replaceAll('{age}', age),
      if (widget.unread > 0)
        t('Unread').replaceAll('{count}', '${widget.unread}'),
      if (widget.muted) muteLabel,
      ?widget.cacheDetails,
    ].join('\n');
    final radius = BorderRadius.circular(6);
    // 12-05 用户定（图标零偏移）：展开、收起都用 28 px，头像停在同一个
    // 图标槽里，不随侧栏宽度换大小或居中。
    const iconSize = 28.0;
    final logo = Opacity(
      key: const Key('org-sidebar-logo-opacity'),
      opacity: widget.muted ? .45 : 1,
      child: CommunityLogo(
        downloadedBy: row,
        data: row.logo,
        size: iconSize,
        framed: false,
      ),
    );
    final badgeColor = widget.muted ? palette.mutedBadge : null;
    final logoWithBadge = AttentionIconBadge(
      count: logoOnly ? widget.unread : 0,
      background: badgeColor,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          logo,
          if (_highlighted)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const Key('org-sidebar-rally-outline'),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: palette.amber),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    final muteIcon = StarBridgeMutedMark(
      key: const Key('org-sidebar-muted'),
      size: 11,
      color: tokens.colors.textSecondary,
      semanticLabel: muteLabel,
    );
    final hintHidden =
        logoOnly &&
        (NavigationCollapseScope.maybeOf(context)?.hoverPeek ?? false);
    return SizedBox(
      height: CommunityShortcutRow.height,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        // With hover-to-expand on, the collapsed row shows no name tooltip;
        // the name still reaches screen readers from here.
        child: Semantics(
          label: hintHidden ? tooltip : null,
          child: StarBridgeTooltip(
            // Collapsed, beside the rail like the other names (D636).
            placement: logoOnly
                ? SuiteTooltipPlacement.end
                : SuiteTooltipPlacement.below,
            message: hintHidden ? '' : tooltip,
            child: Material(
              color: widget.selected
                  ? tokens.colors.accentSoft
                  : Colors.transparent,
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_highlighted && !logoOnly)
                    DecoratedBox(
                      key: const Key('org-sidebar-rally-fill'),
                      decoration: BoxDecoration(
                        color: palette.fill,
                        borderRadius: radius,
                      ),
                    ),
                  if (_highlighted)
                    PositionedDirectional(
                      start: 0,
                      top: 5,
                      bottom: 5,
                      width: 3,
                      child: DecoratedBox(
                        key: const Key('org-sidebar-rally-bar'),
                        decoration: BoxDecoration(
                          color: palette.amber,
                          borderRadius: radius,
                        ),
                      ),
                    ),
                  StarBridgeActionRow(
                    controlKey: ValueKey('community-shortcut-${row.key}'),
                    focusNode: widget.focusNode,
                    onActivate: widget.onActivate,
                    child: Padding(
                      // The logo sits in the rail's icon slot: its centre is
                      // half the 60 px rail from the sidebar edge, open or not.
                      // Collapsed, the row has no text to end: no end inset, so
                      // the logo still fits a narrower rail.
                      padding: EdgeInsetsDirectional.only(
                        start: 8,
                        end: logoOnly ? 0 : 6,
                      ),
                      // Logo only: no Flex, so a narrow rail shrinks nothing
                      // into an overflow (12-06 stripe report).
                      child: logoOnly
                          ? Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: logoWithBadge,
                            )
                          : Row(
                              children: [
                                logoWithBadge,
                                ...[
                                  const SizedBox(width: 8),
                                  Expanded(
                                    // This row supplies its own tooltip, including the
                                    // full name and the status that did not fit.
                                    child: IgnorePointer(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Row(
                                            children: [
                                              Flexible(
                                                child: Text(
                                                  row.name,
                                                  key: const Key(
                                                    'org-sidebar-name',
                                                  ),
                                                  maxLines: 1,
                                                  softWrap: false,
                                                  overflow: TextOverflow.fade,
                                                  style: text,
                                                ),
                                              ),
                                              if (widget.muted) ...[
                                                const SizedBox(width: 3),
                                                muteIcon,
                                              ],
                                            ],
                                          ),
                                          if (compact &&
                                              rally == null &&
                                              people != null)
                                            Semantics(
                                              label: people,
                                              excludeSemantics: true,
                                              child: Opacity(
                                                opacity:
                                                    widget.presenceStaleSince !=
                                                        null
                                                    ? .55
                                                    : 1,
                                                child: Row(
                                                  key: const Key(
                                                    'org-sidebar-status',
                                                  ),
                                                  children: [
                                                    _PresenceCount(
                                                      presence!.inGame,
                                                      tokens.colors.success,
                                                    ),
                                                    const SizedBox(width: 6),
                                                    _PresenceCount(
                                                      presence.online,
                                                      tokens.colors.stateAccent,
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            )
                                          else if (status != null)
                                            Text(
                                              compact && rally != null
                                                  ? t('RallyCompact')
                                                        .replaceAll(
                                                          '{minutes}',
                                                          '$_remaining',
                                                        )
                                                  : status,
                                              key: const Key(
                                                'org-sidebar-status',
                                              ),
                                              maxLines: 1,
                                              softWrap: false,
                                              overflow: TextOverflow.fade,
                                              style: text?.copyWith(
                                                fontSize: 10,
                                                color: _highlighted
                                                    ? palette.amber
                                                    : tokens
                                                          .colors
                                                          .textSecondary,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (widget.unread > 0)
                                    AttentionCount(
                                      count: widget.unread,
                                      background: badgeColor,
                                    ),
                                ],
                              ],
                            ),
                    ),
                  ),
                  if (_sweeping)
                    IgnorePointer(
                      child: ClipRRect(
                        borderRadius: radius,
                        child: CustomPaint(
                          key: const Key('org-sidebar-rally-sweep'),
                          painter: _RallySweep(_sweep, palette.sweep),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresenceCount extends StatelessWidget {
  const _PresenceCount(this.count, this.color);

  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Flexible(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(dimension: 5, child: ColoredBox(color: color)),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            '$count',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 10,
              color: context.tokens.colors.textSecondary,
            ),
          ),
        ),
      ],
    ),
  );
}

class _RallySweep extends CustomPainter {
  _RallySweep(this.animation, this.color) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.width * (1.6 * animation.value - .3);
    final band = Rect.fromLTWH(center - 28, 0, 56, size.height);
    final shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Colors.transparent, color, Colors.transparent],
    ).createShader(band);
    canvas.drawRect(band, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _RallySweep oldDelegate) =>
      oldDelegate.animation != animation || oldDelegate.color != color;
}

/// "3 分钟前" style age of a stale sidebar count: at least one minute, hours
/// past an hour, days past a day.
String _presenceAge(String Function(String) t, Duration age) {
  final minutes = age.inMinutes < 1 ? 1 : age.inMinutes;
  final (key, count) = minutes < 60
      ? ('PresenceAgeMinutes', minutes)
      : minutes < 24 * 60
      ? ('PresenceAgeHours', minutes ~/ 60)
      : ('PresenceAgeDays', minutes ~/ (24 * 60));
  return t(key).replaceAll('{count}', '$count');
}
