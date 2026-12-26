import 'package:flutter/foundation.dart';

import '../../design_system/interaction/starbridge_menu_open_requests.dart';

import 'package:flutter/widgets.dart';

import '../official_fleet/official_fleet_rally.dart';
import '../tools/cached_exec_hangar.dart';
import '../tools/exec_hangar_port.dart';
import '../tools/mission_records_port.dart';
import '../tools/tools_snapshot_cache.dart';
import 'home_news.dart';
import 'home_official_status.dart';

enum HomeAccountKind { local, scm, linked, legacy }

typedef HomeOverlayStatus = ({bool enabled, String? shortcut});

String homeGroupedNumber(int value) => value.toString().replaceAllMapped(
  RegExp(r'(\d)(?=(\d{3})+$)'),
  (match) => '${match[1]},',
);

/// Existing feature projections used by the home shelves.
final class HomeLiveData {
  const HomeLiveData({
    required this.accountKind,
    this.accountChanges,
    this.officialStatus,
    this.news,
    this.rally,
    this.hangar,
    this.tools,
    this.createMissionRecords,
    this.marketAttention,
    this.overlayChanges,
    this.readOverlay,
    this.totalHours,
    this.listings,
    this.favoriteShips,
    this.playtime,
    this.friends,
  });

  final HomeAccountKind Function() accountKind;
  final Listenable? accountChanges;
  final OfficialStatusPort? officialStatus;
  final HomeNewsPort? news;
  final OfficialFleetRallyController? rally;
  final CachedExecHangar? hangar;
  final ToolsSnapshotCache? tools;
  // Null from the call: no port now (e.g. the session has closed).
  final MissionRecordsPort? Function()? createMissionRecords;
  final ValueListenable<int>? marketAttention;
  final Listenable? overlayChanges;
  final HomeOverlayStatus? Function()? readOverlay;
  final ValueListenable<int?>? totalHours;

  /// My trading-hall listings (H5). Null when this build has no trading hall.
  final HomeListings? listings;

  /// The owner's favourite ships from the personal profile (H5).
  final ValueListenable<List<HomeFavoriteShip>>? favoriteShips;

  /// Game time for the personal shelf, with where the number comes from.
  final ValueListenable<HomePlaytime?>? playtime;

  /// Friends who are on line, for the friends-and-rooms shelf (H4).
  final HomeFriends? friends;
}

enum HomeFriendPresence { inGame, online, away }

typedef HomeFriendDetails = ({
  String? server,
  bool sameServer,
  String? ship,
  String? location,
});

/// A friend who is on line. [message] opens the conversation; null when the
/// friend cannot be messaged right now. [details] resolves the shared game
/// fields in the card's current locale, or is null when none are available.
typedef HomeFriend = ({
  String id,
  String name,
  HomeFriendPresence presence,
  HomeFriendDetails Function(BuildContext context)? details,
  Widget Function(BuildContext context, double size) avatar,
  void Function(BuildContext context)? message,
  String? gameId,
  HomeFriendSign? sign,

  /// Wraps the avatar and name in the app's avatar menu (D945); [requests]
  /// lets a right-click anywhere on the card open it. Null: no menu.
  Widget Function(
    BuildContext context,
    Widget child,
    StarBridgeMenuOpenRequests requests,
  )?
  identity,
});

/// A friend's sign today (D935): fortune, the rarity key for its colour and
/// the rarity's name. Null when they have not drawn or do not share it.
typedef HomeFriendSign = ({String fortune, String rarity, String rarityName});

/// The friends list as last read; [rows] stays null until a read succeeded.
abstract interface class HomeFriends implements Listenable {
  List<HomeFriend>? get rows;
  Future<void> refresh();
}

/// One of my own listings as the trade shelf shows it. [ongoing] is the
/// listing's own "a trade is in progress" flag (user D128 甲). A [swap]
/// (以物换物) has no price.
typedef HomeListing = ({
  String id,
  String name,
  bool buying,
  bool swap,
  bool ongoing,
  String Function(BuildContext context) price,
});

/// My listings, read on demand. [rows] stays null until a read succeeded
/// (and after a failed one). [available] is false when the Host cannot read
/// listings; the home page itself leaves the row out in local mode and for
/// accounts without an SCM sign-in.
abstract interface class HomeListings implements Listenable {
  bool get available;
  List<HomeListing>? get rows;
  Future<void> refresh();

  /// Opens 我的挂单 in the trading hall.
  void open(BuildContext context);
}

typedef HomeFavoriteShip = ({
  String id,
  String asset,
  String Function(BuildContext context) name,
});

/// [account] is true for the account total, false for this PC's record
/// (an SCM-only account has no account total yet).
typedef HomePlaytime = ({int hours, bool account});

typedef HomeHangarStatus = ({
  DateTime now,
  DateTime deadline,
  ExecHangarPhase phase,
  List<DateTime> openings,
});

HomeHangarStatus? homeHangarStatus(CachedExecHangar? hangar) {
  final snapshot = hangar?.snapshot;
  if (snapshot == null ||
      hangar!.readFailed ||
      !snapshot.reliable ||
      snapshot.refreshFailed) {
    return null;
  }
  final now = snapshot.now.add(hangar.age);
  final phase = snapshot.phases
      .where((phase) => !now.isBefore(phase.start) && now.isBefore(phase.end))
      .firstOrNull;
  if (phase == null) return null;
  final openings =
      snapshot.windows
          .map((window) => window.open)
          .where((time) => time.isAfter(now))
          .toSet()
          .toList()
        ..sort();
  final deadline = phase.open
      ? snapshot.windows
            .where(
              (window) =>
                  !now.isBefore(window.open) && now.isBefore(window.close),
            )
            .firstOrNull
            ?.close
      : openings.firstOrNull;
  return (
    now: now,
    deadline: deadline ?? phase.end,
    phase: phase,
    openings: openings.take(4).toList(),
  );
}
