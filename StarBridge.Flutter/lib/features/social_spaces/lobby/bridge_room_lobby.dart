import '../../../platform/bridge/bridge_account_access.dart';
import '../../../platform/bridge/bridge_client_session.dart';
import '../../common/optional_user_reference.dart';
import '../../party_rooms/party_rooms_module.dart' show RoomTag;
import '../../party_rooms/room_tag_catalog.dart';

/// D434: one public room in the Hong Kong lobby (ROOMS-ON-HK-JAVA-PLAN-074
/// §5.1 C). No member list or presence is ever listed.
final class LobbyRoom {
  LobbyRoom.fromJson(Map json)
    : key = json['spaceKey'] as String,
      name = json['name'] as String,
      ownerName = json['ownerDisplayName'] as String,
      ownerRef = optionalUserReference(json['ownerRef']),
      ownerAvatar = switch (json['ownerAvatar']) {
        final String link when link.startsWith('https://') => link,
        _ => null,
      },
      memberCount = json['memberCount'] as int,
      capacity = json['capacity'] as int,
      admission = json['admission'] as String,
      eligibility = json['eligibility'] as String,
      gameplayTagIds = _ids(json['gameplayTagIds']),
      contextTagIds = _ids(json['contextTagIds']),
      language = json['language'] as String,
      voice = json['voice'] as String,
      recruitmentClosesAt = _time(json['recruitmentClosesAt']),
      // 11-29: null means the room never expires; it is listed and joinable.
      expiresAt = _time(json['expiresAt']),
      updatedAt = _time(json['updatedAt'])!;

  final String key, name, ownerName, admission, eligibility, language, voice;
  final String? ownerAvatar;
  final String? ownerRef;
  final int memberCount, capacity;
  final List<String> gameplayTagIds, contextTagIds;
  final DateTime? recruitmentClosesAt, expiresAt;
  final DateTime updatedAt;

  bool get approval => admission == 'approval';

  /// Tags the client catalogue knows; unknown ids are kept by Java but not shown.
  List<RoomTag> get tags => lobbyTags(gameplayTagIds, contextTagIds);
}

/// The owner's §5.1 A listing.
final class RoomListing {
  const RoomListing({
    required this.public,
    required this.admission,
    required this.eligibility,
    required this.gameplayTagIds,
    required this.contextTagIds,
    required this.language,
    required this.voice,
    required this.recruitmentClosesAt,
    this.tagCatalogVersion = 1,
  });

  RoomListing.fromJson(Map json)
    : public = json['public'] as bool,
      admission = json['admission'] as String,
      eligibility = json['eligibility'] as String,
      gameplayTagIds = _ids(json['gameplayTagIds']),
      contextTagIds = _ids(json['contextTagIds']),
      tagCatalogVersion = json['tagCatalogVersion'] as int,
      language = json['language'] as String,
      voice = json['voice'] as String,
      recruitmentClosesAt = _time(json['recruitmentClosesAt']);

  /// Nothing listed yet: not public.
  static const unlisted = RoomListing(
    public: false,
    admission: 'direct',
    eligibility: 'everyone',
    gameplayTagIds: [],
    contextTagIds: [],
    language: 'any',
    voice: 'optional',
    recruitmentClosesAt: null,
  );

  final bool public;
  final String admission, eligibility, language, voice;
  final List<String> gameplayTagIds, contextTagIds;
  final int tagCatalogVersion;
  final DateTime? recruitmentClosesAt;

  Map<String, Object?> toJson() => {
    'public': public,
    'admission': admission,
    'eligibility': eligibility,
    'gameplayTagIds': gameplayTagIds,
    'contextTagIds': contextTagIds,
    'tagCatalogVersion': tagCatalogVersion,
    'language': language,
    'voice': voice,
    'recruitmentClosesAt': recruitmentClosesAt?.toUtc().toIso8601String(),
  };
}

/// A lobby call the Host or Java refused. [code] has no `roomLobby.` prefix.
final class LobbyFailure implements Exception {
  const LobbyFailure(this.code, {this.retryAfter});
  final String code;
  final Duration? retryAfter;

  @override
  String toString() => 'LobbyFailure($code)';
}

List<String> _ids(Object? value) =>
    value is List ? [for (final id in value) id as String] : const [];

DateTime? _time(Object? value) =>
    value is String ? DateTime.parse(value).toUtc() : null;

/// RoomTags from lobby ids, through the static client catalogue.
List<RoomTag> lobbyTags(List<String> gameplay, List<String> context) {
  final known = {
    for (final tag in RoomTagCatalog.exampleOptions)
      RoomTagCatalog.normalize(tag.id): tag,
  };
  return [
    for (final id in [...gameplay, ...context])
      ?known[RoomTagCatalog.normalize(id)],
  ];
}

/// D434: the Host's lobby bridges (`roomLobby.*`). Hong Kong Java owns every
/// decision; Core keeps the room itself.
final class BridgeRoomLobby {
  BridgeRoomLobby(this.session);

  static const capability = 'roomLobby.core';
  final BridgeClientSession session;

  bool get available =>
      !session.isClosed &&
      !session.connectionModeChanging &&
      session.hostCapabilities.contains(capability);

  Future<({List<LobbyRoom> rooms, String? next})> discover({
    String? cursor,
    int limit = 20,
  }) async {
    final data = await _request('roomLobby.discover', {
      'limit': limit,
      'cursor': ?cursor,
    });
    return _decode(() {
      final page = data as Map;
      return (
        rooms: [
          for (final row in page['items'] as List)
            LobbyRoom.fromJson(row as Map),
        ],
        next: page['nextCursor'] as String?,
      );
    });
  }

  /// The membership version stays the Core string it is.
  Future<String> join(String key) async {
    final data = await _request('roomLobby.join', {'spaceKey': key});
    return _decode<String>(() => (data as Map)['membershipVersion'] as String);
  }

  /// Null when the room was never listed (`listing_not_found`).
  Future<RoomListing?> readListing(
    String key, {
    bool Function()? current,
  }) async {
    try {
      final data = await _request('roomLobby.listingRead', {
        'spaceKey': key,
      }, current: current);
      return _decode<RoomListing>(() => RoomListing.fromJson(data as Map));
    } on LobbyFailure catch (failure) {
      if (failure.code == 'listing_not_found') return null;
      rethrow;
    }
  }

  Future<RoomListing> putListing(
    String key,
    RoomListing listing, {
    bool Function()? current,
  }) async {
    final data = await _request('roomLobby.listing', {
      'operation': 'put',
      'spaceKey': key,
      'listing': listing.toJson(),
    }, current: current);
    try {
      return _decode<RoomListing>(() => RoomListing.fromJson(data as Map));
    } on LobbyFailure {
      // The put may already be stored: never "did not work" (R2 P1-2).
      throw const LobbyFailure('outcome_unknown');
    }
  }

  Future<void> deleteListing(String key, {bool Function()? current}) =>
      _request('roomLobby.listing', {
        'operation': 'delete',
        'spaceKey': key,
      }, current: current);

  Future<Object?> _request(
    String name,
    Map<String, Object?> fields, {
    bool Function()? current,
  }) async {
    if (!available) throw const LobbyFailure('unavailable');
    // A join or listing write that may have reached Java is "outcome_unknown",
    // never "did not work" (R1 P2-2).
    final write = name == 'roomLobby.join' || name == 'roomLobby.listing';
    var sent = false;
    final generation = session.activeGeneration;
    final mode = session.connectionModeRevision;
    void checkCurrent() {
      if (!available ||
          current?.call() == false ||
          session.activeGeneration != generation ||
          session.connectionModeRevision != mode) {
        throw const LobbyFailure('unavailable');
      }
    }

    try {
      final account = await session.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      checkCurrent();
      if (accountTemporarilyUnavailable(account)) {
        throw const LobbyFailure('unavailable');
      }
      if (account.payload['schemaVersion'] != 1 ||
          account.payload['state'] != 'signedIn' ||
          account.accountContext == null) {
        throw const LobbyFailure('sign_in');
      }
      sent = true;
      final response = await session.request(
        name,
        accountContext: account.accountContext,
        payload: {'schemaVersion': 1, ...fields},
      );
      checkCurrent();
      if (response.payload['schemaVersion'] != 1 ||
          !response.payload.containsKey('data')) {
        throw const LobbyFailure('data_invalid');
      }
      return response.payload['data'];
    } on BridgeRemoteException catch (error) {
      final seconds = error.activityDetails['retryAfterSeconds'];
      throw LobbyFailure(
        error.code.startsWith('roomLobby.')
            ? error.code.substring('roomLobby.'.length)
            : error.code == 'account.reauthorization_required'
            ? 'sign_in'
            : 'unavailable',
        retryAfter: seconds is int
            ? Duration(seconds: seconds.clamp(0, 3600))
            : null,
      );
    } on BridgeClientException {
      throw LobbyFailure(write && sent ? 'outcome_unknown' : 'unavailable');
    } on LobbyFailure catch (failure) {
      if (write &&
          sent &&
          (failure.code == 'unavailable' || failure.code == 'data_invalid')) {
        throw const LobbyFailure('outcome_unknown');
      }
      rethrow;
    }
  }

  /// A reply of the wrong shape is "data_invalid", never a crash.
  static T _decode<T>(T Function() read) {
    try {
      return read();
    } on Object {
      throw const LobbyFailure('data_invalid');
    }
  }
}
