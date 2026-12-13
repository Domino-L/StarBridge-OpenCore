import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/styles/home_today_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../official_fleet/official_fleet_rally.dart';
import '../party_rooms/party_rooms_module.dart';
import '../party_rooms/room_display.dart';
import '../tools/exec_hangar_overview.dart';
import 'home_live_data.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import 'home_shelf_data.dart';

HomeShelfData homeTodayShelf(
  BuildContext context, {
  required HomeLiveData data,
  required HomeDailySign? dailySign,
  required PartyRoom? room,
  required HomeHangarStatus? hangar,
  required VoidCallback? retryHangar,
  required bool compact,
}) {
  final controller = data.rally;
  final rally = controller?.current;
  final now = controller?.now();
  final sign = dailySign?.card;
  void open(String route) =>
      Actions.maybeInvoke(context, OpenDestinationIntent(route));
  return HomeShelfData.today(
    rally: rally != null && rally.activeAt(now!)
        ? HomeShelfCard(
            id: 'rally',
            important: true,
            width: 420,
            builder: (_) => _RallyCard(controller!, rally, now, compact),
          )
        : null,
    dailySign: sign == null
        ? null
        : HomeShelfCard(
            id: sign.id,
            builder: sign.builder,
            important: sign.important,
            width: 420,
            onOpen: sign.onOpen,
          ),
    dailySignDrawn: dailySign?.drawn ?? false,
    hangar: HomeShelfCard(
      id: 'executive-hangar',
      width: 300,
      onOpen: () => open('/tools/exec-hangar'),
      builder: (_) => _HangarCard(hangar, retryHangar, compact),
    ),
    room: room == null
        ? null
        : HomeShelfCard(
            id: 'current-room',
            width: 300,
            builder: (_) => _RoomCard(room, () => open('/rooms'), compact),
          ),
  );
}

class _RallyCard extends StatelessWidget {
  const _RallyCard(this.controller, this.rally, this.now, this.compact);
  final OfficialFleetRallyController controller;
  final OfficialFleetRally rally;
  final DateTime now;
  final bool compact;

  Future<void> _respond(
    BuildContext context,
    OfficialFleetRallyAnswer answer,
  ) async {
    final current = controller.current;
    if (current?.rallyId != rally.rallyId ||
        current?.activeAt(controller.now()) != true) {
      return;
    }
    final failure = await controller.respond(answer);
    if (failure == null || !context.mounted) return;
    if (ScaffoldMessenger.maybeOf(context) == null) return;
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(
        content: Text(
          AppStrings.of(context).text('officialFleet.rally.failed.$failure'),
        ),
        duration: const Duration(seconds: 4),
        startOnVisible: true,
        tone: ActionTone.danger,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final elapsed = now.difference(rally.startedAt).inMinutes;
    final age = elapsed <= 0
        ? strings.text('home.today.justNow')
        : strings.text('home.today.minutesAgo').replaceFirst('{n}', '$elapsed');
    final left = execHangarCountdown(rally.expiresAt, now);
    final time = left.startsWith('00:') ? left.substring(3) : left;
    Widget answer(OfficialFleetRallyAnswer value) => _CardButton(
      label: strings.text('officialFleet.rally.${value.name}'),
      filled: (rally.answer ?? OfficialFleetRallyAnswer.coming) == value,
      onPressed: controller.busy
          ? null
          : () => unawaited(_respond(context, value)),
    );
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                strings.text('home.today.rally'),
                style: _caption(context)
                    .copyWith(color: colors.info, fontWeight: FontWeight.w700),
              ),
              const SizedBox(width: 9),
              const SizedBox.square(
                dimension: 12,
                child: ColoredBox(color: HomeTodayPalette.officialFleetSwatch),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${strings.text('navigation.officialFleet')} · $age',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _caption(context),
                ),
              ),
            ],
          ),
          SizedBox(height: compact ? 9 : 12),
          Text(
            rally.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 19 : 22,
              fontWeight: FontWeight.w800,
            ),
          ),
          SizedBox(height: compact ? 4 : 7),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(time, style: _digits(context, compact ? 47 : 61)),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                strings.text('home.today.rallyDeadline'),
                style: _caption(context),
              ),
            ],
          ),
          Text(
            strings
                .text('home.today.rallyAnswers')
                .replaceFirst('{coming}', homeGroupedNumber(rally.coming))
                .replaceFirst('{cannot}', homeGroupedNumber(rally.cannot)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _caption(context),
          ),
          const Spacer(),
          // Same rule as the fleet page: whoever can start rallies answers none.
          if (!controller.canStart)
            Row(
              children: [
                answer(OfficialFleetRallyAnswer.coming),
                const SizedBox(width: 9),
                answer(OfficialFleetRallyAnswer.cannot),
              ],
            ),
        ],
      ),
    );
  }
}

class _HangarCard extends StatelessWidget {
  const _HangarCard(this.status, this.retry, this.compact);
  final HomeHangarStatus? status;
  final VoidCallback? retry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final value = status;
    final phase = value?.phase;
    final open = phase?.open == true;
    final dark = Theme.of(context).brightness == Brightness.dark;
    String localTime(DateTime time) {
      final local = time.toLocal();
      return '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    }

    return Ink(
      decoration: dark
          ? BoxDecoration(
              border: Border.all(color: HomeTodayPalette.hangarBorder),
              borderRadius: BorderRadius.circular(5),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  HomeTodayPalette.hangarTop,
                  HomeTodayPalette.hangarBottom,
                ],
              ),
            )
          : const BoxDecoration(),
      padding: EdgeInsets.all(compact ? 13 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.text('execHangar.title'), style: _caption(context)),
          SizedBox(height: compact ? 8 : 12),
          Row(
            children: [
              for (var i = 0; i < 5; i++)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Container(
                    width: compact ? 15 : 18,
                    height: compact ? 15 : 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: phase == null
                          ? colors.textSecondary.withValues(alpha: .3)
                          : i < phase.green
                          ? colors.success
                          : i < phase.green + phase.red
                          ? colors.danger
                          : colors.textSecondary.withValues(alpha: .3),
                      border: Border.all(
                        color: context.tokens.surfaces.panel.border,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          SizedBox(height: compact ? 9 : 15),
          Container(
            height: compact ? 69 : 88,
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: dark
                  ? HomeTodayPalette.hangarScreen
                  : context.tokens.surfaces.ground.fill,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: context.tokens.surfaces.panel.border),
            ),
            child: value == null
                ? Center(
                    child: Text(
                      strings.text('home.live.hangarUnavailable'),
                      style: _caption(context),
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.text(
                          open
                              ? 'home.today.hangarRemaining'
                              : 'home.today.hangarUntil',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _caption(context),
                      ),
                      Expanded(
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              execHangarCountdown(value.deadline, value.now),
                              style: _digits(
                                context,
                                compact ? 37 : 50,
                              ).copyWith(color: colors.info),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 6),
          if (value == null)
            _CardButton(label: strings.text('terminal.retry'), onPressed: retry)
          else ...[
            Text(
              strings.text(open ? 'execHangar.open' : 'execHangar.closed'),
              style: _caption(context).copyWith(
                color: open ? colors.success : null,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            if (value.openings.length >= 2)
              Text(
                strings
                    .text('home.today.hangarNext')
                    .replaceFirst(
                      '{times}',
                      value.openings.map(localTime).join(' · '),
                    ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _caption(context),
              ),
          ],
        ],
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard(this.room, this.open, this.compact);
  final PartyRoom room;
  final VoidCallback open;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final avatarSize = compact ? 30.0 : 36.0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: context.tokens.colors.info, width: 5),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(compact ? 14 : 17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.text('home.today.room'), style: _caption(context)),
            SizedBox(height: compact ? 9 : 13),
            Text(
              room.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: compact ? 17 : 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              strings
                  .text(
                    room.viewerIsHost
                        ? 'home.today.roomHost'
                        : 'home.today.roomMember',
                  )
                  .replaceFirst('{members}', '${room.members.length}')
                  .replaceFirst('{capacity}', '${room.capacity}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: _caption(context),
            ),
            SizedBox(height: compact ? 12 : 20),
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 8.0;
                final slots =
                    ((constraints.maxWidth + gap) / (avatarSize + gap)).floor();
                final count = room.members.length > slots
                    ? (slots - 1).clamp(0, room.members.length)
                    : room.members.length;
                return Wrap(
                  spacing: gap,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final member in room.members.take(count))
                      RoomAvatar(member: member, size: avatarSize),
                    if (count < room.members.length)
                      SizedBox(
                        width: avatarSize,
                        child: Text(
                          '+${room.members.length - count}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _caption(context),
                        ),
                      ),
                  ],
                );
              },
            ),
            const Spacer(),
            _CardButton(
              label: strings.text('home.today.roomBack'),
              onPressed: open,
            ),
          ],
        ),
      ),
    );
  }
}

class _CardButton extends StatelessWidget {
  const _CardButton({
    required this.label,
    required this.onPressed,
    this.filled = false,
  });
  final String label;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final colors = context.tokens.colors;
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: colors.info.withValues(alpha: .65)),
        backgroundColor: filled ? colors.info.withValues(alpha: .16) : null,
        foregroundColor: colors.info,
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      ),
      child: Text(label),
    );
  }
}

TextStyle _caption(BuildContext context) =>
    TextStyle(fontSize: 13, color: context.tokens.colors.textSecondary);

TextStyle _digits(BuildContext context, double size) => TextStyle(
  fontFamily: context.tokens.typography.monoFamily,
  fontFeatures: const [FontFeature.tabularFigures()],
  fontSize: size,
  height: 1.03,
  fontWeight: FontWeight.w800,
);
