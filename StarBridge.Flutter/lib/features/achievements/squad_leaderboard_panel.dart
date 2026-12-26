import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/components/starbridge_avatar.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/embedded_avatar.dart';
import 'squad_leaderboard.dart';
import 'swift_leaderboard.dart';

String _s(BuildContext context, String key) =>
    AppStrings.of(context).text('leaderboard.$key');

class LeaderboardPanel extends StatefulWidget {
  const LeaderboardPanel({
    super.key,
    required this.controller,
    required this.solo,
    required this.formatTime,
    required this.join,
  });
  final SwiftLeaderboardController controller;
  final Widget solo;
  final String Function(int) formatTime;
  final VoidCallback join;
  @override
  State<LeaderboardPanel> createState() => _LeaderboardPanelState();
}

class _LeaderboardPanelState extends State<LeaderboardPanel> {
  bool squad = false;
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.25,
          child: Builder(
            builder: (context) {
              final tabs = StarBridgeSegmentedControl<bool>(
                segments: [
                  StarBridgeSegment(value: false, label: _s(context, 'solo')),
                  StarBridgeSegment(value: true, label: _s(context, 'squad')),
                ],
                value: squad,
                onChanged: (value) => setState(() => squad = value),
              );
              return LayoutBuilder(
                builder: (context, box) => Row(
                  children: [
                    Flexible(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 240),
                        child: tabs,
                      ),
                    ),
                    if (squad && box.maxWidth >= 700)
                      Expanded(
                        flex: 2,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Center(child: _rule(context)),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: !squad
              ? widget.solo
              : MediaQuery.withClampedTextScaling(
                  maxScaleFactor: 1.25,
                  child: _SquadTable(
                    key: ValueKey((c, c.epoch, c.consent?.state)),
                    panel: widget,
                  ),
                ),
        ),
      ],
    );
  }
}

Widget _rule(BuildContext context) => Text(
  _s(context, 'squadRule'),
  style: TextStyle(fontSize: 12, color: context.tokens.colors.textSecondary),
);

class _SquadTable extends StatefulWidget {
  const _SquadTable({required super.key, required this.panel});
  final LeaderboardPanel panel;
  @override
  State<_SquadTable> createState() => _SquadTableState();
}

class _SquadTableState extends State<_SquadTable> with WidgetsBindingObserver {
  SquadBoard? board;
  String? status = 'loading';
  Timer? refresh;
  bool reading = false;
  SwiftLeaderboardController get controller => widget.panel.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
  }

  @override
  void dispose() {
    refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && status != 'rateLimited') {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (reading) return;
    reading = true;
    refresh?.cancel();
    final epoch = controller.epoch;
    if (status != 'loading') {
      setState(() {
        status = 'loading';
        board = null;
      });
    }
    try {
      final next = await SquadBoard.read(controller);
      if (!mounted || epoch != controller.epoch) return;
      board = next;
      status = next == null
          ? 'squadUnavailable'
          : next.entries.isEmpty
          ? 'squadEmpty'
          : null;
    } catch (error) {
      status =
          error is BridgeClientException &&
              error.code == 'achievements.leaderboard.rate_limited'
          ? 'rateLimited'
          : 'loadFailed';
    } finally {
      reading = false;
      if (mounted && epoch == controller.epoch) {
        setState(() {});
        refresh = Timer(const Duration(seconds: 60), _load);
      }
    }
  }

  Widget _footer(BuildContext context, SquadBoard b) {
    final c = controller;
    final joined = c.consent?.optedIn == true;
    final rank = joined && b.optedIn ? b.rank : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        if (b.entries.isNotEmpty) _legend(context),
        const Divider(height: 20),
        if (c.writeFailed)
          Text(_s(context, c.rateLimited ? 'rateLimited' : 'saveFailed')),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              _s(context, 'squadRank'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              rank == null
                  ? _s(context, 'unranked')
                  : _s(context, 'rank').replaceAll('{rank}', '$rank'),
            ),
            Text(
              _s(context, 'myBest').replaceAll(
                '{time}',
                b.bestMs == null ? '—' : widget.panel.formatTime(b.bestMs!),
              ),
            ),
            if (c.consent != null) ...[
              Text(
                _s(context, joined ? 'publicMode' : 'notJoined'),
                style: TextStyle(color: context.tokens.colors.textSecondary),
              ),
              StarBridgeActionButton(
                onActivate: c.busy
                    ? null
                    : (_) {
                        if (joined) {
                          unawaited(c.choose(false));
                        } else {
                          widget.panel.join();
                        }
                      },
                child: Text(_s(context, joined ? 'withdraw' : 'join')),
              ),
            ] else if (c.failed)
              StarBridgeActionButton(
                onActivate: c.busy ? null : (_) => c.load(includeBoard: true),
                child: Text(_s(context, 'retry')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _status(BuildContext context, String message) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(_s(context, message)),
        if (message == 'loadFailed' || message == 'rateLimited')
          StarBridgeActionButton(
            onActivate: message == 'rateLimited' ? null : (_) => _load(),
            child: Text(_s(context, 'retry')),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final b = board;
      final compact = box.maxWidth < 700;
      final pinned = !compact && box.maxHeight >= 390;
      Widget line(int index) {
        final entry = b!.entries[index];
        return _line(
          context,
          entry,
          compact,
          entry.rank == b.rank &&
              b.optedIn &&
              controller.consent?.optedIn == true,
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pinned && status == null) _line(context, null, false, false),
          Expanded(
            child: CustomScrollView(
              primary: false,
              slivers: [
                if (compact)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _rule(context),
                    ),
                  ),
                if (status != null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: _status(context, status!),
                  )
                else ...[
                  if (!pinned && !compact)
                    SliverToBoxAdapter(
                      child: _line(context, null, false, false),
                    ),
                  SliverList.builder(
                    itemCount: b!.entries.length,
                    itemBuilder: (context, i) => line(i),
                  ),
                ],
                if (!pinned && b != null)
                  SliverToBoxAdapter(child: _footer(context, b)),
              ],
            ),
          ),
          if (pinned && b != null) _footer(context, b),
        ],
      );
    },
  );

  Widget _line(BuildContext context, SquadEntry? e, bool compact, bool own) {
    final t = context.tokens;
    final color = own
        ? t.colors.accent
        : e == null
        ? t.colors.textSecondary
        : null;
    Widget cell(String value, {bool bold = false, bool right = false}) => Text(
      value,
      textAlign: right ? TextAlign.end : TextAlign.start,
      style: TextStyle(
        color: color,
        fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final rank = e == null ? _s(context, 'place') : '${e.rank}';
    final count = e == null
        ? _s(context, 'size')
        : _s(context, 'count').replaceAll('{count}', '${e.memberCount}');
    final time = e == null
        ? _s(context, 'elapsed')
        : widget.panel.formatTime(e.bestMs);
    final day = e?.achievedOn ?? _s(context, 'date');
    final members = e == null
        ? cell(_s(context, 'members'))
        : _members(context, e);
    return Container(
      key: e == null ? null : ValueKey('squad-rank-${e.rank}'),
      constraints: BoxConstraints(minHeight: e == null ? 40 : 52),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: own
            ? t.colors.accentSoft
            : e == null
            ? t.surfaces.raised.fill
            : null,
        border: Border(bottom: BorderSide(color: t.surfaces.panel.border)),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Wrap(
                  spacing: 12,
                  children: [
                    cell(_s(context, 'rank').replaceAll('{rank}', rank)),
                    cell(time, bold: true),
                    cell(day),
                    cell('${_s(context, 'size')} $count'),
                  ],
                ),
                members,
              ],
            )
          : Row(
              children: [
                SizedBox(width: 56, child: cell(rank)),
                Expanded(child: members),
                SizedBox(width: 60, child: cell(count, right: true)),
                SizedBox(
                  width: 112,
                  child: cell(time, right: true, bold: e != null),
                ),
                SizedBox(width: 112, child: cell(day, right: true)),
              ],
            ),
    );
  }
}

Widget _star(BuildContext context) => StarBridgeIcon(
  StarBridgeIconSemantic.squadLeader,
  size: 16,
  color: context.tokens.colors.accent,
  semanticLabel: _s(context, 'leader'),
);
Widget _warning(BuildContext context) => StarBridgeIcon(
  StarBridgeIconSemantic.warning,
  size: 14,
  color: context.tokens.colors.warning,
  semanticLabel: _s(context, 'hasUnclaimed'),
);

Widget _members(BuildContext context, SquadEntry e) => Wrap(
  spacing: 14,
  runSpacing: 6,
  crossAxisAlignment: WrapCrossAlignment.center,
  children: [
    for (final member in e.members) _member(context, member),
    if (e.moreMembers > 0)
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '+${e.moreMembers}',
            style: TextStyle(
              color: context.tokens.colors.textSecondary,
              fontSize: 13,
            ),
          ),
          if (e.hasUnclaimed && !e.members.any((m) => m.state == 'unclaimed'))
            _warning(context),
        ],
      ),
  ],
);

Widget _member(BuildContext context, SquadMember m) {
  final colors = context.tokens.colors;
  final leader = m.role == 'leader';
  final label =
      m.handle ??
      _s(
        context,
        m.state == 'unclaimed'
            ? 'unclaimed'
            : leader
            ? 'anonymousLeader'
            : 'anonymous',
      );
  final fallback = StarBridgeAvatar(size: 22, initial: m.handle);
  return Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 5,
    children: [
      if (leader) _star(context),
      Opacity(
        opacity: m.left ? .45 : 1,
        child: m.avatar == null
            ? fallback
            : StarBridgeAvatar(
                size: 22,
                image: SizedBox.square(
                  dimension: 32,
                  child: EmbeddedAvatar(source: m.avatar, fallback: fallback),
                ),
              ),
      ),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            color: m.left || m.handle == null ? colors.textSecondary : null,
          ),
        ),
      ),
      if (m.state == 'unclaimed') _warning(context),
      if (m.left)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
          decoration: BoxDecoration(
            color: colors.textSecondary.withValues(alpha: .14),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            _s(context, 'left'),
            style: TextStyle(fontSize: 11, color: colors.textSecondary),
          ),
        ),
    ],
  );
}

Widget _legend(BuildContext context) {
  final color = context.tokens.colors.textSecondary;
  Widget item(Widget icon, String key) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      icon,
      Flexible(child: Text(_s(context, key))),
    ],
  );
  return DefaultTextStyle.merge(
    style: TextStyle(fontSize: 12, color: color),
    child: Wrap(
      spacing: 18,
      runSpacing: 6,
      children: [
        item(_star(context), 'leader'),
        item(_warning(context), 'hasUnclaimed'),
        item(
          StarBridgeIcon(
            StarBridgeIconSemantic.account,
            size: 14,
            color: color,
          ),
          'anonymous',
        ),
        Text(_s(context, 'leftRule')),
      ],
    ),
  );
}
