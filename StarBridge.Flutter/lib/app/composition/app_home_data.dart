import '../routing/chat_window_entry.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../features/common/user_avatar_menu.dart';
import '../../features/account/account_module.dart';
import '../../features/common/last_online_days.dart';
import '../../features/daily_sign/daily_sign_controller.dart';
import '../../features/daily_sign/daily_sign_home.dart';
import '../../features/direct_messages/chat_avatar.dart';
import '../../features/direct_messages/direct_messages_contract.dart';
import '../../features/friends/friends_module.dart';
import '../../features/game_log/game_telemetry_port.dart';
import '../../features/gameplay_time/gameplay_account_total.dart';
import '../../features/gameplay_time/gameplay_time_controller.dart';
import '../../features/home/home_feature.dart';
import '../../features/home/home_live_data.dart';
import '../../features/home/home_news.dart';
import '../../features/home/home_official_status.dart';
import '../../features/marketplace/marketplace_controller.dart';
import '../../features/marketplace/marketplace_copy.dart' show marketLocale;
import '../../features/marketplace/marketplace_port.dart' show MarketRow;
import '../../features/marketplace/marketplace_price_format.dart'
    show marketPriceIn;
import '../../features/official_fleet/official_fleet_module.dart';
import '../../features/onboarding/connection_mode_port.dart';
import '../../features/overlay_settings/overlay_settings_module.dart';
import '../../features/party_rooms/party_rooms_module.dart';
import '../../features/party_rooms/room_tag_catalog.dart';
import '../../features/personal_profile/personal_profile_models.dart';
import '../../features/personal_profile/personal_profile_module.dart';
import '../../features/personal_profile/personal_profile_ship_names.dart';
import '../../features/tools/cached_exec_hangar.dart';
import '../../features/tools/exec_hangar_port.dart';
import '../../features/tools/mission_records_port.dart';
import '../../features/tools/tools_snapshot_cache.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/daily_sign_bridge.dart';
import '../../platform/bridge/daily_sign_bridge_models.dart';
import '../feature_registry.dart';
import '../localization/app_strings.dart';
import '../menu_overlay/menu_friend_details.dart';
import '../presence/manual_presence.dart';
import '../routing/open_destination_intent.dart';
import '../shell/chrome/shell_chrome_port.dart';

/// The home destination. Positional so the 800-line feature registry stays
/// within its budget (H5).
FeatureDescriptor createAppHomeFeature(
  HomeLiveData data,
  PartyRoomsModule rooms,
  ShellChromePort chrome,
  ManualPresenceController? presence, {
  bool coreSpaces = false,
  GameTelemetryPort? telemetry,
}) {
  final binding = _dailySigns[data];
  final sign = binding?.attach();
  VoidCallback? cancelRoomSelection;
  final home = createHomeFeature(
    rooms,
    chrome,
    presence: presence,
    liveData: data,
    telemetry: telemetry,
    coreSpaces: coreSpaces,
    dailySign: sign == null
        ? null
        : DailySignHome(
            sign,
            openRoom: (context, tag) {
              cancelRoomSelection?.call();
              if (coreSpaces) {
                Actions.maybeInvoke(
                  context,
                  const OpenDestinationIntent('/rooms'),
                );
                return;
              }
              final revision = rooms.contextRevision;
              void selectFromDirectory() {
                if (rooms.contextRevision != revision) {
                  cancelRoomSelection?.call();
                  return;
                }
                final directory = rooms.directory;
                if (directory == null) return;
                cancelRoomSelection?.call();
                final match = directory.rooms
                    .where((room) => RoomTagCatalog.matches(room, {tag}, ''))
                    .firstOrNull;
                if (match != null) rooms.select(match.id);
              }

              rooms.addListener(selectFromDirectory);
              cancelRoomSelection = () {
                rooms.removeListener(selectFromDirectory);
                cancelRoomSelection = null;
              };
              selectFromDirectory();
              Actions.maybeInvoke(
                context,
                const OpenDestinationIntent('/rooms'),
              );
            },
          ),
  );
  return FeatureDescriptor(
    id: home.id,
    route: home.route,
    labelKey: home.labelKey,
    descriptionKey: home.descriptionKey,
    icon: home.icon,
    navigationRegion: home.navigationRegion,
    order: home.order,
    buildDestination: home.buildDestination,
    onDispose: () {
      cancelRoomSelection?.call();
      if (sign != null) binding!.detach(sign);
    },
  );
}

final _dailySigns = Expando<_HomeDailySignBinding>();

ValueListenable<String?>? appHomeDailySignNickname(HomeLiveData data) =>
    _dailySigns[data]?.controller?.nickname;

@visibleForTesting
DailySignController? appHomeDailySignController(HomeLiveData data) =>
    _dailySigns[data]?.controller;

final class _HomeDailySignBinding {
  _HomeDailySignBinding(this.create, this.closed);

  final DailySignController Function() create;
  final bool Function() closed;
  DailySignController? controller;

  /// No card when the session already closed: constructing the controller
  /// subscribes to session notifications, which a closed session refuses.
  DailySignController? attach() {
    controller?.dispose();
    controller = null;
    if (closed()) return null;
    return controller = create();
  }

  void detach(DailySignController owner) {
    if (identical(controller, owner)) controller = null;
    owner.dispose();
  }
}

HomeLiveData createAppHomeData({
  required AccountModule account,
  required OfficialFleetModule fleet,
  required OverlaySettingsModule overlay,
  required ValueListenable<int>? marketAttention,
  required BridgeClientSession? session,
  required ConnectionModeControl? mode,
  GameplayTimeController? gameplayTime,
  MarketplaceController? market,
  PersonalProfileModule? profile,
  FriendsModule? friends,
  void Function(DailySignReply reply)? onDailySignDraw,
}) {
  final workspace = overlay.workspace?.projection;
  final data = HomeLiveData(
    officialStatus: session == null
        ? null
        : BridgeOfficialStatus(session, mode),
    news: session == null ? null : BridgeHomeNews(session, mode),
    accountChanges: account.projection,
    accountKind: () {
      final value = account.projection.value;
      if (value.isSignedIn) {
        return value.compatibility.legacyFeaturesAvailable
            ? HomeAccountKind.linked
            : HomeAccountKind.scm;
      }
      return value.isLegacyAccount
          ? HomeAccountKind.legacy
          : HomeAccountKind.local;
    },
    rally: fleet.rally,
    hangar: session == null
        ? null
        : CachedExecHangar(BridgeExecHangar(session)),
    tools: ToolsSnapshotCache(),
    createMissionRecords: session == null
        ? null
        : () => openMissionRecords(session, mode),
    marketAttention: marketAttention,
    totalHours: gameplayTime == null ? null : _TotalHours(gameplayTime),
    playtime: gameplayTime == null ? null : _Playtime(gameplayTime),
    listings: market == null ? null : _MarketListings(market),
    favoriteShips: profile == null ? null : _FavoriteShips(profile),
    friends: friends == null ? null : appHomeFriends(friends),
    overlayChanges: Listenable.merge([overlay.projection, workspace]),
    readOverlay: () {
      final value = workspace?.value;
      final saved = value?.snapshot?.hotkey;
      final runtime = value?.runtime;
      final enabled = runtime?.available == true
          ? runtime!.enabled
          : overlay.projection.value.settings?.enabled;
      if (enabled == null) return null;
      return (
        enabled: enabled,
        shortcut: saved?.enabled == true ? saved!.binding : null,
      );
    },
  );
  if (session != null && !session.isClosed) {
    _dailySigns[data] = _HomeDailySignBinding(
      () => DailySignController(
        bridge: DailySignBridge(session),
        onDrawCommitted: onDailySignDraw,
        accountChanges: Listenable.merge([account.projection, mode]),
        accountScope: () {
          final kind = data.accountKind();
          final generation = account.projection.value.generation;
          if (generation != session.activeGeneration ||
              kind == HomeAccountKind.local ||
              kind == HomeAccountKind.legacy ||
              mode?.allowsOnlineTraffic == false) {
            return null;
          }
          return generation;
        },
      ),
      () => session.isClosed,
    );
  }
  return data;
}

/// Same hours as the profile header: the account total, else this PC's.
final class _TotalHours implements ValueListenable<int?> {
  _TotalHours(this._source);
  final ValueListenable<GameplayTimeView> _source;

  @override
  int? get value => ownerGameplayHours(_source.value, null);

  @override
  void addListener(VoidCallback listener) => _source.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _source.removeListener(listener);
}

/// The personal shelf's game time: the account total, else this PC's.
final class _Playtime implements ValueListenable<HomePlaytime?> {
  _Playtime(this._source);
  final ValueListenable<GameplayTimeView> _source;

  @override
  HomePlaytime? get value {
    final state = _source.value;
    final account = ownerAccountMinutes(state, null);
    if (account != null) return (hours: account ~/ 60, account: true);
    final hours = ownerGameplayHours(state, null);
    return hours == null ? null : (hours: hours, account: false);
  }

  @override
  void addListener(VoidCallback listener) => _source.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _source.removeListener(listener);
}

/// My visible listings from the app-wide trading-hall controller; reading
/// them does not need the hall page.
final class _MarketListings implements HomeListings {
  _MarketListings(this._market);
  final MarketplaceController _market;

  @override
  bool get available => _market.myListingsSupported;

  @override
  List<HomeListing>? get rows {
    if (!_market.myListingsLoaded || _market.myListingsError != null) {
      return null;
    }
    return [
      for (final row in _market.myListings)
        if (row['visible'] == true && row['id'] != null) _listing(row),
    ];
  }

  HomeListing _listing(MarketRow row) => (
    id: '${row['id']}',
    name: '${row['name'] ?? ''}',
    buying: row['side'] == 'buy',
    swap: row['side'] == 'barter',
    ongoing: row['hasOngoingTransactions'] == true,
    price: (context) => marketPriceIn(
      row['price'],
      format: _market.priceFormat,
      locale: marketLocale(context),
    ),
  );

  @override
  Future<void> refresh() => _market.refreshMyOrders();

  @override
  void open(BuildContext context) {
    _market.openMyListings();
    Actions.maybeInvoke(context, const OpenDestinationIntent('/marketplace'));
  }

  @override
  void addListener(VoidCallback listener) => _market.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _market.removeListener(listener);
}

/// The owner's favourite ships, in the profile's order.
final class _FavoriteShips implements ValueListenable<List<HomeFavoriteShip>> {
  _FavoriteShips(this._profile);
  final PersonalProfileModule _profile;

  @override
  List<HomeFavoriteShip> get value => [
    for (final ship in _profile.projection.value.favoriteShips) _ship(ship),
  ];

  HomeFavoriteShip _ship(PersonalProfileShipSummary ship) => (
    id: ship.identity.runtimeId,
    asset: ship.imageAsset.isNotEmpty
        ? ship.imageAsset
        : ship.thumbnailAsset ?? '',
    name: (context) => PersonalProfileShipNames.primary(context, ship.identity),
  );

  @override
  void addListener(VoidCallback listener) =>
      _profile.projection.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _profile.projection.removeListener(listener);
}

/// A friend's presence as the home shelf shows it, only from what the friend
/// shares (the friends read already applies the sharing rules): invisible or
/// offline friends are left out, and a friend who does not share what they
/// play shows as online, never in game.
HomeFriendPresence? appHomeFriendPresence(FriendRow row) =>
    switch (friendSharedConversationPresence(row)) {
      'inGame' => HomeFriendPresence.inGame,
      'online' => HomeFriendPresence.online,
      'away' => HomeFriendPresence.away,
      _ => null,
    };

/// The home shelf's view of the friends module (public for its tests).
HomeFriends appHomeFriends(FriendsModule friends) => _HomeFriends(friends);

/// Friends who are on line, from the friends module's last read. "发消息"
/// opens the conversation the way the friends page does.
final class _HomeFriends implements HomeFriends {
  _HomeFriends(this._friends);
  final FriendsModule _friends;

  @override
  List<HomeFriend>? get rows {
    final snapshot = _friends.snapshot;
    // A search result (R1 P1-1) is not the friends list. Nor is a snapshot
    // whose rows were stripped for display only — cached start-up, a
    // transient read or command failure, or the re-read after one (R1 P1-2,
    // R2 P1-A): such rows lose their shared presence and their references,
    // so the row stays out rather than saying nobody is on line.
    final friends = snapshot?.groups[FriendsSection.friends] ?? const [];
    if (snapshot == null ||
        snapshot.query != null ||
        _friends.searching ||
        _friends.displayOnly ||
        _friends.refreshFailed ||
        friends.any((row) => row.targetRef == null)) {
      return null;
    }
    return [
      for (final row in friends)
        if (appHomeFriendPresence(row) case final presence?)
          _friend(row, presence),
    ];
  }

  HomeFriend _friend(FriendRow row, HomeFriendPresence presence) {
    final name = row.callsign.isEmpty ? row.gameId : row.callsign;
    final target = row.chatTargetRef;
    final shared = row.shared['presence'] == 'InGame'
        ? MenuFriendDetails.fromSharedGame(row.shared, row.sharedLabels)
        : null;
    return (
      id: row.conversationKey ?? row.targetRef ?? row.gameId,
      gameId: row.gameId.isEmpty ? null : row.gameId,
      // Friends' signs arrive with the 0.8.0 Java read (D863); none until then.
      sign: null,
      // The same avatar menu as the friends list (D945): the chat target when
      // there is one, else the friend reference.
      identity: (context, child, requests) {
        final useChat = target != null && target.isNotEmpty;
        final reference = useChat ? target : row.targetRef;
        if (reference == null || reference.isEmpty) return child;
        return UserAvatarMenu(
          name: name,
          avatarImageData: row.avatar,
          target: UserTarget(
            useChat ? 'conversation' : 'friend',
            reference,
            query: row.gameId,
          ),
          listPresenceKey: switch (presence) {
            HomeFriendPresence.inGame => 'presence.inGame',
            HomeFriendPresence.online => 'presence.online',
            HomeFriendPresence.away => 'presence.away',
          },
          openRequests: requests,
          child: child,
        );
      },
      name: name,
      presence: presence,
      details: shared == null
          ? null
          : (context) {
              final strings = AppStrings.of(context);
              final server = [
                ?shared.localizedValue('sameServer', strings),
                ?shared.localizedValue('serverRegion', strings),
              ];
              return (
                server: server.isEmpty ? null : server.join(' · '),
                sameServer: shared.sameServer == true,
                ship: shared.localizedValue('ship', strings),
                location: shared.localizedValue('location', strings),
              );
            },
      avatar: (context, size) => IgnorePointer(
        child: ChatAvatar(
          label: name,
          source: row.avatar,
          size: size,
          includeSocialActions: false,
        ),
      ),
      message: target == null || target.isEmpty
          ? null
          : (context) {
              ChatWindowScope.open(
                context,
                OpenChatWindowIntent(
                  target: Conversation(
                    target,
                    name,
                    '',
                    row.updatedAt,
                    0,
                    'friend',
                    avatar: row.avatar,
                    gameId: row.gameId,
                    conversationKey: row.conversationKey,
                    presence: friendSharedConversationPresence(row),
                    lastOnlineDays: resolveLastOnlineDays(row.shared),
                  ),
                ),
              );
            },
    );
  }

  /// The module's own warm-up read: it never submits or replaces a search the
  /// user left on the friends page (R1 P1-1).
  @override
  Future<void> refresh() => _friends.prefetch();

  @override
  void addListener(VoidCallback listener) => _friends.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _friends.removeListener(listener);
}
