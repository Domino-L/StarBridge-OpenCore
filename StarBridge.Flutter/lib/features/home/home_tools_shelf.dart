import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/local_records_entry.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../party_rooms/party_rooms_module.dart';
import '../party_rooms/room_action_dialogs.dart';
import '../tools/mission_records_controller.dart';
import 'home_live_data.dart';
import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_snack_bar.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import 'home_shelf_data.dart';

const _tools = [
  ('hangar', StarBridgeIconSemantic.hangar, '/tools/exec-hangar'),
  ('missions', StarBridgeIconSemantic.operation, '/tools/missions'),
  ('blueprints', StarBridgeIconSemantic.generalData, '/tools/blueprints'),
  ('keyBindings', StarBridgeIconSemantic.tools, '/tools/key-bindings'),
  ('marketplace', StarBridgeIconSemantic.marketplace, '/marketplace'),
  ('room', StarBridgeIconSemantic.room, null),
  ('overlay', StarBridgeIconSemantic.overlay, '/overlay'),
  ('records', StarBridgeIconSemantic.playtime, '/settings/account'),
];

HomeShelfData homeToolsShelf(
  BuildContext context,
  PartyRoomsModule rooms, {
  required bool compact,
  HomeLiveData? liveData,
  HomeHangarStatus? hangar,
  MissionRecordsController? records,
  bool coreSpaces = false,
}) {
  void open(String route) =>
      Actions.maybeInvoke(context, OpenDestinationIntent(route));
  // Game records live in 航行手记 when this computer has one (D994).
  final journal = LocalRecordsEntryScope.availableOf(context);

  return HomeShelfData(
    id: HomeShelfId.tools,
    cardHeight: 150,
    onOpenAll: () => open('/tools'),
    cards: [
      for (final (id, icon, tool) in _tools)
        if ((journal && id == 'records' ? localRecordsRoute : tool)
            case final route)
          HomeShelfCard(
            id: id,
            onOpen: route != null
                ? () => open(route)
                : coreSpaces
                ? () => open('/rooms')
                : () => _openRoom(context, rooms),
            builder: (context) => _ToolCard(
              id: id,
              icon: icon,
              compact: compact,
              label: journal && id == 'records' ? 'journal.title' : null,
              detail: liveData == null
                  ? null
                  : homeToolStatus(
                      AppStrings.of(context),
                      id,
                      liveData,
                      rooms,
                      hangar,
                      records,
                    ),
            ),
          ),
    ],
  );
}

enum HomeToolTone { normal, success, important }

typedef HomeToolStatus = ({String text, HomeToolTone tone});

HomeToolStatus? homeToolStatus(
  AppStrings strings,
  String id,
  HomeLiveData data,
  PartyRoomsModule rooms,
  HomeHangarStatus? hangar,
  MissionRecordsController? records,
) {
  HomeToolStatus status(
    String key, {
    String? value,
    HomeToolTone tone = HomeToolTone.normal,
  }) => (
    text: strings.text(key).replaceFirst('{value}', value ?? ''),
    tone: tone,
  );
  HomeToolStatus? count(String key, int? value) => value == null
      ? null
      : status('home.live.$key', value: homeGroupedNumber(value));
  switch (id) {
    case 'hangar':
      if (hangar == null) return status('home.live.hangarUnavailable');
      final seconds = hangar.deadline.difference(hangar.now).inMilliseconds;
      final minutes = (seconds / Duration.millisecondsPerMinute).ceil();
      final hours = minutes ~/ 60;
      final rest = minutes % 60;
      final duration = [
        if (hours > 0)
          strings.text('home.live.hours').replaceFirst('{value}', '$hours'),
        if (rest > 0 || hours == 0)
          strings.text('home.live.minutes').replaceFirst('{value}', '$rest'),
      ].join(' ');
      final open = hangar.phase.open;
      return (
        text:
            '${strings.text(open ? 'execHangar.open' : 'execHangar.closed')} · '
            '${strings.text(open ? 'home.live.hangarOpen' : 'home.live.hangarClosed').replaceFirst('{value}', duration)}',
        tone: open ? HomeToolTone.success : HomeToolTone.normal,
      );
    case 'missions':
      if (records == null ||
          !records.visible ||
          !records.loaded ||
          records.error != null) {
        return null;
      }
      final completed = records.groups.fold<int>(
        0,
        (sum, group) => sum + group.count,
      );
      return completed > 0 ? count('missions', completed) : null;
    case 'blueprints':
      return count('blueprints', data.tools?.blueprintTotal);
    case 'keyBindings':
      final keys = data.tools?.keys;
      if (keys == null || keys.state != 'ok') return null;
      final custom = keys.maps
          .expand((map) => map.actions)
          .expand((action) => action.bindings)
          .where((binding) => binding.customized && !binding.cleared)
          .length;
      return count('keyBindings', custom);
    case 'marketplace':
      final account = data.accountKind();
      if (account == HomeAccountKind.legacy) {
        return status('home.live.marketLogin');
      }
      final attention = account == HomeAccountKind.local
          ? 0
          : data.marketAttention?.value ?? 0;
      return attention > 0
          ? status(
              'home.live.trade',
              value: homeGroupedNumber(attention),
              tone: HomeToolTone.important,
            )
          : status('home.live.marketIdle');
    case 'room':
      return data.accountKind() != HomeAccountKind.local &&
              rooms.currentRoom != null
          ? status('home.live.room')
          : null;
    case 'overlay':
      final overlay = data.readOverlay?.call();
      if (overlay == null) return null;
      if (!overlay.enabled) return status('home.live.overlayOff');
      return overlay.shortcut == null
          ? status('home.live.overlayOn')
          : status('home.live.overlayShortcut', value: overlay.shortcut);
    case 'records':
      final hours = data.totalHours?.value;
      if (hours == null || hours <= 0) {
        return status('home.live.recordsEmpty');
      }
      return status('home.live.records', value: homeGroupedNumber(hours));
    default:
      return null;
  }
}

Future<void> _openRoom(BuildContext context, PartyRoomsModule rooms) async {
  if (rooms.busy) return;
  final revision = rooms.contextRevision;
  await rooms.refresh(reuseFresh: true, foreground: true);
  if (!context.mounted || rooms.contextRevision != revision) return;
  if (rooms.canCommand &&
      rooms.directory?.currentRoomId == null &&
      (rooms.directory?.tagOptions.isNotEmpty ?? false)) {
    await createRoomDialog(context, rooms);
  } else {
    final inRoom = rooms.directory?.currentRoomId != null;
    showStarBridgeSnackBar(
      context,
      starBridgeTimedSnackBar(
        content: Text(
          AppStrings.of(context).text(
            inRoom ? 'home.shelf.room.joined' : 'home.shelf.room.unavailable',
          ),
        ),
        duration: const Duration(seconds: 4),
        startOnVisible: true,
        tone: inRoom ? ActionTone.info : ActionTone.danger,
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.id,
    required this.icon,
    required this.compact,
    this.label,
    this.detail,
  });

  final String id;
  final String? label;
  final StarBridgeIconSemantic icon;
  final bool compact;
  final HomeToolStatus? detail;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              StarBridgeIcon(icon, size: compact ? 23 : 27),
              Text('›', style: TextStyle(color: colors.textSecondary)),
            ],
          ),
          SizedBox(height: compact ? 13 : 17),
          Text(
            strings.text(label ?? 'home.shelf.$id'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 14 : 16,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            detail?.text ?? strings.text('home.shelf.$id.detail'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 12 : 13,
              color: switch (detail?.tone) {
                HomeToolTone.success => colors.success,
                HomeToolTone.important => colors.info,
                _ => colors.textSecondary,
              },
            ),
          ),
        ],
      ),
    );
  }
}
